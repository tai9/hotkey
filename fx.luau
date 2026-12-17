-- Anime hit effects, all Rive vector paths: impact stars, shock rings, slashes,
-- flares, lightning, shards, sparks, speed lines and katakana sound effects.
local palette = require('palette')

type Burst = {
    x: number,
    y: number,
    size: number,
    age: number,
    life: number,
    angle: number,
    hue: number,
    star: number,
    style: number,
    miss: boolean,
}
type Spark = {
    x: number,
    y: number,
    vx: number,
    vy: number,
    age: number,
    life: number,
    width: number,
    hue: number,
}
type Shout = {
    path: Path,
    -- Half the word's width in path units, outline and slant included.
    half: number,
    x: number,
    y: number,
    size: number,
    age: number,
    life: number,
    angle: number,
    color: Color,
}

-- VieSpeak's four-point sparkle, bursting behind the letters.
type Cheer = { x: number, y: number, size: number, age: number }

type Confetti = {
    x: number, y: number, vx: number, vy: number,
    angle: number, spin: number, size: number,
    age: number, life: number, hue: number,
}

export type Fx = {
    bursts: { Burst },
    sparks: { Spark },
    shouts: { Shout },
    strikes: number,
    shake: number,
    shakeTime: number,
    flash: number,
    flashColor: Color,
    sinceFlash: number,
    lines: number,
    linesClock: number,
    linesPath: Path,
    sparkPaths: { Path },
    fill: Paint,
    stroke: Paint,
    glow: Paint,
    stars: { Path },
    bolts: { Path },
    circle: Path,
    slash: Path,
    flare: Path,
    shards: Path,
    cross: Path,
    sparkle: Path,
    beam: Path,
    beamGlow: Paint,
    cheers: { Cheer },
    confetti: { Confetti },
    paper: Path,
    words: { [string]: Path },
    calm: boolean,
}

local M = {}

local MAX_SPARKS = 260
local MAX_BURSTS = 18
local WHITE_HUE = #palette.hits + 1
-- Full-screen flashes stay well under three a second.
local FLASH_GAP = 0.6
local CHEER_LIFE = 0.5
-- Seconds a beam needs to reach the letter, and to burn out after it lands.
M.BEAM_FLIGHT = 0.07
M.BEAM_FADE = 0.13

local function fade(color: Color, opacity: number): Color
    return Color.rgba(
        Color.red(color) :: number,
        Color.green(color) :: number,
        Color.blue(color) :: number,
        math.floor(math.clamp(opacity, 0, 1) * 255 + 0.5)
    )
end

local function polygon(path: Path, points: { Vector })
    for i, point in points do
        if i == 1 then
            path:moveTo(point)
        else
            path:lineTo(point)
        end
    end
    path:close()
end

-- A tapered stroke. Always winds clockwise, so overlaps stay filled.
local function blade(path: Path, x0: number, y0: number, w0: number, x1: number, y1: number, w1: number)
    local dx, dy = x1 - x0, y1 - y0
    local length = math.max(0.0001, math.sqrt(dx * dx + dy * dy))
    local px, py = -dy / length, dx / length
    polygon(path, {
        Vector.xy(x0 - px * w0, y0 - py * w0),
        Vector.xy(x1 - px * w1, y1 - py * w1),
        Vector.xy(x1 + px * w1, y1 + py * w1),
        Vector.xy(x0 + px * w0, y0 + py * w0),
    })
end

local function makeStar(spikes: number): Path
    local path = Path.new()
    local points: { Vector } = {}
    for i = 0, spikes * 2 - 1 do
        local a = math.pi * i / spikes + (math.random() - 0.5) * 0.22
        local r = if i % 2 == 0 then 0.72 + math.random() * 0.5 else 0.36 + math.random() * 0.1
        table.insert(points, Vector.xy(math.cos(a) * r, math.sin(a) * r))
    end
    polygon(path, points)
    return path
end

local function makeBolts(): Path
    local path = Path.new()
    for i = 0, 3 do
        local a = math.pi * 0.5 * i + math.random() * 0.8
        local x, y = math.cos(a) * 0.45, math.sin(a) * 0.45
        for step = 1, 4 do
            local bend = a + (if step % 2 == 0 then 0.75 else -0.75)
            local nx = x + math.cos(bend) * 0.36
            local ny = y + math.sin(bend) * 0.36
            blade(path, x, y, 0.065 * (5 - step) / 4, nx, ny, 0.065 * (4 - step) / 4 + 0.004)
            x, y = nx, ny
        end
    end
    return path
