-- The stage: wires keys to rules, effects and the 3D keyboard, and publishes
-- everything the HUD in scene.rml shows through the view model.
local Game = require('game')
local History = require('history')
local commas = History.commas
local Keyboard = require('keyboard')
local Letters = require('letters')
local Fx = require('fx')
local Sound = require('sound')
local palette = require('palette')

-- Points kept clear under the keyboard for the key hints.
local FOOTER = 38
local TITLE = 'hotkey'
-- Frames spent drawing every effect behind the backdrop as the game opens.
local WARM_FRAMES = 12
-- The longest step the picture takes, so a stall delays an effect, never eats it.
local MAX_STEP = 0.05
-- How long a milestone is announced.
local REWARD_LIFE = 1.7
-- The splash: a dark room, the title typed into it a key at a time, the lights.
-- Seconds to the first key, between keys, and from the last one to the lights.
local SPLASH_OPENING = { first = 0.45, step = 0.15, lights = 0.3 }
-- Coming back from a round it is the same show, at twice the pace.
local SPLASH_AGAIN = { first = 0.2, step = 0.08, lights = 0.24 }
local SPLASH_HUD = 0.5

-- A ray on its way from a key to a letter. The letter breaks when it lands.
type Beam = {
    key: Keyboard.Key,
    -- Letter of the standing word to break; 0 aims at the middle of the word.
    index: number,
    hue: number,
    heat: number,
    -- The streak when the key was hit: it sets the pitch on landing.
    combo: number,
    age: number,
    -- Where it landed, in world space. Nil while in flight.
    mark: Vector?,
    -- Set on a word's last beam: bring the word down and stand this one up.
    follow: string?,
    -- Set when that word also finished a milestone: what to announce.
    reward: Reward?,
    -- Stands a letter of the splash up instead of breaking one.
    raise: boolean?,
}

-- A milestone's moment in the HUD, in place of the progress and the next word.
type Reward = { title: string, line: string, complete: boolean }

type Stage = {
    beams: { Beam },
    -- Words finished by the rules but still standing until their beam lands.
    waiting: number,
    game: Game.Game,
    keyboard: Keyboard.Keyboard,
    fx: Fx.Fx,
    sound: Sound.Sound,
    texts: { [string]: Property<string> },
    numbers: { [string]: Property<number> },
    context: Context?,
    size: Vector,
    hue: number,
    freeze: number,
    warm: number,
    comboPunch: number,
    reward: Reward?,
    rewardAge: number,
    -- Behind the title: 0 none, 1 statistics, 2 the pack's words.
    page: number,
    restored: boolean,
    -- Seconds into the splash, and its keys pressed so far. Nil once it is over.
    splash: { age: number, typed: number, again: boolean }?,
    -- The room's darkness over the keyboard and letters, and the HUD's fade in.
    dark: number,
    hud: number,
    -- Somebody outside is keeping the save.
    kept: boolean,
    -- The progress bar as drawn, easing toward where it should be.
    goal: number,
    taps: { [number]: Keyboard.Key },
    backdrop: Paint,
    full: Path,
    dots: Path,
    dotPaint: Paint,
    darkPaint: Paint,
    flashPaint: Paint,
}

local TEXTS = {
    'score', 'combo', 'wpm', 'accuracy', 'time', 'typed', 'current', 'rest', 'next',
    'goalTitle', 'goalCount', 'rewardTitle', 'rewardLine', 'againLine',
    'packTitle', 'packAbout', 'rank', 'resultScore', 'resultWpm', 'resultAccuracy', 'resultCombo', 'bestLine', 'calmLabel', 'soundLabel',
    'save', 'quitLabel', 'saveHint', 'slipLine', 'statRounds', 'statTyped', 'statTime', 'statWpm', 'statStreak',
    'boardLines', 'hardLines', 'hardKeys', 'wordsCount', 'wordsClean', 'wordsMissed', 'wordsTodo',
}
local NUMBERS = {
    'titleAlpha', 'hintAlpha', 'playAlpha', 'overAlpha', 'timeLeft', 'comboPunch',
    'pagesAlpha', 'statsAlpha', 'wordsAlpha', 'goal', 'goalAlpha', 'rewardAlpha', 'queueAlpha', 'rewardSize', 'nextSize', 'heroSize', 'statSize', 'labelSize', 'bodySize',
}

local function setText(self: Stage, name: string, value: string)
    local property = self.texts[name]
    if property and property.value ~= value then
        property.value = value
    end
end

