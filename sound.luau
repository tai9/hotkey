-- Sound effects. The files come from tools/make_sfx.py, already mixed against
-- each other, so nearly everything plays at full volume.
-- The part of Audio the music needs, so a test can stand in for it.
export type Engine = {
    time: () -> number,
    playAtTime: (AudioSource, number) -> AudioSound?,
}

export type Sound = {
    engine: Engine,
    sources: { [string]: AudioSource },
    -- Playing sounds, oldest first: a cap keeps very fast typing from piling up.
    voices: { AudioSound },
    muted: boolean,
    turn: number,
    -- The title's music, as overlapping passes of one file.
    lobby: {
        wanted: boolean,
        passes: { AudioSound },
        -- Engine time the next pass begins, and the fade in, 0 to 1.
        next: number,
        level: number,
    },
}

local M = {}

local MAX_VOICES = 28
local FADE_FRAMES = 400
-- 16 bars at 100 BPM. The file is longer: its last notes ring over the next pass.
local LOOP_SECONDS = 38.4
local LOBBY_FADE_IN = 1.2
local LOBBY_FADE_OUT = 30000
local NOTES = 13
local NAMES = { 'zap', 'combo', 'miss', 'broken', 'start', 'tick', 'time', 'best', 'milestone', 'swell', 'splash', 'lobby' }
local SETS = { key = 3, crack = 3, note = NOTES, word = 3 }

function M.new(engine: Engine?): Sound
    return {
        engine = engine or { time = Audio.time, playAtTime = Audio.playAtTime },
        sources = {}, voices = {}, muted = false, turn = 0,
        lobby = { wanted = false, passes = {}, next = 0, level = 0 },
    }
end

function M.init(self: Sound, context: Context)
    local function load(name: string)
        local source = context:audio(name)
        assert(source, `sound "{name}" is missing`)
        self.sources[name] = source
    end
    for _, name in NAMES do
        load(name)
    end
    for name, count in SETS do
        for i = 1, count do
            load(name .. i)
        end
    end
end

-- The first sound opens the audio engine, and each file has a first decode.
-- Pay for both while the game loads, with voices that stop before they start.
function M.warmUp(self: Sound)
    for _, source in self.sources do
        local voice = Audio.playInTime(source, 1)
        if voice then
            voice.volume = 0
            voice:stop()
        end
    end
end

local function play(self: Sound, name: string, volume: number?, delay: number?)
    local source = self.sources[name]
    if self.muted or source == nil then
        return
    end
    -- Nil when there is no audio device, as in headless runs.
    local voice = if delay then Audio.playInTime(source, delay) else Audio.play(source)
    if voice == nil then
        return
    end
    voice.volume = volume or 1
    table.insert(self.voices, voice)
    if #self.voices > MAX_VOICES then
        local oldest = table.remove(self.voices, 1)
        if oldest then
            oldest:stop(FADE_FRAMES)
        end
    end
end

-- Cycles through the takes of a sound, so no two in a row are the same.
local function take(self: Sound, name: string): string
    self.turn += 1
    return name .. (self.turn % SETS[name] + 1)
end

function M.key(self: Sound, volume: number)
    play(self, take(self, 'key'), volume)
end

function M.zap(self: Sound)
    play(self, 'zap')
end

-- `step` is the letter's place in its word: each one climbs a note, and a
-- longer streak starts the climb higher.
function M.crack(self: Sound, step: number, combo: number)
    play(self, take(self, 'crack'))
    play(self, 'note' .. math.clamp(step + math.min(3, math.floor(combo / 20)), 1, NOTES))
end

function M.word(self: Sound, combo: number)
    play(self, if combo >= 40 then 'word3' elseif combo >= 15 then 'word2' else 'word1')
end

function M.combo(self: Sound)
    play(self, 'combo')
end

function M.miss(self: Sound, lostCombo: number)
    play(self, 'miss')
    if lostCombo >= 10 then
        play(self, 'broken')
    end
end

function M.milestone(self: Sound)
    play(self, 'milestone')
end

function M.complete(self: Sound)
    play(self, 'milestone')
    play(self, 'best', 1, 1.1)
end

-- A letter of the splash standing up: the notes of one open chord.
function M.letter(self: Sound, index: number)
    play(self, take(self, 'key'), 1.2)
    play(self, 'note' .. ({ 1, 3, 4, 6, 8, 9 })[index])
end

function M.swell(self: Sound)
    play(self, 'swell')
end

function M.splash(self: Sound)
    play(self, 'splash')
end

local function stopLobby(self: Sound, fade: number)
    for _, pass in self.lobby.passes do
        pass:stop(fade)
    end
    self.lobby.passes = {}
end

-- Call every frame. Music plays while `wanted`, from the top each time, and
-- `after` seconds late so that what ended the round can be heard first.
function M.music(self: Sound, wanted: boolean, after: number, seconds: number)
    local lobby = self.lobby
    local on = wanted and not self.muted
    if on ~= lobby.wanted then
        lobby.wanted = on
        if not on then
            stopLobby(self, LOBBY_FADE_OUT)
            return
        end
        lobby.next = self.engine.time() + after
        lobby.level = 0
    end
    if not on then
        return
    end
    local now = self.engine.time()
    -- Booked a second ahead, so a slow frame never leaves a gap.
    if now >= lobby.next - 1 then
        local pass = self.engine.playAtTime(self.sources.lobby, math.max(lobby.next, now))
        -- Nil without an audio device: look again in a while, not every frame.
        lobby.next = math.max(lobby.next, now) + (if pass then LOOP_SECONDS else 5)
        if pass then
            pass.volume = lobby.level
            table.insert(lobby.passes, pass)
            if #lobby.passes > 2 then
                table.remove(lobby.passes, 1)
            end
        end
    end
    local first = lobby.passes[1]
    if lobby.level < 1 and first and first:time() > 0 then
        lobby.level = math.min(1, lobby.level + seconds / LOBBY_FADE_IN)
        for _, pass in lobby.passes do
            pass.volume = lobby.level
        end
    end
end

function M.start(self: Sound)
    play(self, 'start')
end

function M.tick(self: Sound)
    play(self, 'tick')
end

function M.finish(self: Sound, isBest: boolean)
    play(self, 'time')
    if isBest then
        play(self, 'best', 1, 0.75)
    end
end

function M.toggle(self: Sound)
    self.muted = not self.muted
    for _, voice in self.voices do
        voice:stop(FADE_FRAMES)
    end
    self.voices = {}
    if not self.muted then
        play(self, 'note6')
    end
end

return M