end

local function makeCircle(): Path
    local path = Path.new()
    local k = 0.5523
    path:moveTo(Vector.xy(1, 0))
    path:cubicTo(Vector.xy(1, k), Vector.xy(k, 1), Vector.xy(0, 1))
    path:cubicTo(Vector.xy(-k, 1), Vector.xy(-1, k), Vector.xy(-1, 0))
    path:cubicTo(Vector.xy(-1, -k), Vector.xy(-k, -1), Vector.xy(0, -1))
    path:cubicTo(Vector.xy(k, -1), Vector.xy(1, -k), Vector.xy(1, 0))
    path:close()
    return path
end

local function makeSlash(): Path
    local path = Path.new()
    path:moveTo(Vector.xy(-2.1, 0.35))
    path:quadTo(Vector.xy(0, -0.75), Vector.xy(2.1, 0.1))
    path:quadTo(Vector.xy(0, -0.32), Vector.xy(-2.1, 0.35))
    path:close()
    return path
end

local function makeFlare(): Path
    local path = Path.new()
    for i = 0, 3 do
        local a = math.pi * 0.5 * i
        blade(path, 0, 0, 0.16, math.cos(a) * (if i % 2 == 0 then 2.3 else 1.5), math.sin(a) * (if i % 2 == 0 then 2.3 else 1.5), 0.004)
    end
    return path
end

local function makeShards(): Path
    local path = Path.new()
    for i = 0, 8 do
        local a = math.pi * 2 * i / 9 + math.random() * 0.4
        local r = 0.95 + math.random() * 0.4
        local c, s = math.cos(a), math.sin(a)
        blade(path, c * r, s * r, 0.11, c * (r + 0.5), s * (r + 0.5), 0.005)
    end
    return path
end

local function makeSparkle(): Path
    local path = Path.new()
    path:moveTo(Vector.xy(0, -1))
    path:cubicTo(Vector.xy(0.083, -0.458), Vector.xy(0.458, -0.083), Vector.xy(1, 0))
    path:cubicTo(Vector.xy(0.458, 0.083), Vector.xy(0.083, 0.458), Vector.xy(0, 1))
    path:cubicTo(Vector.xy(-0.083, 0.458), Vector.xy(-0.458, 0.083), Vector.xy(-1, 0))
    path:cubicTo(Vector.xy(-0.458, -0.083), Vector.xy(-0.083, -0.458), Vector.xy(0, -1))
    path:close()
    return path
end

local function makeCross(): Path
    local path = Path.new()
    blade(path, -1.05, -0.95, 0.06, 1.05, 0.95, 0.17)
    blade(path, 1.05, -0.95, 0.06, -1.05, 0.95, 0.17)
    return path
end

-- Katakana as tapered brush strokes in a 100-unit box: x0 y0 w0 x1 y1 w1.
-- Drawn here because the bundled fonts have no Japanese glyphs.
local DAKUTEN = { { 74, 2, 5, 84, 20, 3.5 }, { 90, -5, 5, 100, 13, 3.5 } }
local KANA: { [string]: { { number } } } = {
    to = { { 34, 4, 9, 34, 97, 7 }, { 36, 38, 7, 76, 60, 9 } },
    n = { { 10, 18, 5, 36, 36, 9 }, { 12, 92, 10, 58, 74, 8 }, { 56, 76, 8, 94, 24, 3 } },
    ha = { { 36, 28, 8, 4, 88, 3 }, { 58, 26, 5, 94, 86, 10 } },
    ka = { { 8, 32, 7, 82, 32, 7 }, { 78, 27, 7, 70, 86, 8 }, { 73, 88, 7, 52, 80, 3 }, { 42, 5, 7, 36, 50, 8 }, { 37, 48, 8, 6, 95, 3 } },
    ko = { { 12, 22, 7, 82, 22, 7 }, { 78, 18, 7, 78, 90, 7 }, { 8, 84, 7, 84, 84, 7 } },
    su = { { 14, 18, 7, 80, 18, 7 }, { 78, 15, 8, 46, 62, 7 }, { 48, 58, 7, 6, 94, 3 }, { 50, 56, 6, 92, 92, 9 } },
    mi = { { 20, 10, 5, 78, 24, 9 }, { 24, 42, 5, 72, 54, 9 }, { 12, 74, 5, 86, 94, 9 } },
    tsu = { { 16, 48, 5, 26, 68, 7 }, { 42, 44, 5, 51, 63, 7 }, { 84, 44, 7, 44, 96, 3 } },
    bang = { { 44, -2, 11, 30, 64, 5 }, { 25, 84, 8, 23, 95, 8 } },
}

