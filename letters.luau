-- The word as standing 3D letters. Each hit cracks its letter open on a glowing
-- core; the last one blows the whole word apart and the next one rises.
local forms = require('letterforms')

type Mesh = { first: number, count: number, x: number, y: number }
type Glyph = { width: number, whole: { Mesh }, shards: { Mesh }, core: { Mesh } }
type Letter = {
    glyph: Glyph,
    -- In letter heights: from the middle of the word, and up from the floor.
    x: number,
    y: number,
    delay: number,
    cracked: boolean,
    -- How far the shards have sprung apart: 0 closed, 1 resting open.
    open: number,
    velocity: number,
    heat: number,
    shake: number,
    lean: { number },
    color: { number },
}
type Debris = {
    mesh: Mesh,
    x: number, y: number, z: number,
    vx: number, vy: number, vz: number,
    rx: number, ry: number, rz: number,
    wx: number, wy: number, wz: number,
    size: number,
    age: number,
    life: number,
    color: { number },
}
type Gpu = {
    vertices: GPUBuffer,
    indices: GPUBuffer,
    objects: GPUBuffer,
    pipeline: GPUPipeline,
    shadowPipeline: GPUPipeline,
    group: GPUBindGroup,
}

export type Letters = {
    letters: { Letter },
    debris: { Debris },
    size: number,
    -- Of everything standing, one row or two.
    height: number,
    halfWidth: number,
    age: number,
    time: number,
    focus: number,
    miss: number,
    calm: boolean,
    gpu: Gpu?,
    objectData: buffer,
    draws: { Mesh },
}

local M = {}

-- Where the word stands: behind the keyboard, on the same floor.
M.Z = -3.7
M.FLOOR = -0.42
M.MAX_SIZE = 2.9
M.MAX_WIDTH = 14

local CAP = 617
local DEPTH = 105 / CAP
local BEVEL = 17 / CAP
local GAP = 46 / CAP
-- Uniform offsets must be a multiple of 256 on some devices.
local OBJECT_STRIDE = 256
local OBJECT_BYTES = 80
local MAX_OBJECTS = 400
local MAX_DEBRIS = 240
-- From one row's floor to the next, in letter heights.
local ROW = 1.14

-- A space stands in line like a letter, so indexes match the text.
local glyphs: { [string]: Glyph } = { [' '] = { width = 0.26, whole = {}, shards = {}, core = {} } }
local chip: Mesh = { first = 0, count = 0, x = 0, y = 0 }