local function setNumber(self: Stage, name: string, value: number)
    local property = self.numbers[name]
    if property and property.value ~= value then
        property.value = value
    end
end

local function heat(self: Stage): number
    return math.min(1, self.game.combo / 50)
end

-- Type scales with the window: stats, labels, body, the next word.
local function typeSizes(w: number, h: number): (number, number, number, number)
    local short = math.min(w, h * 1.3)
    return math.clamp(short * 0.034, 17, 34),
        math.clamp(short * 0.014, 10, 14),
        math.clamp(short * 0.022, 13, 22),
        math.clamp(short * 0.036, 16, 36)
end

local function publish(self: Stage)
    local g = self.game
    local w, h = self.size.x, self.size.y
    local word = g.queue[1] or ''

    -- The word itself is 3D; typed, current and rest are for hosts and tests.
    setText(self, 'score', commas(g.score))
    setText(self, 'combo', if g.combo >= 10 then `{commas(g.combo)} ×{Game.multiplier(g.combo)}` else tostring(g.combo))
    setText(self, 'wpm', tostring(Game.wpm(g)))
    setText(self, 'accuracy', `{Game.accuracy(g)}%`)
    setText(self, 'time', tostring(math.ceil(g.timeLeft)))
    setText(self, 'typed', string.upper(string.sub(word, 1, g.pos - 1)))
    setText(self, 'current', string.upper(string.sub(word, g.pos, g.pos)))
    setText(self, 'rest', string.upper(string.sub(word, g.pos + 1)))
    setText(self, 'next', string.upper(g.queue[2] or ''))
    local pack = Game.packOf(g)
    local stage, at = Game.stageOf(g)
    local again = 'Press SPACE to go again'
    local about = pack.about
    if stage and at then
        local total, left = #stage.items, #at.left
        setText(self, 'goalTitle', stage.title)
        setText(self, 'goalCount', `{total - left}/{total}`)
        if at.stage > 1 or left < total then
            local stages = pack.stages :: { any }
            about = `Milestone {at.stage} of {#stages}  ·  {stage.title}  ·  {total - left}/{total}`
        elseif at.completed then
            about = `Completed  ·  {#(pack.stages :: { any })} milestones`
        end
        if g.completed then
            again = 'Press SPACE to play it again'
        elseif left < total then
            again = `{left} more to clear {stage.title}  ·  Press SPACE`
        else
            again = `Next up: {stage.title}  ·  Press SPACE`
        end
    end
    setText(self, 'againLine', again)
    setText(self, 'packTitle', `‹   {pack.title}   ›`)
    setText(self, 'packAbout', about)
    setText(self, 'calmLabel', if self.fx.calm then 'TAB  full impact' else 'TAB  calm mode')
    setText(self, 'soundLabel', if self.sound.muted then '0  sound on' else '0  sound off')
    setText(self, 'quitLabel', if g.phase == 'title' then '↓  statistics' else 'ESC  title screen')
    setText(self, 'saveHint', if self.kept or g.phase == 'play' then '' else 'Not saved: start with ./play')
    if g.phase == 'over' then
        local slips = g.slips
        setText(self, 'slipLine', if #slips == 0 then 'Not one miss' else `To practise:  {table.concat(slips, '  ·  ', 1, math.min(3, #slips))}`)
        setText(self, 'rank', Game.rank(g))
        setText(self, 'resultScore', commas(g.score))
        setText(self, 'resultWpm', tostring(Game.wpm(g)))
        setText(self, 'resultAccuracy', `{Game.accuracy(g)}%`)
        setText(self, 'resultCombo', commas(g.maxCombo))
        setText(self, 'bestLine', if g.completed then `{pack.title} complete!` elseif g.place == 1 then `New best in {pack.title}` elseif g.place then `Number {g.place} of your best in {pack.title}` else `Best in {pack.title}: {commas(g.best)}`)
    end

    setNumber(self, 'pagesAlpha', if self.page > 0 then 1 else 0)
    setNumber(self, 'statsAlpha', if self.page == 1 then 1 else 0)
    setNumber(self, 'wordsAlpha', if self.page == 2 then 1 else 0)
    setNumber(self, 'titleAlpha', if g.phase == 'title' then self.hud else 0)
    setNumber(self, 'hintAlpha', self.hud)
    setNumber(self, 'playAlpha', if g.phase == 'play' then 1 else 0)
    setNumber(self, 'overAlpha', if g.phase == 'over' then 1 else 0)
    setNumber(self, 'timeLeft', if g.phase == 'play' then math.min(1, g.timeLeft / Game.ROUND_SECONDS) else 0)
    setNumber(self, 'comboPunch', 1 + self.comboPunch)

    -- Type scales with the window; layout does the placing.
    local stat, label, body, nextSize = typeSizes(w, h)
    setNumber(self, 'nextSize', nextSize)
    local reward = self.reward
    local shown = 0
    if reward then
        -- Slams in oversized, holds, fades.
        local slam = math.exp(-self.rewardAge * 16)
        shown = math.min(1, self.rewardAge * 14, (REWARD_LIFE - self.rewardAge) * 5)
        setText(self, 'rewardTitle', reward.title)
        setText(self, 'rewardLine', reward.line)
        setNumber(self, 'rewardSize', math.min(nextSize * 1.7, w * 1.6 / #reward.title) * (1 + slam * 0.7))
    end
    setNumber(self, 'rewardAlpha', shown)
    setNumber(self, 'queueAlpha', 1 - shown)
    setNumber(self, 'goal', self.goal)
    setNumber(self, 'goalAlpha', if stage then 1 else 0)
    setNumber(self, 'heroSize', math.clamp(math.min(h * 0.145, w * 0.17), 34, 150))
    setNumber(self, 'statSize', stat)
    setNumber(self, 'labelSize', label)
    setNumber(self, 'bodySize', body)
end

-- The two pages behind the title: how it has gone, and the words of the pack.
local function publishPages(self: Stage)
    local h = self.game.history
    local pack = Game.packOf(self.game)
    local items = Game.itemsOf(self.game)
    local minutes = math.floor(h.seconds / 60)
    setText(self, 'statRounds', commas(h.rounds))
    setText(self, 'statTyped', commas(h.typed))
    setText(self, 'statTime', if minutes < 60 then `{minutes} min` else `{commas(minutes // 60)} h {minutes % 60} min`)
    setText(self, 'statWpm', tostring(h.bestWpm))
    setText(self, 'statStreak', commas(History.streak(h, History.today())))

    local lines: { string } = {}
    for i, round in h.boards[pack.id] or {} do
        table.insert(lines, `{i}.  {commas(round.score)}  ·  {round.wpm} WPM  ·  {round.accuracy}%  ·  {History.when(round.at)}`)
    end
    setText(self, 'boardLines', if #lines > 0 then table.concat(lines, '\n') else 'No finished rounds yet')
    lines = {}
    for _, text in History.hardest(h, items, 5) do
        local item = h.items[text]
        table.insert(lines, `{text}  ·  {commas(item.misses)} {if item.misses == 1 then 'miss' else 'misses'}`)
    end
    setText(self, 'hardLines', if #lines > 0 then table.concat(lines, '\n') else 'Nothing missed so far')
    local keys = History.hardestKeys(h, 5)
    setText(self, 'hardKeys', if #keys > 0 then `Keys you miss most:  {string.upper(table.concat(keys, '  '))}` else '')

    local clean: { string }, missed: { string }, todo: { string } = {}, {}, {}
    for _, text in items do
        local item = h.items[text]
        -- No-break spaces, so a line never ends inside a phrase.
        local whole = string.gsub(text, ' ', '\u{A0}')
        table.insert(if item == nil then todo elseif item.misses == 0 then clean else missed, whole)
    end
    local gap = '\u{A0}\u{A0}·   '
    setText(self, 'wordsCount', `{#items - #todo} of {#items} played`)
    setText(self, 'wordsClean', if #clean > 0 then table.concat(clean, gap) else '–')
    setText(self, 'wordsMissed', if #missed > 0 then table.concat(missed, gap) else '–')
    setText(self, 'wordsTodo', if #todo > 0 then table.concat(todo, gap) else '–')
end

-- Hands what is remembered to whoever keeps it. `play` reads the printed line;
-- an app would watch the `save` property instead.
local function persist(self: Stage)
    local text = History.encode(self.game.history)
    setText(self, 'save', text)
    if self.kept then
        print('HOTKEY_SAVE ' .. text)
    end
end

-- Whoever starts the game sets `save` before the first frame: to the last save,
-- or to "new". Left empty, nobody is keeping it.
local function restore(self: Stage)
    local text = self.texts.save.value
    self.kept = text ~= ''
    local history = History.decode(text)
    if history then
        self.game = Game.new(history)
        self.sound.muted = history.muted
        self.fx.calm = history.calm
        self.keyboard.letters.calm = history.calm
    end
end

local function turnPage(self: Stage, page: number)
    self.page = page % 3
    if self.page > 0 then
        publishPages(self)
    end
end

-- Blows up the standing word, with the cheer centred on it.
local function bringDown(self: Stage)
    local letters = self.keyboard.letters
    local middle = Letters.FLOOR + letters.height * 0.5
    local x, y = Keyboard.toStage(self.keyboard, 0, middle, Letters.Z)
    local _, high = Keyboard.toStage(self.keyboard, 0, middle + letters.height, Letters.Z)
    Letters.shatter(letters, palette.hits[palette.CHEER])
    Keyboard.flare(self.keyboard, 0, palette.hits[palette.CHEER], 2)
    self.hue = palette.CHEER
    Fx.finish(self.fx, x, y, y - high, heat(self))
end

local function fire(self: Stage, key: Keyboard.Key, index: number, hue: number, hot: number, follow: string?, reward: Reward?)
    if follow then
        self.waiting += 1
    end
    table.insert(self.beams, {
        key = key, index = index, hue = hue, heat = hot, combo = self.game.combo, age = 0, mark = nil, follow = follow, reward = reward,
    })
end

local function aim(self: Stage, beam: Beam): (number, number)
    local mark = beam.mark or Vector.xyz(Letters.center(self.keyboard.letters, beam.index))
    return Keyboard.toStage(self.keyboard, mark.x, mark.y, mark.z)
end

local function celebrate(self: Stage, reward: Reward)
    local w, h = self.size.x, self.size.y
    self.freeze = if self.fx.calm then 0 else 0.09
    Fx.celebrate(self.fx, w, h, if reward.complete then 1.8 else 1)
    Keyboard.ripple(self.keyboard, self.keyboard.byId[' '], 1.5)
    Keyboard.ripple(self.keyboard, self.keyboard.byId['g'], 1.2)
    if reward.complete then
        local _, y, unit = Keyboard.project(self.keyboard, self.keyboard.byId['b'])
        Fx.shout(self.fx, 'dodon', w / 2, y, unit * 1.3, palette.hits[palette.CHEER], 0.9)
        Sound.complete(self.sound)
    else
        self.reward = reward
        self.rewardAge = 0
        Sound.milestone(self.sound)
    end
end

local function land(self: Stage, beam: Beam)
    local letters = self.keyboard.letters
    beam.mark = Vector.xyz(Letters.center(letters, beam.index))
    local color = palette.hits[beam.hue]
    local x, y = aim(self, beam)
    local _, _, unit = Keyboard.project(self.keyboard, beam.key)
    Fx.impact(self.fx, x, y, unit, beam.hue, beam.heat)
    if beam.raise then
        Letters.rise(letters, beam.index)
        Keyboard.flare(self.keyboard, (Letters.center(letters, beam.index)), color, 1.2)
    elseif beam.index > 0 then
        Letters.crack(letters, beam.index, color, 1 + beam.heat * 0.4)
        Keyboard.flare(self.keyboard, (Letters.center(letters, beam.index)), color, 1)
        Sound.crack(self.sound, beam.index, beam.combo)
    end
    if beam.follow then
        self.waiting -= 1
        bringDown(self)
        Letters.show(letters, beam.follow)
        -- The beam from the spacebar, aimed at no letter, opens the round. No
        -- hit-stop there: before the first word it only reads as lag.
        local reward = beam.reward
        if reward then
            celebrate(self, reward)
        elseif beam.index > 0 then
            self.freeze = if self.fx.calm then 0 else 0.045
            Sound.word(self.sound, beam.combo)
        else
            letters.age = 0.07
            Sound.start(self.sound)
        end
    end
end

-- All beams fly equally long, so they land in the order the keys were hit.
local function advanceBeams(self: Stage, seconds: number)
    for _, beam in self.beams do
        beam.age += seconds
        if beam.mark == nil and beam.age >= Fx.BEAM_FLIGHT then
            land(self, beam)
        end
    end
    while self.beams[1] and self.beams[1].age >= Fx.BEAM_FLIGHT + Fx.BEAM_FADE do
        table.remove(self.beams, 1)
    end
end

local function dropBeams(self: Stage)
    self.beams = {}
    self.waiting = 0
end

local function begin(self: Stage, key: Keyboard.Key)
    Game.start(self.game)
    self.reward = nil
    self.page = 0
    Keyboard.strike(self.keyboard, key, palette.target, 1.4)
    Keyboard.ripple(self.keyboard, key, 0.8)
    fire(self, key, 0, palette.CHEER, 0, self.game.queue[1])
    -- Lands at once, so the press itself sets everything off.
    local beam = self.beams[#self.beams]
    beam.age = Fx.BEAM_FLIGHT
    land(self, beam)
end

local function strike(self: Stage, id: string)
    local key = self.keyboard.byId[id]
    if key == nil then
        return
    end
    local g = self.game
    if self.page > 0 and id ~= ' ' then
        return
    end
    Sound.key(self.sound, if id == ' ' then 1.3 else 1)
    if id == ' ' then
        if Game.canStart(g) then
            begin(self, key)
        else
            -- Many typists tap space between words. Let it feel good, cost nothing.
            Keyboard.strike(self.keyboard, key, palette.target, 0.5)
        end
        return
    end

    local letters = self.keyboard.letters
    local x, y, unit = Keyboard.project(self.keyboard, key)
    local position = g.pos
    local streak = g.combo
    -- The press may finish the stage, so note its name first.
    local stage = Game.stageOf(g)
    local result = Game.press(g, id)
    if result == 'miss' then
        Sound.miss(self.sound, streak)
        Keyboard.strike(self.keyboard, key, palette.miss, 0.9)
        Fx.miss(self.fx, x, y, unit)
        if self.waiting == 0 then
            Letters.stumble(letters, position)
        end
        return
    end

    local hot = heat(self)
    self.hue = key.hue
    Keyboard.strike(self.keyboard, key, palette.hits[key.hue], 1 + hot * 0.5)
    -- 'ignored' lands here too: keys are fun to hit on the title screen.
    Fx.hit(self.fx, x, y, unit, key.hue, hot)
    if result == 'word' or result == 'milestone' or result == 'complete' then
        Keyboard.ripple(self.keyboard, key, 0.55 + hot * 0.35)
        local reward: Reward? = nil
        if stage and result ~= 'word' then
            reward = { title = `{stage.title} cleared!`, line = `+{Game.MILESTONE_SECONDS} seconds`, complete = result == 'complete' }
        end
        fire(self, key, position, key.hue, hot, g.queue[1] or '', reward)
        persist(self)
    elseif result == 'hit' then
        fire(self, key, position, key.hue, hot)
    end
    if result ~= 'ignored' then
        Sound.zap(self.sound)
    end
    if result ~= 'ignored' and g.combo % 10 == 0 then
        Sound.combo(self.sound)
        self.comboPunch = 0.45
        Keyboard.ripple(self.keyboard, key, 0.5)
        -- Shouted from alternate wings, clear of the word.
        local wing = if g.combo % 20 == 0 then 0 else self.size.x
        Fx.shout(self.fx, 'gogogo', wing, self.size.y * 0.56, unit * 0.8, palette.hits[palette.CHEER], 0.8)
    end
end

-- The end of the splash, also when a key cuts it short: quietly, when that key
-- starts a round and brings its own noise.
local function lightsOn(self: Stage, quiet: boolean?)
    self.splash = nil
    dropBeams(self)
    local letters = self.keyboard.letters
    for i = 1, #TITLE do
        Letters.rise(letters, i)
        local key = self.keyboard.byId[string.sub(TITLE, i, i)]
        Keyboard.release(self.keyboard, key)
    end
    if quiet then
        return
    end
    local x, y, unit = Keyboard.project(self.keyboard, self.keyboard.byId['g'])
    local _, up = aim(self, { key = self.keyboard.byId['g'], index = 0, hue = 1, heat = 0, combo = 0, age = 0 })
    Fx.finish(self.fx, x, up, math.abs(y - up) * 0.8, 0.5)
    Fx.flashScreen(self.fx, palette.white, 0.5)
    Keyboard.ripple(self.keyboard, self.keyboard.byId['g'], 1.4)
    Keyboard.flare(self.keyboard, 0, palette.hits[palette.CHEER], 2)
    Fx.shout(self.fx, 'dodon', self.size.x / 2, y, unit * 1.2, palette.hits[palette.CHEER], 0.8)
    Sound.splash(self.sound)
end

local function advanceSplash(self: Stage, seconds: number)
    local splash = self.splash
    if splash == nil then
        self.dark = math.max(0, self.dark - seconds / 0.12)
        self.hud = math.min(1, self.hud + seconds / SPLASH_HUD)
        return
    end
    if splash.age == 0 then
        Letters.hide(self.keyboard.letters)
        if not splash.again then
            Sound.swell(self.sound)
        end
    end
    local pace = if splash.again then SPLASH_AGAIN else SPLASH_OPENING
    splash.age += seconds
    -- Every key lets a little more light in.
    local toward = if splash.typed == 0 then 1 else 0.86 - splash.typed * 0.07
    self.dark += (toward - self.dark) * (1 - math.exp(-seconds * 14))
    while splash.typed < #TITLE and splash.age >= pace.first + splash.typed * pace.step do
        local last = self.keyboard.byId[string.sub(TITLE, splash.typed, splash.typed)]
        if last then
            Keyboard.release(self.keyboard, last)
        end
        splash.typed += 1
        local key = self.keyboard.byId[string.sub(TITLE, splash.typed, splash.typed)]
        local x, y, unit = Keyboard.project(self.keyboard, key)
        Keyboard.strike(self.keyboard, key, palette.hits[key.hue], 1.6)
        Fx.hit(self.fx, x, y, unit, key.hue, 0.3)
        table.insert(self.beams, {
            key = key, index = splash.typed, hue = key.hue, heat = 0.4, combo = 0, age = 0, raise = true,
        })
        Sound.letter(self.sound, splash.typed)
    end
    if splash.age >= pace.first + pace.step * (#TITLE - 1) + pace.lights then
        lightsOn(self)
    end
end

function init(self: Stage, context: Context): boolean
    -- The first init runs before the view model is bound and is thrown away.
    local vm = context:viewModel()
    if vm == nil then
        return true
    end
    self.context = context
    for _, name in TEXTS do
        local property = vm:getString(name)
        assert(property, `view model has no string "{name}"`)
        self.texts[name] = property
    end
    for _, name in NUMBERS do
        local property = vm:getNumber(name)
        assert(property, `view model has no number "{name}"`)
        self.numbers[name] = property
    end
    Keyboard.init(self.keyboard, context)
    Sound.init(self.sound, context)
    Sound.warmUp(self.sound)
    Letters.show(self.keyboard.letters, TITLE)
    return true
end

function resize(self: Stage, size: Vector, scale: number)
    self.size = size
    local w, h = size.x, size.y
    if w < 1 or h < 1 then
        return
    end
    -- What the HUD stacks over the letters: stats, time bar, two words to come.
    local stat, label, _, nextSize = typeSizes(w, h)
    Keyboard.place(self.keyboard, w, h, 52 + (stat + label) * 1.6 + nextSize * 3.4, FOOTER, scale)

    self.full = Path.new()
    self.full:moveTo(Vector.xy(0, 0))
    self.full:lineTo(Vector.xy(w, 0))
    self.full:lineTo(Vector.xy(w, h))
    self.full:lineTo(Vector.xy(0, h))
    self.full:close()
    self.backdrop.gradient = Gradient.radial(Vector.xy(w / 2, h * 0.42), math.max(w, h) * 0.7, {
        { position = 0, color = Color.rgb(40, 58, 128) },
        { position = 0.55, color = Color.rgb(20, 24, 50) },
        { position = 1, color = Color.rgb(10, 14, 39) },
    })

    -- Manga halftone: dots swell toward the top corners.
    self.dots = Path.new()
    local step = math.max(14, math.sqrt(w * h) / 62)
    local row = 0
    local y = 0
    while y < h * 0.62 do
        local x = (row % 2) * step / 2
        while x <= w + step do
            local edge = math.abs(x / w - 0.5) * 2 - y / (h * 0.62) * 1.05
            local r = step * 0.46 * math.clamp(edge, 0, 1)
            if r > 0.7 then
                self.dots:moveTo(Vector.xy(x + r, y))
                self.dots:lineTo(Vector.xy(x, y + r))
                self.dots:lineTo(Vector.xy(x - r, y))
                self.dots:lineTo(Vector.xy(x, y - r))
                self.dots:close()
            end
            x += step
        end
        y += step / 2
        row += 1
    end
end

function advance(self: Stage, seconds: number): boolean
    if not self.restored then
        self.restored = true
        restore(self)
    end
    local before = math.ceil(self.game.timeLeft)
    local ended = Game.tick(self.game, math.min(seconds, 0.25))
    local after = math.ceil(self.game.timeLeft)
    if after < before and after > 0 and after <= 5 then
        Sound.tick(self.sound)
    end
    if ended then
        persist(self)
        Sound.finish(self.sound, self.game.score > 0 and self.game.score >= self.game.best)
        local _, _, unit = Keyboard.project(self.keyboard, self.keyboard.keys[15])
        dropBeams(self)
        self.reward = nil
        bringDown(self)
        Fx.shout(self.fx, 'dodon', self.size.x / 2, select(2, Keyboard.project(self.keyboard, self.keyboard.byId['b'])), unit * 1.3, palette.hits[palette.CHEER], 0.9)
    end
    -- Hit-stop: the picture holds for a beat on a finisher. The clock does not.
    local visual = math.min(seconds, MAX_STEP)
    if self.freeze > 0 then
        self.freeze -= seconds
        visual *= 0.08
    end
    Keyboard.advance(self.keyboard, visual)
    advanceBeams(self, visual)
    local focus = if self.game.phase == 'play' and self.waiting == 0 then self.game.pos else 0
    Letters.advance(self.keyboard.letters, visual, focus)
    advanceSplash(self, visual)
    -- Not during a round. After one, the drum and the record come first. On the
    -- way back from the results it plays on through the splash.
    local opening = self.splash ~= nil and not self.splash.again
    Sound.music(self.sound, not opening and self.game.phase ~= 'play', if self.game.phase == 'over' then 2.2 else 0.5, seconds)
    local steady = if self.fx.calm or self.game.phase ~= 'play' or self.game.combo < 10 then 0 else 0.12 + heat(self) * 0.4
    Fx.advance(self.fx, visual, steady)
    self.comboPunch *= math.exp(-seconds * 9)
    if self.reward then
        self.rewardAge += seconds
        if self.rewardAge >= REWARD_LIFE then
            self.reward = nil
        end
    end
    local stage, at = Game.stageOf(self.game)
    local goal = if stage and at then 1 - #at.left / #stage.items else 0
    self.goal += (goal - self.goal) * (1 - math.exp(-seconds * 14))
    publish(self)
    return true
end

function draw(self: Stage, renderer: Renderer)
    local w, h = self.size.x, self.size.y
    if w < 1 or h < 1 then
        return
    end
    if self.warm > 0 then
        self.warm -= 1
        Fx.drawWarmUp(renderer, w, h)
    end
    renderer:drawPath(self.full, self.backdrop)
    renderer:drawPath(self.dots, self.dotPaint)
    Fx.drawLines(self.fx, renderer, w, h, self.hue)
    Fx.drawBehind(self.fx, renderer)

    local _, _, unit = Keyboard.project(self.keyboard, self.keyboard.keys[15])
    local dx, dy, roll = Fx.shakeOffset(self.fx, unit)
    renderer:save()
    renderer:transform(
        Mat2D.withTranslation(w / 2 + dx, h * 0.7 + dy)
            * Mat2D.withRotation(roll)
            * Mat2D.withTranslation(-w / 2, -h * 0.7)
    )
    local idle = if self.game.phase == 'play' then 0 else 0.3
    local target = if self.game.phase == 'play' then Game.expected(self.game) else ' '
    Keyboard.draw(self.keyboard, renderer, target, idle)
    if self.dark > 0 then
        self.darkPaint.color = Fx.fade(palette.ink, self.dark)
        -- Wider than the window: the shake moves it too.
        renderer:save()
        renderer:transform(Mat2D.withTranslation(w / 2, h / 2) * Mat2D.withScale(1.2, 1.2) * Mat2D.withTranslation(-w / 2, -h / 2))
        renderer:drawPath(self.full, self.darkPaint)
        renderer:restore()
    end
    for _, beam in self.beams do
        local x0, y0, reach = Keyboard.project(self.keyboard, beam.key)
        local x1, y1 = aim(self, beam)
        Fx.drawBeam(self.fx, renderer, x0, y0, x1, y1, beam.age, reach * (0.2 + beam.heat * 0.07), palette.hits[beam.hue])
    end
    Fx.draw(self.fx, renderer, w)
    renderer:restore()

    local flash = Fx.flashOpacity(self.fx)
    if flash > 0 then
        self.flashPaint.color = Fx.fade(self.fx.flashColor, flash)
        renderer:drawPath(self.full, self.flashPaint)
    end
end

-- Key codes are GLFW's: letters are their uppercase ASCII codes.
local ENTER, ESCAPE, TAB, ZERO, RIGHT, LEFT, DOWN, UP = 257, 256, 258, 48, 262, 263, 264, 265

local function choosePack(self: Stage, step: number)
    if Game.choose(self.game, step) then
        Sound.key(self.sound, if step > 0 then 1.15 else 1)
        persist(self)
        if self.page > 0 then
            publishPages(self)
        end
    end
end

function keyboardEvent(self: Stage, event: KeyboardEvent): boolean
    if event.control or event.alt or event.meta then
        return false
    end
    local id = ''
    if event.key >= 65 and event.key <= 90 then
        id = string.char(event.key + 32)
    elseif event.key == 32 or event.key == ENTER then
        id = ' '
    end

    if event.phase == 'up' then
        local key = self.keyboard.byId[id]
        if key then
            Keyboard.release(self.keyboard, key)
        end
        return id ~= ''
    elseif event.phase == 'repeat' then
        return id ~= ''
    end

    local splash = self.splash
    if splash then
        -- Back from a round, SPACE means the next one, not just "skip".
        local onward = splash.again and id == ' '
        lightsOn(self, onward)
        if not onward then
            return true
        end
    end
    if event.key == ESCAPE and self.page > 0 then
        turnPage(self, 0)
        return true
    elseif (event.key == DOWN or event.key == UP) and self.game.phase == 'title' then
        Sound.key(self.sound, 1)
        turnPage(self, self.page + (if event.key == DOWN then 1 else -1))
        return true
    elseif event.key == ESCAPE then
        local history = self.game.history
        if history.open then
            History.leaveRound(history)
            persist(self)
        end
        local left = self.game.phase ~= 'title'
        self.game = Game.new(history)
        self.reward = nil
        dropBeams(self)
        if left then
            Letters.shatter(self.keyboard.letters, palette.hits[1])
            self.splash = { age = 0, typed = 0, again = true }
            self.hud = 0
        end
        Letters.show(self.keyboard.letters, TITLE)
        return true
    elseif event.key == TAB then
        self.fx.calm = not self.fx.calm
        self.keyboard.letters.calm = self.fx.calm
        self.game.history.calm = self.fx.calm
        persist(self)
        return true
    elseif event.key == LEFT or event.key == RIGHT then
        choosePack(self, if event.key == RIGHT then 1 else -1)
        return true
    elseif event.key == ZERO then
        Sound.toggle(self.sound)
        self.game.history.muted = self.sound.muted
        persist(self)
        return true
    elseif id ~= '' then
        strike(self, id)
        return true
    end
    return false
end

-- The 3D keys can be tapped too, so the game works without a keyboard.
function pointerDown(self: Stage, event: PointerEvent)
    if self.splash then
        lightsOn(self)
        event:hit()
        return
    end
    local key = if self.page == 0 then Keyboard.pick(self.keyboard, event.position.x, event.position.y) else nil
    if key then
        self.taps[event.id] = key
        strike(self, key.id)
        event:hit()
    elseif self.game.phase == 'title' and event.position.y < self.size.y * 0.3 then
        -- The pack's name: tap its left side for the one before, right for the next.
        choosePack(self, if event.position.x < self.size.x / 2 then -1 else 1)
        event:hit()
    elseif self.page > 0 then
        turnPage(self, self.page + 1)
        event:hit()
    end
end

function pointerUp(self: Stage, event: PointerEvent)
    local key = self.taps[event.id]
    if key then
        Keyboard.release(self.keyboard, key)
        self.taps[event.id] = nil
    end
end

return function(context: Context): Layout<Stage>
    return {
        beams = {},
        waiting = 0,
        game = Game.new(),
        keyboard = Keyboard.new(),
        fx = Fx.new(),
        sound = Sound.new(),
        texts = {},
        numbers = {},
        context = nil,
        size = Vector.xy(0, 0),
        hue = 3,
        freeze = 0,
        warm = WARM_FRAMES,
        comboPunch = 0,
        reward = nil,
        rewardAge = 0,
        page = 0,
        restored = false,
        splash = { age = 0, typed = 0, again = false },
        dark = 1,
        hud = 0,
        kept = false,
        goal = 0,
        taps = {},
        backdrop = Paint.with({ style = 'fill', color = palette.white }),
        full = Path.new(),
        dots = Path.new(),
        dotPaint = Paint.with({ style = 'fill', color = Color.rgba(42, 125, 255, 30) }),
        darkPaint = Paint.with({ style = 'fill', color = palette.ink }),
        flashPaint = Paint.with({ style = 'fill', color = palette.white }),
        init = init,
        resize = resize,
        advance = advance,
        draw = draw,
        keyboardEvent = keyboardEvent,
        pointerDown = pointerDown,
        pointerUp = pointerUp,
        pointerExit = pointerUp,
    }
end