-- Each entry is a glyph name; a trailing "*" adds the voiced mark.
local SHOUTS: { [string]: { string } } = {
    gogogo = { 'ko*', 'ko*', 'ko*' },
    dodon = { 'to*', 'to*', 'n', 'bang' },
    miss = { 'mi', 'su' },
}

local function makeShout(glyphs: { string }): Path
    local path = Path.new()
    local advance = 92
    local x = -advance * #glyphs / 2
    for i, name in glyphs do
        local voiced = string.sub(name, -1) == '*'
        local base = if voiced then string.sub(name, 1, -2) else name
        local y = -50 + (i % 2) * 9
        for _, s in KANA[base] do
            blade(path, x + s[1], y + s[2], s[3], x + s[4], y + s[5], s[6])
        end
        if voiced then
            for _, s in DAKUTEN do
                blade(path, x + s[1], y + s[2], s[3], x + s[4], y + s[5], s[6])
            end
        end
        x += advance
    end
    return path
end

function M.new(): Fx
    local self: Fx = {
        bursts = {},
        sparks = {},
        shouts = {},
        strikes = 0,
        shake = 0,
        shakeTime = 0,
        flash = 0,
        flashColor = palette.white,
        sinceFlash = 9,
        lines = 0,
        linesClock = 0,
        linesPath = Path.new(),
        sparkPaths = {},
        fill = Paint.with({ style = 'fill', color = palette.white }),
        stroke = Paint.with({ style = 'stroke', color = palette.white, join = 'miter' }),
        glow = Paint.with({ style = 'fill', color = palette.white, blendMode = 'additive', feather = 0.9 }),
        stars = {},
        bolts = {},
        circle = makeCircle(),
        slash = makeSlash(),
        flare = makeFlare(),
        shards = makeShards(),
        cross = makeCross(),
        sparkle = makeSparkle(),
        beam = Path.new(),
        beamGlow = Paint.with({ style = 'fill', color = palette.white, blendMode = 'additive', feather = 8 }),
        cheers = {},
        confetti = {},
        paper = Path.new(),
        words = {},
        calm = false,
    }
    for i = 1, 7 do
        table.insert(self.stars, makeStar(9 + i % 4))
    end
    for _ = 1, 3 do
        table.insert(self.bolts, makeBolts())
    end
    for _ = 1, WHITE_HUE do
        table.insert(self.sparkPaths, Path.new())
    end
    for name, glyphs in SHOUTS do
        self.words[name] = makeShout(glyphs)
    end
    return self
end

local PAPER = { palette.CHEER, 1, 4 }

local function addSparks(self: Fx, x: number, y: number, unit: number, hue: number, count: number, speed: number)
    for _ = 1, count do
        if #self.sparks >= MAX_SPARKS then
            return
        end
        -- Mostly upward: the key is a surface the hit bounces off.
        local a = -math.pi / 2 + (math.random() - 0.5) * 3.9
        local v = unit * speed * (3 + math.random() * 8)
        table.insert(self.sparks, {
            x = x,
            y = y,
            vx = math.cos(a) * v,
            vy = math.sin(a) * v,
            age = 0,
            life = 0.22 + math.random() * 0.34,
            width = unit * (0.018 + math.random() * 0.03),
            hue = if math.random() < 0.35 then WHITE_HUE else hue,
        })
    end
end

