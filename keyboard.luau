-- The 3D view: camera, lights and the GPU pass, plus the keyboard's own mesh and
-- springs. letters.luau supplies the word that stands behind it.
local Letters = require('letters')
local palette = require('palette')

export type Key = {
    id: string,
    x: number,
    z: number,
    halfW: number,
    cell: number,
    metal: { number },
    hue: number,
    press: number,
    velocity: number,
    held: boolean,
    glow: number,
    glowColor: { number },
}

type Light = { x: number, y: number, z: number, power: number, color: { number } }
type Ripple = { x: number, z: number, age: number, strength: number }

type Gpu = {
    canvas: GPUCanvas,
    pipeline: GPUPipeline,
    floor: GPUPipeline,
    shadow: GPUTextureView,
    shadowGroup: GPUBindGroup,
    vertices: GPUBuffer,
    indices: GPUBuffer,
    instances: GPUBuffer,
    uniforms: GPUBuffer,
    group: GPUBindGroup,
    sampler: ImageSampler,
    samples: number,
    colorView: GPUTextureView?,
    depthView: GPUTextureView?,
}

export type Keyboard = {
    keys: { Key },
    byId: { [string]: Key },
    lights: { Light },
    ripples: { Ripple },
    nextLight: number,
    nextRipple: number,
    time: number,
    gpu: Gpu?,
    legends: Canvas?,
    legendFont: Font?,
    legendsReady: boolean,
    instanceData: buffer,
    uniformData: buffer,
    -- Where the 3D view sits on the stage, in points.
    left: number,
    top: number,
    width: number,
    height: number,
    pixelScale: number,
    distance: number,
    viewProj: Mat4,
    -- Lens shift that centres the scene in the space the HUD leaves free.
    shiftX: number,
    shiftY: number,
    letters: Letters.Letters,
}

local M = {}

local KEY_HEIGHT = 0.6
local PLATE_HALF_W = 5.35
local PLATE_HALF_D = 2.35
local INSTANCE_BYTES = 64
local SHADOW_W, SHADOW_H = 1024, 512
local UNIFORM_BYTES = 448
local FOV = math.rad(40)
-- The camera looks dead level from about the top of the letters, so the word
-- faces the player square on. It climbs a little as it backs away.
local EYE_HEIGHT = 1.5
local EYE_CLIMB = math.tan(math.rad(5))
-- The keyboard tips toward the player about its back edge, like on a stand, and
-- sits low enough to leave the feet of the letters in view. Everything about the
-- keys is in board space; only `fromBoard` and the vertex shader tip it.
local BOARD_TILT = math.rad(34)
local BOARD_DROP = 0.62
-- 3D is the only heavy pass, so cap what it shades on dense screens.
local MAX_PIXELS = 3200000

local NAVY = { 0.20, 0.24, 0.42, 0.3 }
-- Worn only by the letter to type next.
local BLUE = { 0.03, 0.30, 0.95, 0.28 }
local SILVER = { 0.78, 0.80, 0.86, 0.3 }
local PLATE = { 0.05, 0.07, 0.18, 0.45 }

local function fromBoard(x: number, y: number, z: number): (number, number, number)
    local up, along = y - Letters.FLOOR, z + PLATE_HALF_D
    local c, s = math.cos(BOARD_TILT), math.sin(BOARD_TILT)
    return x, Letters.FLOOR - BOARD_DROP + up * c - along * s, -PLATE_HALF_D + up * s + along * c
end

local function toBoard(x: number, y: number, z: number): (number, number, number)
    local up, along = y - Letters.FLOOR + BOARD_DROP, z + PLATE_HALF_D
    local c, s = math.cos(BOARD_TILT), math.sin(BOARD_TILT)
    return x, Letters.FLOOR + up * c + along * s, -PLATE_HALF_D - up * s + along * c
end

local function floats(color: Color): { number }
    local c = Color.toFloat(color)
    -- sRGB to linear: the shader lights in linear space.
    return { c[1] ^ 2.2, c[2] ^ 2.2, c[3] ^ 2.2 }
end