-- Every shard of every letter in one vertex and one index buffer.
local function buildMesh(): (buffer, buffer)
    local vertices: { number } = {}
    local indices: { number } = {}
    local count = 0
    -- kind: 0 polished face, 1 broken face, 2 core. rim: 1 on the bevel.
    local function vertex(x: number, y: number, z: number, kind: number, nx: number, ny: number, nz: number, rim: number): number
        for _, value in { x, y, z, kind, nx, ny, nz, rim } do
            table.insert(vertices, value)
        end
        count += 1
        return count - 1
    end
    local function quad(a: number, b: number, c: number, d: number)
        for _, index in { a, b, c, c, b, d } do
            table.insert(indices, index)
        end
    end

    local function add(shard: forms.Shard, left: number, core: boolean): Mesh
        local first = #indices
        local sx, sy, total = 0, 0, 0
        for i = 1, #shard.rings[1].points, 2 do
            sx += shard.rings[1].points[i]
            sy += shard.rings[1].points[i + 1]
            total += 1
        end
        local cx, cy = sx / total, sy / total
        local depth = if core then DEPTH * 0.7 else DEPTH
        local bevel = if core then 0 else BEVEL
        local front: { { number } } = {}

        for _, ring in shard.rings do
            local n = #ring.points / 2
            local px: { number }, py: { number } = {}, {}
            for i = 1, n do
                px[i] = (ring.points[i * 2 - 1] - cx) / CAP
                py[i] = (ring.points[i * 2] - cy) / CAP
            end
            local nx: { number }, ny: { number } = {}, {}
            for i = 1, n do
                local j = i % n + 1
                local dx, dy = px[j] - px[i], py[j] - py[i]
                local length = math.max(1e-6, math.sqrt(dx * dx + dy * dy))
                nx[i], ny[i] = dy / length, -dx / length
            end
            local ix: { number }, iy: { number } = {}, {}
            for i = 1, n do
                local p = (i - 2) % n + 1
                local dot = nx[p] * nx[i] + ny[p] * ny[i]
                local k = bevel / math.max(0.35, 1 + dot)
                ix[i] = px[i] - (nx[p] + nx[i]) * k
                iy[i] = py[i] - (ny[p] + ny[i]) * k
                table.insert(front, { ix[i], iy[i] })
            end
            -- Round outlines shade smoothly; real corners stay crisp.
            local function normal(edge: number, other: number): (number, number)
                if nx[edge] * nx[other] + ny[edge] * ny[other] > 0.75 and ring.cuts[edge] == ring.cuts[other] then
                    local x, y = nx[edge] + nx[other], ny[edge] + ny[other]
                    local length = math.sqrt(x * x + y * y)
                    return x / length, y / length
                end
                return nx[edge], ny[edge]
            end
            for i = 1, n do
                local j = i % n + 1
                local ax, ay = normal(i, (i - 2) % n + 1)
                local bx, by = normal(i, j)
                local kind = if core then 2 else ring.cuts[i]
                local shoulder = depth - bevel
                quad(
                    vertex(px[i], py[i], -depth, kind, ax, ay, 0, 0),
                    vertex(px[j], py[j], -depth, kind, bx, by, 0, 0),
                    vertex(px[i], py[i], shoulder, kind, ax, ay, 0, 0),
                    vertex(px[j], py[j], shoulder, kind, bx, by, 0, 0)
                )
                if not core then
                    quad(
                        vertex(px[i], py[i], shoulder, 0, ax, ay, 0.2, 1),
                        vertex(px[j], py[j], shoulder, 0, bx, by, 0.2, 1),
                        vertex(ix[i], iy[i], depth, 0, ax * 0.3, ay * 0.3, 1, 1),
                        vertex(ix[j], iy[j], depth, 0, bx * 0.3, by * 0.3, 1, 1)
                    )
                end
            end
        end
        local kind = if core then 2 else 0
        for _, side in { 1, -1 } do
            local base = count
            for _, p in front do
                vertex(p[1], p[2], depth * side, kind, 0, 0, side, 0)
            end
            for _, index in shard.triangles do
                table.insert(indices, base + index)
            end
        end
        return { first = first, count = #indices - first, x = (cx - left) / CAP, y = cy / CAP }
    end

    for code = 97, 122 do
        local id = string.char(code)
        local form = forms[id]
        local glyph: Glyph = { width = (form.right - form.left) / CAP, whole = {}, shards = {}, core = {} }
        for _, shard in form.whole do
            table.insert(glyph.whole, add(shard, form.left, false))
        end
        for _, shard in form.shards do
            table.insert(glyph.shards, add(shard, form.left, false))
        end
        for _, shard in form.core do
            table.insert(glyph.core, add(shard, form.left, true))
        end
        glyphs[id] = glyph
    end

    -- A lopsided tetrahedron, for the crumbs.
    local first = #indices
    local corners = { { 0, 0.6, 0 }, { -0.5, -0.4, 0.3 }, { 0.6, -0.3, 0.2 }, { 0, -0.2, -0.6 } }
    for _, face in { { 1, 2, 3 }, { 1, 3, 4 }, { 1, 4, 2 }, { 2, 4, 3 } } do
        local a, b, c = corners[face[1]], corners[face[2]], corners[face[3]]
        local x, y, z = a[1] + b[1] + c[1], a[2] + b[2] + c[2], a[3] + b[3] + c[3]
        for _, p in { a, b, c } do
            table.insert(indices, vertex(p[1], p[2], p[3], 1, x, y, z, 0))
        end
    end
    chip = { first = first, count = #indices - first, x = 0, y = 0 }

    assert(count < 65536, 'letter mesh needs 32-bit indices')
    local vertexData = buffer.create(#vertices * 4)
    for i, value in vertices do
        buffer.writef32(vertexData, (i - 1) * 4, value)
    end
    local indexData = buffer.create(#indices * 2)
    for i, value in indices do
        buffer.writeu16(indexData, (i - 1) * 2, value)
    end
    return vertexData, indexData
end

local function floats(color: Color): { number }
    local c = Color.toFloat(color)
    return { c[1] ^ 2.2, c[2] ^ 2.2, c[3] ^ 2.2 }
end

function M.new(): Letters
    return {
        letters = {},
        debris = {},
        size = 1,
        height = 1,
        halfWidth = 0,
        age = 0,
        time = 0,
        focus = 0,
        miss = 0,
        calm = false,
        gpu = nil,
        objectData = buffer.create(MAX_OBJECTS * OBJECT_STRIDE),
        draws = {},
    }
end

-- Layout of the per-shard uniforms.
function M.layout(shader: Shader): GPUBindGroupLayout
    return GPUBindGroupLayout.new({ shader = shader, groupIndex = 1, dynamicUBOs = { 0 } })
end

-- `frame` is the bind group layout shared with the keyboard (camera, lights).
function M.init(self: Letters, shader: Shader, frame: GPUBindGroupLayout, format: ColorFormat, samples: number)
    local vertexData, indexData = buildMesh()
    local objectLayout = M.layout(shader)
    local vertexLayout: { VertexBufferLayout } = {
        {
            stride = 32,
            attributes = {
                { format = 'float32x4', slot = 0, offset = 0 },
                { format = 'float32x4', slot = 1, offset = 16 },
            },
        },
    }
    local objects = GPUBuffer.new({ size = MAX_OBJECTS * OBJECT_STRIDE, usage = 'uniform' })
    self.gpu = {
        vertices = GPUBuffer.new({ size = buffer.len(vertexData), usage = 'vertex', data = vertexData, immutable = true }),
        indices = GPUBuffer.new({ size = buffer.len(indexData), usage = 'index', data = indexData, immutable = true }),
        objects = objects,
        pipeline = GPUPipeline.new({
            vertex = { module = shader, entryPoint = 'vs_letter' },
            fragment = { module = shader, entryPoint = 'fs_letter' },
            vertexLayout = vertexLayout,
            bindGroupLayouts = { frame, objectLayout },
            colorTargets = { { format = format } },
            depthStencil = { format = 'depth24plus-stencil8', compare = 'less', write = true },
            cullMode = 'none',
            sampleCount = samples,
        }),
        shadowPipeline = GPUPipeline.new({
            vertex = { module = shader, entryPoint = 'vs_shadow' },
            fragment = { module = shader, entryPoint = 'fs_shadow' },
            vertexLayout = vertexLayout,
            bindGroupLayouts = { frame, objectLayout },
            colorTargets = { { format = format } },
            cullMode = 'none',
        }),
        group = GPUBindGroup.new({
            layout = objectLayout,
            ubos = { { slot = 0, buffer = objects, offset = 0, size = OBJECT_BYTES } },
        }),
    }
end

local function widthOf(text: string): number
    local width = -GAP
    for i = 1, #text do
        width += glyphs[string.sub(text, i, i)].width + GAP
    end
    return math.max(1, width)
end

-- One row, or two broken at the space that lets the letters stand tallest.
-- Returns the size and the index of that space, 0 for one row.
local function fit(text: string): (number, number)
    local size, split = math.min(M.MAX_SIZE, M.MAX_WIDTH / widthOf(text)), 0
    for i = 1, #text do
        if string.sub(text, i, i) == ' ' then
            local wide = math.max(widthOf(string.sub(text, 1, i - 1)), widthOf(string.sub(text, i + 1)))
            local tall = math.min(M.MAX_SIZE / (1 + ROW), M.MAX_WIDTH / wide)
            if tall > size then
                size, split = tall, i
            end
        end
    end
    return size, split
end

-- Stands a new word or phrase up. An empty string leaves the floor bare.
function M.show(self: Letters, word: string)
    self.letters = {}
    self.age = 0
    self.miss = 0
    local size, split = fit(word)
    local top = if split > 0 then widthOf(string.sub(word, 1, split - 1)) else 0
    local bottom = widthOf(string.sub(word, split + 1))
    self.size = size
    self.height = if split > 0 then size * (1 + ROW) else size
    self.halfWidth = if word == '' then 0 else math.max(top, bottom) * size / 2
    local x = -(if split > 0 then top else bottom) / 2
    for i = 1, #word do
        if split > 0 and i == split + 1 then
            x = -bottom / 2
        end
        local glyph = glyphs[string.sub(word, i, i)]
        local lean: { number } = {}
        for _ = 1, #glyph.shards * 2 do
            table.insert(lean, math.random() - 0.5)
        end
        table.insert(self.letters, {
            glyph = glyph,
            x = x,
            y = if i <= split then ROW else 0,
            delay = (i - 1) * 0.012,
            cracked = false,
            open = 0,
            velocity = 0,
            heat = 0,
            shake = 0,
            lean = lean,
            color = { 0, 0, 0 },
        })
        x += glyph.width + GAP
    end
end

local function addDebris(self: Letters, piece: Debris)
    if #self.debris >= MAX_DEBRIS then
        table.remove(self.debris, 1)
    end
    table.insert(self.debris, piece)
end

local function addChips(self: Letters, x: number, y: number, spread: number, count: number, power: number, color: { number })
    for _ = 1, count do
        local a = math.random() * math.pi * 2
        local speed = (1.5 + math.random() * 4) * power
        addDebris(self, {
            mesh = chip,
            x = x + (math.random() - 0.5) * spread,
            y = y + (math.random() - 0.5) * spread,
            z = M.Z + 0.3,
            vx = math.cos(a) * speed,
            vy = math.sin(a) * speed + 2.5,
            vz = 1 + math.random() * 4 * power,
            rx = math.random() * 6, ry = math.random() * 6, rz = math.random() * 6,
            wx = (math.random() - 0.5) * 24, wy = (math.random() - 0.5) * 24, wz = (math.random() - 0.5) * 24,
            size = self.size * (0.02 + math.random() * 0.05),
            age = 0,
            life = 0.35 + math.random() * 0.35,
            color = color,
        })
    end
end

-- Keeps the whole word under the floor until `rise` calls its letters up.
function M.hide(self: Letters)
    for _, letter in self.letters do
        letter.delay = math.huge
    end
end

function M.rise(self: Letters, index: number)
    local letter = self.letters[index]
    if letter and letter.delay == math.huge then
        letter.delay = self.age
    end
end

-- Middle of a letter's face, in world space; of the whole word without one.
function M.center(self: Letters, index: number): (number, number, number)
    local letter = self.letters[index]
    local x = if letter then (letter.x + letter.glyph.width / 2) * self.size else 0
    local y = if letter then (letter.y + 0.48) * self.size else self.height * 0.48
    return x, M.FLOOR + y, M.Z + DEPTH * self.size
end

function M.crack(self: Letters, index: number, color: Color, power: number)
    local letter = self.letters[index]
    if letter == nil then
        return
    end
    letter.cracked = true
    letter.velocity = 26
    letter.heat = 3.4 * power
    letter.color = floats(color)
    local x, y = M.center(self, index)
    addChips(self, x, y, self.size * 0.6, if self.calm then 3 else 9, 1, letter.color)
end

function M.stumble(self: Letters, index: number)
    local letter = self.letters[index]
    if letter then
        letter.shake = 1
    end
    self.miss = 1
end

-- Blows the standing word apart.
function M.shatter(self: Letters, color: Color)
    local rgb = floats(color)
    local force = if self.calm then 0.45 else 1
    -- A long phrase has shards enough of its own.
    local chips = math.min(if self.calm then 2 else 7, math.ceil(50 / math.max(1, #self.letters)))
    for i, letter in self.letters do
        for _, mesh in letter.glyph.shards do
            local x = (letter.x + mesh.x) * self.size
            local up = letter.y + mesh.y
            local y = M.FLOOR + up * self.size
            -- Outward and up, so the way is clear for the next word.
            local side = if x == 0 then 1 else math.sign(x)
            addDebris(self, {
                mesh = mesh,
                x = x, y = y, z = M.Z,
                vx = (x * 2.2 + side * (6 + math.random() * 7)) * force,
                vy = (6 + up * 8 * self.size / self.height + math.random() * 5) * force,
                vz = (math.random() * 5 - 2) * force,
                rx = 0, ry = 0, rz = 0,
                wx = (math.random() - 0.5) * 13, wy = (math.random() - 0.5) * 13, wz = (math.random() - 0.5) * 13,
                size = self.size,
                age = 0,
                life = 0.34 + math.random() * 0.16,
                color = rgb,
            })
        end
        local x, y = M.center(self, i)
        addChips(self, x, y, self.size * 0.7, chips, 1.9, rgb)
    end
    self.letters = {}
end

function M.advance(self: Letters, seconds: number, focus: number)
    self.time += seconds
    self.age += seconds
    self.focus = focus
    self.miss *= math.exp(-seconds * 6)
    local steps = math.clamp(math.ceil(seconds / 0.004), 1, 16)
    local dt = math.min(seconds, 0.064) / steps
    for _, letter in self.letters do
        if letter.cracked then
            for _ = 1, steps do
                letter.velocity += ((1 - letter.open) * 520 - letter.velocity * 17) * dt
                letter.open = math.clamp(letter.open + letter.velocity * dt, 0, 2)
            end
            -- The core flares, then settles to an ember that keeps glowing.
            letter.heat = 0.8 + (letter.heat - 0.8) * math.exp(-seconds * 6)
        end
        letter.shake *= math.exp(-seconds * 9)
    end
    local i = 1
    while i <= #self.debris do
        local d = self.debris[i]
        d.age += seconds
        if d.age >= d.life then
            self.debris[i] = self.debris[#self.debris]
            self.debris[#self.debris] = nil
        else
            d.vy -= 17 * seconds
            d.x += d.vx * seconds
            d.y += d.vy * seconds
            d.z += d.vz * seconds
            d.rx += d.wx * seconds
            d.ry += d.wy * seconds
            d.rz += d.wz * seconds
            i += 1
        end
    end
end

-- Glow the word throws on the floor: rgb and strength.
function M.ember(self: Letters): (number, number, number)
    local r, g, b = 0, 0, 0
    for _, letter in self.letters do
        if letter.cracked then
            local k = letter.heat / #self.letters
            r += letter.color[1] * k
            g += letter.color[2] * k
            b += letter.color[3] * k
        end
    end
    return r, g, b
end

-- Fills the per-shard uniforms. Call before the render pass opens.
function M.write(self: Letters)
    local gpu = self.gpu
    if gpu == nil then
        return
    end
    local data = self.objectData
    table.clear(self.draws)
    local function object(
        mesh: Mesh, x: number, y: number, z: number, size: number,
        rx: number, ry: number, rz: number,
        color: { number }, heat: number, cracked: number, focus: number, miss: number
    )
        if #self.draws >= MAX_OBJECTS then
            return
        end
        local at = #self.draws * OBJECT_STRIDE
        table.insert(self.draws, mesh)
        local cx, sx = math.cos(rx), math.sin(rx)
        local cy, sy = math.cos(ry), math.sin(ry)
        local cz, sz = math.cos(rz), math.sin(rz)
        local rows = {
            cz * cy * size, (cz * sy * sx - sz * cx) * size, (cz * sy * cx + sz * sx) * size, x,
            sz * cy * size, (sz * sy * sx + cz * cx) * size, (sz * sy * cx - cz * sx) * size, y,
            -sy * size, cy * sx * size, cy * cx * size, z,
            color[1], color[2], color[3], heat,
            cracked, focus, miss, mesh.x * 3 + mesh.y * 7,
        }
        for i, value in rows do
            buffer.writef32(data, at + (i - 1) * 4, value)
        end
    end

    local size = self.size
    for i, letter in self.letters do
        -- Rises out of the floor with a little overshoot, left to right.
        if letter.delay == math.huge then
            continue
        end
        local t = math.clamp((self.age - letter.delay) / 0.2, 0, 1)
        local u = t - 1
        local rise = 1 + 2.4 * u * u * u + 1.4 * u * u
        local dx = math.sin(self.time * 75) * letter.shake * size * 0.06
        local focus = if i == self.focus then 1 else 0
        local z = M.Z - (1 - t) * 3
        local middle = letter.glyph.width / 2
        local base = M.FLOOR + letter.y * size - (1 - rise) * self.height * 1.15
        local open = letter.open
        for n, mesh in if letter.cracked then letter.glyph.shards else letter.glyph.whole do
            local tilt, turn = letter.lean[n * 2 - 1] or 0, letter.lean[n * 2] or 0
            object(
                mesh,
                (letter.x + mesh.x + (mesh.x - middle) * 0.2 * open) * size + dx,
                base + (mesh.y + math.max(0, mesh.y - 0.22) * 0.24 * open) * size,
                z + turn * 0.2 * open * size,
                size,
                0, turn * 0.22 * open, tilt * 0.16 * open,
                letter.color, letter.heat, if letter.cracked then 1 else 0, focus, focus * self.miss
            )
        end
        if letter.cracked then
            for _, mesh in letter.glyph.core do
                object(
                    mesh,
                    (letter.x + mesh.x) * size + dx,
                    base + (mesh.y * (1 + 0.12 * math.min(1, open)) + 0.01) * size,
                    z, size, 0, 0, 0,
                    letter.color, letter.heat, 1, 0, 0
                )
            end
        end
    end
    for _, d in self.debris do
        local left = 1 - d.age / d.life
        local shrink = math.min(1, left * 2.2)
        object(d.mesh, d.x, d.y, d.z, d.size * shrink, d.rx, d.ry, d.rz, d.color, 0.8 + left * 2, 1, 0, 0)
    end
    if #self.draws > 0 then
        gpu.objects:write(data, 0, 0, #self.draws * OBJECT_STRIDE)
    end
end

-- The floor's pipeline names the shard group without reading it, and a named
-- group must be set.
function M.bind(self: Letters, pass: GPURenderPass)
    local gpu = self.gpu
    if gpu then
        pass:setBindGroup(1, gpu.group, { 0 })
    end
end

local function drawAll(self: Letters, pass: GPURenderPass, gpu: Gpu, pipeline: GPUPipeline)
    pass:setPipeline(pipeline)
    pass:setVertexBuffer(0, gpu.vertices)
    pass:setIndexBuffer(gpu.indices, 'uint16')
    for i, mesh in self.draws do
        pass:setBindGroup(1, gpu.group, { (i - 1) * OBJECT_STRIDE })
        pass:drawIndexed(mesh.count, 1, mesh.first)
    end
end

function M.draw(self: Letters, pass: GPURenderPass)
    local gpu = self.gpu
    if gpu and #self.draws > 0 then
        drawAll(self, pass, gpu, gpu.pipeline)
    end
end

-- Draws every shard flattened onto the floor, into the shadow map.
function M.drawShadows(self: Letters, pass: GPURenderPass, frameGroup: GPUBindGroup)
    local gpu = self.gpu
    if gpu and #self.draws > 0 then
        pass:setBindGroup(0, frameGroup)
        drawAll(self, pass, gpu, gpu.shadowPipeline)
    end
end

return M