local function addBurst(self: Fx, x: number, y: number, size: number, hue: number, style: number, miss: boolean)
    if #self.bursts >= MAX_BURSTS then
        table.remove(self.bursts, 1)
    end
    table.insert(self.bursts, {
        x = x,
        y = y,
        size = size,
        age = 0,
        life = 0.36,
        angle = math.random() * math.pi * 2,
        hue = hue,
        star = math.random(1, #self.stars),
        style = style,
        miss = miss,
    })
end

function M.shout(self: Fx, name: string, x: number, y: number, size: number, color: Color, life: number)
    -- One word owns the screen: a new one sends the others into their collapse.
    for _, old in self.shouts do
        old.age = math.max(old.age, old.life * 0.85)
    end
    table.insert(self.shouts, {
        path = self.words[name],
        half = #SHOUTS[name] * 46 + 40,
        x = x,
        y = y,
        size = size,
        age = 0,
        life = life,
        angle = (math.random() - 0.5) * 0.35 - 0.08,
        color = color,
    })
end

function M.flashScreen(self: Fx, color: Color, strength: number)
    if self.calm or self.sinceFlash < FLASH_GAP then
        return
    end
    self.sinceFlash = 0
    self.flash = strength
    self.flashColor = color
end

-- One correct keystroke. `heat` runs 0..1 with the combo.
function M.hit(self: Fx, x: number, y: number, unit: number, hue: number, heat: number)
    self.strikes += 1
    addBurst(self, x, y, unit * (0.42 + heat * 0.12), hue, 2, false)
    self.shake = math.max(self.shake, 0.15)
end

-- The beam lands on a letter.
function M.impact(self: Fx, x: number, y: number, unit: number, hue: number, heat: number)
    addBurst(self, x, y, unit * (0.55 + heat * 0.2), hue, self.strikes % 4 + 1, false)
    addSparks(self, x, y, unit, hue, 10 + math.floor(heat * 10), 1.1 + heat * 0.3)
    self.shake = math.max(self.shake, 0.38 + heat * 0.35)
end

-- A ray from a key to the letter it breaks. `age` runs through flight and fade.
function M.drawBeam(
    self: Fx, renderer: Renderer,
    x0: number, y0: number, x1: number, y1: number,
    age: number, width: number, color: Color
)
    local head = math.min(1, age / M.BEAM_FLIGHT)
    local out = math.clamp((age - M.BEAM_FLIGHT) / M.BEAM_FADE, 0, 1)
    -- The foot lets go of the key once the tip has landed.
    local tail = out * out * 0.85
    local ax, ay = x0 + (x1 - x0) * tail, y0 + (y1 - y0) * tail
    local bx, by = x0 + (x1 - x0) * head, y0 + (y1 - y0) * head
    local w = width * (1 - out)
    local function ray(foot: number, tip: number, paint: Paint)
        self.beam:reset()
        blade(self.beam, ax, ay, foot * w, bx, by, tip * w)
        renderer:drawPath(self.beam, paint)
    end
    self.beamGlow.color = fade(color, 0.85 * (1 - out))
    self.beamGlow.feather = math.max(1, width * 1.6)
    ray(1.3, 2.2, self.beamGlow)
    self.fill.color = color
    ray(0.4, 1.0, self.fill)
    self.fill.color = palette.white
    ray(0.16, 0.55, self.fill)
end

function M.miss(self: Fx, x: number, y: number, unit: number)
    addBurst(self, x, y, unit * 1.0, 1, 0, true)
    M.shout(self, 'miss', x, y - unit * 1.1, unit * 0.85, palette.miss, 0.5)
    self.shake = math.max(self.shake, 0.75)
end

-- The word came down. `x`, `y` is its middle and `size` its height on screen.
function M.finish(self: Fx, x: number, y: number, size: number, heat: number)
    table.insert(self.cheers, { x = x, y = y, size = size * (1.25 + heat * 0.35), age = 0 })
    addSparks(self, x, y, size * 0.5, palette.CHEER, 30, 1.6)
    self.shake = 1
    self.lines = 1
    M.flashScreen(self, palette.white, 0.28)
end

-- A milestone: paper shot up from both sides, behind the 3D so the next word
-- stays readable.
function M.celebrate(self: Fx, width: number, height: number, power: number)
    local unit = math.min(width, height * 1.3) / 22
    for i = 1, if self.calm then 16 else math.floor(90 * power) do
        local side = if i % 2 == 0 then 1 else -1
        local lift = height * (1.1 + math.random() * 1.1)
        table.insert(self.confetti, {
            x = width / 2 + side * width * (0.36 + math.random() * 0.14),
            y = height * 0.62,
            vx = -side * width * (math.random() * 0.75 - 0.08),
            vy = -lift,
            angle = math.random() * 6,
            spin = (math.random() - 0.5) * 16,
            size = unit * (0.16 + math.random() * 0.2),
            age = -math.random() * 0.12,
            life = 1.1 + math.random() * 0.7,
            hue = if math.random() < 0.5 then palette.CHEER else PAPER[math.random(2, #PAPER)],
        })
    end
    self.shake = 1
    self.lines = 1
end

-- Draws one of everything, so the renderer builds what the effects need while
-- the game loads and not on the first hit. Cover it with something opaque.
function M.drawWarmUp(renderer: Renderer, width: number, height: number)
    local fx = M.new()
    local x, y, unit = width / 2, height / 2, width * 0.05
    M.hit(fx, x, y, unit, 1, 1)
    M.impact(fx, x, y, unit, 3, 1)
    M.miss(fx, x, y, unit)
    M.finish(fx, x, y, unit * 3, 1)
    M.celebrate(fx, width, height, 0.2)
    for _, name in { 'gogogo', 'dodon' } do
        M.shout(fx, name, x, y, unit, palette.hits[palette.CHEER], 0.8)
    end
    M.advance(fx, 0.03, 0.5)
    M.drawLines(fx, renderer, width, height, 1)
    M.drawBehind(fx, renderer)
    M.drawBeam(fx, renderer, x, height, x, y, M.BEAM_FLIGHT, unit * 0.25, palette.hits[1])
    M.draw(fx, renderer, width)
end

function M.advance(self: Fx, seconds: number, steadyLines: number)
    for i = #self.bursts, 1, -1 do
        local burst = self.bursts[i]
        burst.age += seconds
        if burst.age >= burst.life then
            table.remove(self.bursts, i)
        end
    end
    for i = #self.cheers, 1, -1 do
        local cheer = self.cheers[i]
        cheer.age += seconds
        if cheer.age >= CHEER_LIFE then
            table.remove(self.cheers, i)
        end
    end
    for i = #self.shouts, 1, -1 do
        local shout = self.shouts[i]
        shout.age += seconds
        if shout.age >= shout.life then
            table.remove(self.shouts, i)
        end
    end
    local air = math.exp(-seconds * 1.6)
    for i = #self.confetti, 1, -1 do
        local paper = self.confetti[i]
        paper.age += seconds
        if paper.age >= paper.life then
            self.confetti[i] = self.confetti[#self.confetti]
            self.confetti[#self.confetti] = nil
        elseif paper.age > 0 then
            paper.vx *= air
            paper.vy = paper.vy * air + paper.size * 130 * seconds
            paper.x += paper.vx * seconds
            paper.y += paper.vy * seconds
            paper.angle += paper.spin * seconds
        end
    end
    local drag = math.exp(-seconds * 4.5)
    for i = #self.sparks, 1, -1 do
        local spark = self.sparks[i]
        spark.age += seconds
        if spark.age >= spark.life then
            self.sparks[i] = self.sparks[#self.sparks]
            self.sparks[#self.sparks] = nil
        else
            spark.vx *= drag
            spark.vy = spark.vy * drag + 900 * seconds
            spark.x += spark.vx * seconds
            spark.y += spark.vy * seconds
        end
    end
    self.shakeTime += seconds
    self.shake *= math.exp(-seconds * 11)
    self.flash *= math.exp(-seconds * 16)
    self.sinceFlash += seconds
    self.lines = math.max(steadyLines, self.lines * math.exp(-seconds * 4))
    self.linesClock += seconds
end

function M.shakeOffset(self: Fx, unit: number): (number, number, number)
    if self.calm then
        return 0, 0, 0
    end
    local amount = self.shake * self.shake
    local t = self.shakeTime
    return math.sin(t * 97) * amount * unit * 0.2,
        math.cos(t * 83) * amount * unit * 0.2,
        math.sin(t * 61) * amount * 0.014
end

-- Focus lines closing in on the action. Redrawn twelve times a second, like
-- animation shot on twos, so they flicker instead of sliding.
function M.drawLines(self: Fx, renderer: Renderer, width: number, height: number, hue: number)
    if self.lines < 0.03 then
        return
    end
    if self.linesClock > 1 / 12 then
        self.linesClock = 0
        self.linesPath:reset()
        local reach = math.sqrt(width * width + height * height) * 0.55
        for i = 0, 63 do
            if math.random() < 0.72 then
                local a = math.pi * 2 * (i + math.random()) / 64
                local c, s = math.cos(a), math.sin(a)
                local inner = 0.5 + math.random() * 0.35
                -- Elliptical hole, so the lines frame any screen shape.
                blade(
                    self.linesPath,
                    c * width * 0.62 * inner, s * height * 0.62 * inner, 0.3,
                    c * reach * 1.2, s * reach * 1.2, reach * (0.006 + math.random() * 0.016)
                )
            end
        end
    end
    renderer:save()
    renderer:transform(Mat2D.withTranslation(width / 2, height / 2))
    self.fill.color = fade(Color.lerp(palette.hits[hue], palette.white, 0.55), self.lines * 0.5)
    renderer:drawPath(self.linesPath, self.fill)
    renderer:restore()
end

local function stamp(renderer: Renderer, path: Path, paint: Paint, angle: number, sx: number, sy: number)
    renderer:save()
    renderer:transform(Mat2D.withRotation(angle) * Mat2D.withScale(sx, sy))
    renderer:drawPath(path, paint)
    renderer:restore()
end

local function drawBurst(self: Fx, renderer: Renderer, burst: Burst)
    local t = burst.age / burst.life
    local pop = 1 - (1 - math.min(1, burst.age / 0.08)) ^ 3
    local left = 1 - t
    local color = if burst.miss then palette.miss else palette.hits[burst.hue]
    local size = burst.size

    renderer:save()
    renderer:transform(Mat2D.withTranslation(burst.x, burst.y))

    self.glow.color = fade(color, left * left * 0.6)
    stamp(renderer, self.circle, self.glow, 0, size * 1.7, size * 1.3)

    -- Shock ring, flattened to lie on the keyboard.
    local ring = size * (0.5 + 1.9 * (1 - left ^ 3))
    self.stroke.color = fade(color, left)
    self.stroke.thickness = 0.16 * left
    stamp(renderer, self.circle, self.stroke, 0, ring, ring * 0.62)

    if burst.miss then
        self.stroke.color = palette.ink
        self.stroke.thickness = 0.2
        local s = size * (0.35 + 0.45 * pop) * math.min(1, left * 2.5)
        stamp(renderer, self.cross, self.stroke, 0, s, s)
        self.fill.color = color
        stamp(renderer, self.cross, self.fill, 0, s, s)
        renderer:restore()
        return
    end

    -- The star swaps shape every other frame and shrinks away, never fades.
    local frame = math.floor(burst.age * 30)
    local star = self.stars[(burst.star + frame) % #self.stars + 1]
    local angle = burst.angle + frame * 0.5
    local s = size * (0.45 + 0.75 * pop) * math.sqrt(left)
    self.fill.color = palette.ink
    stamp(renderer, star, self.fill, angle, s * 1.14, s * 1.14)
    self.fill.color = color
    stamp(renderer, star, self.fill, angle, s, s)
    self.fill.color = palette.white
    local core = s * 0.72 * math.max(0, 1 - t * 1.5)
    stamp(renderer, star, self.fill, angle, core, core)

    if burst.style == 1 then
        local sweep = size * (0.7 + 0.9 * pop)
        local thin = size * 1.3 * left * left
        local tilt = burst.angle % 1.2 - 0.9
        self.fill.color = color
        stamp(renderer, self.slash, self.fill, tilt, sweep, thin * 1.5)
        self.fill.color = palette.white
        stamp(renderer, self.slash, self.fill, tilt, sweep * 0.94, thin * 0.8)
    elseif burst.style == 2 then
        self.fill.color = palette.white
        stamp(renderer, self.flare, self.fill, burst.angle % 0.5 - 0.25, size * (0.6 + 0.6 * pop), size * 1.2 * left)
    elseif burst.style == 3 then
        local bolt = self.bolts[frame % #self.bolts + 1]
        self.fill.color = if frame % 2 == 0 then palette.white else color
        stamp(renderer, bolt, self.fill, burst.angle, size * (0.8 + 0.5 * pop), size * (0.8 + 0.5 * pop) * math.sqrt(left))
    else
        local out = size * (0.6 + 1.1 * (1 - left ^ 2))
        self.fill.color = fade(palette.white, left * 1.6)
        stamp(renderer, self.shards, self.fill, burst.angle, out, out)
    end
    renderer:restore()
end

local function drawSparks(self: Fx, renderer: Renderer)
    for _, path in self.sparkPaths do
        path:reset()
    end
    for _, spark in self.sparks do
        local left = 1 - spark.age / spark.life
        blade(
            self.sparkPaths[spark.hue],
            spark.x - spark.vx * 0.035 * left, spark.y - spark.vy * 0.035 * left, 0.05,
            spark.x, spark.y, spark.width * left + 0.2
        )
    end
    for hue, path in self.sparkPaths do
        if #path > 0 then
            self.fill.color = if hue == WHITE_HUE then palette.white else palette.hits[hue]
            renderer:drawPath(path, self.fill)
        end
    end
end

local function drawShout(self: Fx, renderer: Renderer, shout: Shout, width: number)
    local t = shout.age / shout.life
    local pop = math.min(1, shout.age / 0.07)
    -- Slams in oversized, overshoots, then holds until it collapses.
    local scale = shout.size / 100 * (1.9 - 0.9 * pop + 0.12 * t)
    local closing = math.clamp((1 - t) * 6, 0, 1)
    local half = shout.half * scale
    local x = math.clamp(shout.x, math.min(half, width / 2), math.max(width - half, width / 2))
    renderer:save()
    renderer:transform(
        Mat2D.withTranslation(x, shout.y - t * shout.size * 0.25)
            * Mat2D.withRotation(shout.angle)
            * Mat2D.values(1, 0, -0.22, 1, 0, 0)
            * Mat2D.withScale(scale, scale * closing)
    )
    self.stroke.color = palette.ink
    self.stroke.thickness = 22
    renderer:drawPath(shout.path, self.stroke)
    self.stroke.color = palette.white
    self.stroke.thickness = 9
    renderer:drawPath(shout.path, self.stroke)
    self.fill.color = shout.color
    renderer:drawPath(shout.path, self.fill)
    renderer:restore()
end

-- Drawn before the 3D view, so it never covers the word.
function M.drawBehind(self: Fx, renderer: Renderer)
    for _, hue in if #self.confetti > 0 then PAPER else {} do
        self.paper:reset()
        for _, paper in self.confetti do
            if paper.hue == hue and paper.age > 0 then
                local s = paper.size * math.min(1, (paper.life - paper.age) * 4)
                local ax, ay = math.cos(paper.angle) * s, math.sin(paper.angle) * s
                -- The short side turns edge-on as it tumbles.
                local flip = math.cos(paper.angle * 1.7) * 0.6
                local bx, by = -ay * flip, ax * flip
                self.paper:moveTo(Vector.xy(paper.x + ax + bx, paper.y + ay + by))
                self.paper:lineTo(Vector.xy(paper.x - ax + bx, paper.y - ay + by))
                self.paper:lineTo(Vector.xy(paper.x - ax - bx, paper.y - ay - by))
                self.paper:lineTo(Vector.xy(paper.x + ax - bx, paper.y + ay - by))
                self.paper:close()
            end
        end
        self.fill.color = palette.hits[hue]
        renderer:drawPath(self.paper, self.fill)
    end
    for _, cheer in self.cheers do
        local t = cheer.age / CHEER_LIFE
        local left = 1 - t
        local pop = 1 - (1 - math.min(1, cheer.age / 0.12)) ^ 3
        renderer:save()
        renderer:transform(Mat2D.withTranslation(cheer.x, cheer.y))
        self.glow.color = fade(palette.hits[palette.CHEER], left * 0.35)
        stamp(renderer, self.circle, self.glow, 0, cheer.size * 1.6, cheer.size * 1.2)
        local ring = cheer.size * (0.4 + 1.8 * (1 - left ^ 3))
        self.stroke.color = fade(palette.hits[palette.CHEER], left)
        self.stroke.thickness = 0.07 * left
        stamp(renderer, self.circle, self.stroke, 0, ring * 1.3, ring * 0.8)
        local s = cheer.size * pop * math.min(1, left * 2)
        self.fill.color = palette.hits[palette.CHEER]
        stamp(renderer, self.sparkle, self.fill, t * 0.25, s * 1.25, s)
        renderer:restore()
    end
end

function M.draw(self: Fx, renderer: Renderer, width: number)
    for _, burst in self.bursts do
        drawBurst(self, renderer, burst)
    end
    drawSparks(self, renderer)
    for _, shout in self.shouts do
        drawShout(self, renderer, shout, width)
    end
end

function M.flashOpacity(self: Fx): number
    return if self.flash > 0.01 then self.flash else 0
end

function M.fade(color: Color, opacity: number): Color
    return fade(color, opacity)
end

return M