function M.new(): Keyboard
    local self: Keyboard = {
        keys = {},
        byId = {},
        lights = {},
        ripples = {},
        nextLight = 1,
        nextRipple = 1,
        time = 0,
        gpu = nil,
        legends = nil,
        legendFont = nil,
        legendsReady = false,
        instanceData = buffer.create(0),
        uniformData = buffer.create(UNIFORM_BYTES),
        left = 0,
        top = 0,
        width = 1,
        height = 1,
        pixelScale = 1,
        distance = 20,
        viewProj = Mat4.identity(),
        shiftX = 0,
        shiftY = 0,
        letters = Letters.new(),
    }
    local function add(id: string, x: number, z: number, halfW: number, cell: number, metal: { number })
        local key: Key = {
            id = id,
            x = x,
            z = z,
            halfW = halfW,
            cell = cell,
            metal = metal,
            hue = palette.forColumn(x),
            press = 0,
            velocity = 0,
            held = false,
            glow = 0,
            glowColor = { 0, 0, 0 },
        }
        table.insert(self.keys, key)
        self.byId[id] = key
    end
    local rows = {
        { letters = 'qwertyuiop', x = -4.5, z = -1.5, metal = NAVY },
        { letters = 'asdfghjkl', x = -4.2, z = -0.5, metal = NAVY },
        { letters = 'zxcvbnm', x = -3.6, z = 0.5, metal = NAVY },
    }
    for _, row in rows do
        for i = 1, #row.letters do
            local letter = string.sub(row.letters, i, i)
            add(letter, row.x + i - 1, row.z, 0.46, string.byte(letter) - 97, row.metal)
        end
    end
    -- Cell 63 of the atlas is blank.
    add(' ', -0.1, 1.5, 2.96, 63, SILVER)
    for _ = 1, 8 do
        table.insert(self.lights, { x = 0, y = 0, z = 0, power = 0, color = { 0, 0, 0 } })
    end
    for _ = 1, 4 do
        table.insert(self.ripples, { x = 0, z = 0, age = 9, strength = 0 })
    end
    self.instanceData = buffer.create(INSTANCE_BYTES * (#self.keys + 1))
    return self
end

-- A rounded box as rings around one outline. The vertex shader pushes the
-- corners out to each instance's size, so a spacebar keeps round corners.
local function buildMesh(): (buffer, buffer, number)
    local half = math.pi / 2
    local rings: { { number } } = { -- inset, height, scale to centre, normal angle
        { 0.0, 0.0, 1, 0.15 },
        { 0.07, 0.84, 1, 0.15 },
    }
    for step = 1, 5 do
        local a = 0.15 + (half - 0.15) * step / 5
        table.insert(rings, { 0.07 + 0.08 * (1 - math.cos(a)), 0.84 + 0.16 * math.sin(a), 1, a })
    end
    for _, scale in { 0.8, 0.55, 0.3, 0.0 } do
        table.insert(rings, { 0.15, 1, scale, half })
    end

    local outline: { { number } } = {}
    local corners = { { 1, 1 }, { -1, 1 }, { -1, -1 }, { 1, -1 } }
    local segments = 6
    for c, sign in corners do
        for s = 0, segments do
            local a = (c - 1) * half + half * s / segments
            table.insert(outline, { sign[1], sign[2], math.cos(a), math.sin(a) })
        end
    end

    local around = #outline
    local vertexData = buffer.create(#rings * around * 32)
    local at = 0
    for _, ring in rings do
        for _, point in outline do
            for i = 1, 4 do
                buffer.writef32(vertexData, at + (i - 1) * 4, point[i])
                buffer.writef32(vertexData, at + 16 + (i - 1) * 4, ring[i])
            end
            at += 32
        end
    end

    local count = (#rings - 1) * around * 6
    local indexData = buffer.create(count * 2)
    at = 0
    for r = 0, #rings - 2 do
        for i = 0, around - 1 do
            local a = r * around + i
            local b = r * around + (i + 1) % around
            for _, index in { a, a + around, b, b, a + around, b + around } do
                buffer.writeu16(indexData, at, index)
                at += 2
            end
        end
    end
    return vertexData, indexData, count
end

local indexCount = 0

function M.init(self: Keyboard, context: Context)
    local shader = context:shader('keys')
    local font = context:font('Baloo2')
    assert(shader, 'shader "keys" is missing')
    assert(font, 'font "Baloo2" is missing')

    local legends = context:canvas({ width = 1024, height = 1024 })
    self.legends = legends
    self.legendFont = font:withOptions({ wght = 800 })

    local vertexData, indexData, count = buildMesh()
    indexCount = count
    local canvas = context:gpuCanvas({ width = 16, height = 16 })
    local samples = if context:features().maxSamples >= 4 then 4 else 1
    -- One frame group (camera, lights, legends) serves all three pipelines.
    local frame = GPUBindGroupLayout.new({ shader = shader, groupIndex = 0 })
    local pipeline = GPUPipeline.new({
        vertex = { module = shader, entryPoint = 'vs_main' },
        fragment = { module = shader, entryPoint = 'fs_main' },
        bindGroupLayouts = { frame },
        vertexLayout = {
            {
                stride = 32,
                attributes = {
                    { format = 'float32x4', slot = 0, offset = 0 },
                    { format = 'float32x4', slot = 1, offset = 16 },
                },
            },
            {
                stride = INSTANCE_BYTES,
                stepMode = 'instance',
                attributes = {
                    { format = 'float32x4', slot = 2, offset = 0 },
                    { format = 'float32x4', slot = 3, offset = 16 },
                    { format = 'float32x4', slot = 4, offset = 32 },
                    { format = 'float32x4', slot = 5, offset = 48 },
                },
            },
        },
        colorTargets = { { format = canvas.format } },
        depthStencil = { format = 'depth24plus-stencil8', compare = 'less', write = true },
        cullMode = 'none',
        sampleCount = samples,
    })
    -- Letters are first flattened along the light into a map of the floor.
    local shadow = GPUTexture.new({
        width = SHADOW_W,
        height = SHADOW_H,
        format = canvas.format,
        renderTarget = true,
        label = 'letter shadows',
    }):view()
    local shadowLayout = GPUBindGroupLayout.new({ shader = shader, groupIndex = 2 })
    local floor = GPUPipeline.new({
        vertex = { module = shader, entryPoint = 'vs_floor' },
        fragment = { module = shader, entryPoint = 'fs_floor' },
        bindGroupLayouts = { frame, Letters.layout(shader), shadowLayout },
        vertexLayout = {},
        topology = 'triangle-strip',
        colorTargets = {
            {
                format = canvas.format,
                blend = {
                    srcColor = 'one', dstColor = 'one-minus-src-alpha',
                    srcAlpha = 'one', dstAlpha = 'one-minus-src-alpha',
                },
            },
        },
        depthStencil = { format = 'depth24plus-stencil8', compare = 'less', write = false },
        sampleCount = samples,
    })
    Letters.init(self.letters, shader, frame, canvas.format, samples)
    local uniforms = GPUBuffer.new({ size = UNIFORM_BYTES, usage = 'uniform' })
    self.gpu = {
        canvas = canvas,
        pipeline = pipeline,
        floor = floor,
        shadow = shadow,
        shadowGroup = GPUBindGroup.new({
            layout = shadowLayout,
            textures = { { slot = 0, view = shadow } },
            samplers = { { slot = 1, sampler = GPUSampler.new({ min = 'linear', mag = 'linear' }) } },
        }),
        vertices = GPUBuffer.new({
            size = buffer.len(vertexData),
            usage = 'vertex',
            data = vertexData,
            immutable = true,
        }),
        indices = GPUBuffer.new({
            size = buffer.len(indexData),
            usage = 'index',
            data = indexData,
            immutable = true,
        }),
        instances = GPUBuffer.new({ size = buffer.len(self.instanceData), usage = 'vertex' }),
        uniforms = uniforms,
        group = GPUBindGroup.new({
            layout = frame,
            ubos = { { slot = 0, buffer = uniforms } },
            textures = { { slot = 1, view = legends.image:view() } },
            samplers = { { slot = 2, sampler = GPUSampler.new({ min = 'linear', mag = 'linear' }) } },
        }),
        sampler = ImageSampler('clamp', 'clamp', 'bilinear'),
        samples = samples,
        colorView = nil,
        depthView = nil,
    }
end

local function camera(self: Keyboard, distance: number): (Mat4, Vector)
    local eye = Vector.xyz(0, Letters.FLOOR + EYE_HEIGHT + EYE_CLIMB * distance, Letters.Z + distance)
    local ahead = Vector.xyz(0, eye.y, eye.z - 1)
    local view = Mat4.lookAt(eye, ahead, Vector.xyz(0, 1, 0))
    local projection = Mat4.perspective(FOV, self.width / self.height, 1, 200)
    return Mat4.fromTranslation(self.shiftX, self.shiftY, 0) * projection * view, eye
end

-- Screen box of the keyboard and the tallest, widest word, in clip units.
local function extent(self: Keyboard, distance: number): (number, number, number)
    local m = camera(self, distance)
    local wide, low, high = 0, math.huge, -math.huge
    local function see(x: number, y: number, z: number)
        local p = m:transformPoint(x, y, z)
        wide = math.max(wide, math.abs(p.x))
        low = math.min(low, p.y)
        high = math.max(high, p.y)
    end
    see(fromBoard(PLATE_HALF_W, -0.42, PLATE_HALF_D))
    see(fromBoard(PLATE_HALF_W, 0.2, -PLATE_HALF_D))
    see(Letters.MAX_WIDTH / 2, Letters.FLOOR + Letters.MAX_SIZE, Letters.Z)
    return wide, low, high
end

-- The canvas covers the whole stage, so shards can fly anywhere; `top` and
-- `bottom` are the points the HUD keeps for itself.
function M.place(self: Keyboard, width: number, height: number, top: number, bottom: number, scale: number)
    self.left = 0
    self.top = 0
    self.width = math.max(1, width)
    self.height = math.max(1, height)
    self.shiftX, self.shiftY = 0, 0

    -- Pull the camera back only as far as the scene needs.
    local room = 2 * math.max(0.2, 1 - (top + bottom) / self.height)
    local near, far = 9, 160
    for _ = 1, 22 do
        local middle = (near + far) / 2
        local wide, low, high = extent(self, middle)
        if wide < 0.96 and high - low < room then
            far = middle
        else
            near = middle
        end
    end
    self.distance = far
    local _, low, high = extent(self, far)
    local centre = (bottom - top) / self.height
    self.shiftY = centre - (low + high) / 2
    self.viewProj = camera(self, far)

    local gpu = self.gpu
    if gpu == nil then
        return
    end
    local pixels = math.min(scale, math.sqrt(MAX_PIXELS / (self.width * self.height)))
    local w = math.max(1, math.floor(self.width * pixels + 0.5))
    local h = math.max(1, math.floor(self.height * pixels + 0.5))
    self.pixelScale = w / self.width
    gpu.canvas:resize(w, h)
    gpu.depthView = GPUTexture.new({
        width = w,
        height = h,
        format = 'depth24plus-stencil8',
        renderTarget = true,
        sampleCount = gpu.samples,
    }):view()
    gpu.colorView = if gpu.samples > 1
        then GPUTexture.new({
            width = w,
            height = h,
            format = gpu.canvas.format,
            renderTarget = true,
            sampleCount = gpu.samples,
        }):view()
        else nil
end

-- Where a world point lands on the stage.
function M.toStage(self: Keyboard, x: number, y: number, z: number): (number, number)
    local p = self.viewProj:transformPoint(x, y, z)
    return self.left + (p.x * 0.5 + 0.5) * self.width, self.top + (0.5 - p.y * 0.5) * self.height
end

-- Stage position of the middle of a key's top, and the length of one key there.
function M.project(self: Keyboard, key: Key): (number, number, number)
    local x0 = M.toStage(self, fromBoard(key.x - 0.5, KEY_HEIGHT, key.z))
    local x1 = M.toStage(self, fromBoard(key.x + 0.5, KEY_HEIGHT, key.z))
    local x, y = M.toStage(self, fromBoard(key.x, KEY_HEIGHT, key.z))
    return x, y, x1 - x0
end

-- The key whose top is nearest the point, if the point is on one.
function M.pick(self: Keyboard, x: number, y: number): Key?
    local best: Key? = nil
    local nearest = math.huge
    for _, key in self.keys do
        local kx, ky, unit = M.project(self, key)
        local away = math.abs(y - ky)
        if math.abs(x - kx) <= key.halfW * unit * 1.08 and away <= unit * 0.45 and away < nearest then
            best = key
            nearest = away
        end
    end
    return best
end

local function addLight(self: Keyboard, x: number, y: number, z: number, color: { number }, power: number)
    local light = self.lights[self.nextLight]
    self.nextLight = self.nextLight % #self.lights + 1
    light.x = x
    light.y = y
    light.z = z
    light.power = power
    light.color = color
end

-- A burst of light in front of the word, at world x.
function M.flare(self: Keyboard, x: number, color: Color, power: number)
    local bx, by, bz = toBoard(x, Letters.FLOOR + 1.3, Letters.Z + 1.1)
    addLight(self, bx, by, bz, floats(color), 6 * power)
end

function M.strike(self: Keyboard, key: Key, color: Color, power: number)
    local rgb = floats(color)
    key.held = true
    key.velocity = 26
    key.glow = 2.2 * power
    key.glowColor = rgb
    addLight(self, key.x, KEY_HEIGHT + 0.7, key.z, rgb, 5 * power)
end

function M.ripple(self: Keyboard, key: Key, strength: number)
    local ripple = self.ripples[self.nextRipple]
    self.nextRipple = self.nextRipple % #self.ripples + 1
    ripple.x = key.x
    ripple.z = key.z
    ripple.age = 0
    ripple.strength = strength
end

function M.release(self: Keyboard, key: Key)
    key.held = false
end

function M.advance(self: Keyboard, seconds: number)
    self.time += seconds
    -- Fixed steps keep the springs stable through a slow frame.
    local steps = math.clamp(math.ceil(seconds / 0.004), 1, 16)
    local dt = math.min(seconds, 0.064) / steps
    for _, key in self.keys do
        local rest = if key.held then 1 else 0
        for _ = 1, steps do
            key.velocity += ((rest - key.press) * 1500 - key.velocity * 38) * dt
            key.press = math.clamp(key.press + key.velocity * dt, -0.4, 1.25)
        end
        key.glow *= math.exp(-seconds * 6)
    end
    for _, light in self.lights do
        light.power *= math.exp(-seconds * 7)
    end
    for _, ripple in self.ripples do
        ripple.age += seconds
    end
end

local function drawLegends(self: Keyboard)
    local canvas, font = self.legends, self.legendFont
    if canvas == nil or font == nil then
        return
    end
    local renderer = canvas:beginFrame({ clearColor = 0 })
    local paint = Paint.with({ color = palette.white })
    for _, key in self.keys do
        if key.cell < 26 then
            local text = Text.new()
            text:append(string.upper(key.id), { font = font, size = 92, paint = paint })
            local low, high = text:bounds()
            renderer:save()
            renderer:transform(Mat2D.withTranslation(
                (key.cell % 8) * 128 + 64 - (low.x + high.x) / 2,
                math.floor(key.cell / 8) * 128 + 64 - (low.y + high.y) / 2
            ))
            text:draw(renderer)
            renderer:restore()
        end
    end
    canvas:endFrame()
end

local function write4(data: buffer, at: number, a: number, b: number, c: number, d: number)
    buffer.writef32(data, at, a)
    buffer.writef32(data, at + 4, b)
    buffer.writef32(data, at + 8, c)
    buffer.writef32(data, at + 12, d)
end

local function writeInstances(self: Keyboard, target: string, idle: number)
    local data = self.instanceData
    write4(data, 0, 0, -0.42, 0, PLATE_HALF_W)
    write4(data, 16, PLATE_HALF_D, 0.4, 0, -1)
    write4(data, 32, PLATE[1], PLATE[2], PLATE[3], PLATE[4])
    write4(data, 48, 0, 0, 0, 0)
    local next = floats(palette.target)
    for i, key in self.keys do
        local at = i * INSTANCE_BYTES
        local glow = key.glow
        local c = key.glowColor
        local r, g, b = c[1] * glow, c[2] * glow, c[3] * glow
        local ink = 1.5 + glow
        if key.id == target then
            local pulse = 0.75 + 0.25 * math.sin(self.time * 9)
            r += next[1] * pulse
            g += next[2] * pulse
            b += next[3] * pulse
        end
        -- On the title and results screens a slow wave keeps the metal alive.
        local press = key.press + idle * (0.5 + 0.5 * math.sin(self.time * 2.2 - key.x * 0.7 - key.z * 0.5))
        local m = if key.id == target and key.cell < 26 then BLUE else key.metal
        write4(data, at, key.x, 0, key.z, key.halfW)
        write4(data, at + 16, 0.46, KEY_HEIGHT, press, key.cell)
        write4(data, at + 32, m[1], m[2], m[3], m[4])
        write4(data, at + 48, r, g, b, ink)
    end
end

local function writeUniforms(self: Keyboard)
    local data = self.uniformData
    local m, eye = camera(self, self.distance)
    m:writeToBuffer(data, 0)
    write4(data, 64, eye.x, eye.y, eye.z, self.time)
    for i, light in self.lights do
        local c = light.color
        write4(data, 80 + (i - 1) * 16, light.x, light.y, light.z, light.power)
        write4(data, 208 + (i - 1) * 16, c[1], c[2], c[3], 0)
    end
    for i, ripple in self.ripples do
        write4(data, 336 + (i - 1) * 16, ripple.x, ripple.z, ripple.age, ripple.strength)
    end
    local word = self.letters
    local r, g, b = Letters.ember(word)
    write4(data, 400, if #word.letters > 0 then word.halfWidth else 0, word.size, Letters.Z, Letters.FLOOR)
    write4(data, 416, r, g, b, 0)
    write4(data, 432, math.cos(BOARD_TILT), math.sin(BOARD_TILT), BOARD_DROP, -PLATE_HALF_D)
end

function M.draw(self: Keyboard, renderer: Renderer, target: string, idle: number)
    local gpu = self.gpu
    if gpu == nil or gpu.depthView == nil then
        return
    end
    if not self.legendsReady then
        drawLegends(self)
        self.legendsReady = true
    end
    writeInstances(self, target, idle)
    writeUniforms(self)
    Letters.write(self.letters)
    gpu.instances:write(self.instanceData)
    gpu.uniforms:write(self.uniformData)

    local shadows = gpu.canvas:beginRenderPass({
        label = 'shadows',
        color = { { view = gpu.shadow, loadOp = 'clear', storeOp = 'store', clearColor = { 0, 0, 0, 0 } } },
    })
    Letters.drawShadows(self.letters, shadows, gpu.group)
    shadows:finish()

    local color: ColorAttachment = if gpu.colorView
        then {
            view = gpu.colorView,
            resolveTarget = gpu.canvas:colorView(),
            loadOp = 'clear',
            storeOp = 'discard',
            clearColor = { 0, 0, 0, 0 },
        }
        else { loadOp = 'clear', storeOp = 'store', clearColor = { 0, 0, 0, 0 } }
    local pass = gpu.canvas:beginRenderPass({
        label = 'stage',
        color = { color },
        depthStencil = {
            view = gpu.depthView,
            depthLoadOp = 'clear',
            depthStoreOp = 'discard',
            depthClearValue = 1,
        },
    })
    pass:setBindGroup(0, gpu.group)
    pass:setPipeline(gpu.floor)
    Letters.bind(self.letters, pass)
    pass:setBindGroup(2, gpu.shadowGroup)
    pass:draw(4)
    pass:setPipeline(gpu.pipeline)
    pass:setVertexBuffer(0, gpu.vertices)
    pass:setVertexBuffer(1, gpu.instances)
    pass:setIndexBuffer(gpu.indices, 'uint16')
    pass:drawIndexed(indexCount, #self.keys + 1)
    Letters.draw(self.letters, pass)
    pass:finish()

    renderer:save()
    renderer:transform(Mat2D.withScaleAndTranslation(1 / self.pixelScale, 1 / self.pixelScale, self.left, self.top))
    renderer:drawImage(gpu.canvas.image, gpu.sampler, 'srcOver', 1)
    renderer:restore()
end

return M
