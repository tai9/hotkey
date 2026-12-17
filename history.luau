-- Everything the game remembers between launches: what was typed, how it went,
-- the best rounds and how far each pack has come. Pure data, no drawing. A
-- script cannot write files, so `encode` makes one line of text for whoever
-- started the game to keep (see `play`), and `decode` reads it back.
local packs = require('packs')

-- `best` is the quickest clean run, in milliseconds; 0 until there is one.
export type Item = { count: number, misses: number, best: number }
export type Key = { hits: number, misses: number }
-- `at` is when it ended, as `now` counts; the first saves held only the day.
export type Round = { score: number, wpm: number, accuracy: number, at: number }
-- Where a pack stands. `left` is what the current stage still asks for.
export type Progress = { stage: number, left: { string }, completed: boolean }
-- The round being played, as of its last finished item.
export type Open = { pack: string, round: Round, combo: number }
export type Day = { day: number, items: number, seconds: number }

export type History = {
    items: { [string]: Item },
    keys: { [string]: Key },
    boards: { [string]: { Round } },
    progress: { [string]: Progress },
    days: { Day },
    rounds: number,
    typed: number,
    seconds: number,
    bestWpm: number,
    bestCombo: number,
    pack: string,
    muted: boolean,
    calm: boolean,
    open: Open?,
}

local M = {}

local VERSION = 'H1'
M.BOARD = 5
local MAX_DAYS = 60

function M.new(): History
    return {
        items = {}, keys = {}, boards = {}, progress = {}, days = {},
        rounds = 0, typed = 0, seconds = 0, bestWpm = 0, bestCombo = 0,
        pack = packs[1].id, muted = false, calm = false, open = nil,
    }
end

-- Minutes since 1970 on the player's own clock, and days on their calendar.
function M.now(): number
    return math.floor(os.time(os.date('*t') :: any) / 60)
end

function M.today(): number
    return M.now() // 1440
end

-- "17 Dec 14:54". A number too small to be minutes is a day from an early save.
function M.when(at: number): string
    if at < 1000000 then
        return os.date('!%d %b', at * 86400) :: any
    end
    return os.date('!%d %b %H:%M', at * 60) :: any
end

-- 10000 as "10,000".
function M.commas(n: number): string
    local text = tostring(n)
    local count = 1
    while count > 0 do
        text, count = string.gsub(text, '^(-?%d+)(%d%d%d)', '%1,%2')
    end
    return text
end

local function keyOf(h: History, letter: string): Key
    local key = h.keys[letter]
    if key == nil then
        key = { hits = 0, misses = 0 }
        h.keys[letter] = key
    end
    return key
end

-- `letter` is the one that was asked for, not the one that was hit.
function M.press(h: History, letter: string, hit: boolean)
    local key = keyOf(h, letter)
    if hit then
        key.hits += 1
    else
        key.misses += 1
    end
end

function M.finishItem(h: History, text: string, misses: number, seconds: number, day: number)
    local item = h.items[text]
    if item == nil then
        item = { count = 0, misses = 0, best = 0 }
        h.items[text] = item
    end
    item.count += 1
    item.misses += misses
    local ms = math.floor(seconds * 1000 + 0.5)
    if misses == 0 and (item.best == 0 or ms < item.best) then
        item.best = ms
    end
    h.typed += 1
    h.seconds += seconds
    local last = h.days[#h.days]
    if last == nil or last.day ~= day then
        last = { day = day, items = 0, seconds = 0 }
        table.insert(h.days, last)
        if #h.days > MAX_DAYS then
            table.remove(h.days, 1)
        end
    end
    last.items += 1
    last.seconds += seconds
end

-- Returns the round's place on its pack's board, or nil when it missed it.
-- A round left early counts too, but not for the best WPM: a few quick words
-- would beat any full minute.
function M.finishRound(h: History, pack: string, round: Round, combo: number, early: boolean?): number?
    h.open = nil
    h.rounds += 1
    if not early then
        h.bestWpm = math.max(h.bestWpm, round.wpm)
    end
    h.bestCombo = math.max(h.bestCombo, combo)
    if round.score <= 0 then
        return nil
    end
    local board = h.boards[pack]
    if board == nil then
        board = {}
        h.boards[pack] = board
    end
    local place = #board + 1
    while place > 1 and board[place - 1].score < round.score do
        place -= 1
    end
    if place > M.BOARD then
        return nil
    end
    table.insert(board, place, round)
    board[M.BOARD + 1] = nil
    return place
end

-- Counts the round that was left before its time ran out, if there is one.
function M.leaveRound(h: History)
    local open = h.open
    if open then
        M.finishRound(h, open.pack, open.round, open.combo, true)
    end
end

function M.best(h: History, pack: string): number
    local board = h.boards[pack]
    return if board and board[1] then board[1].score else 0
end

-- Days played in a row, up to today. Not having played yet today breaks nothing.
function M.streak(h: History, today: number): number
    local count, expected = 0, today
    for i = #h.days, 1, -1 do
        local day = h.days[i].day
        if count == 0 and day == today - 1 then
            expected = day
        end
        if day ~= expected then
            break
        end
        count += 1
        expected -= 1
    end
    return count
end

-- The names with the highest rate, worst first; ties go by the alphabet.
local function worst(rates: { [string]: number }, count: number): { string }
    local names: { string } = {}
    for name in rates do
        table.insert(names, name)
    end
    table.sort(names, function(a: string, b: string): boolean
        return if rates[a] == rates[b] then a < b else rates[a] > rates[b]
    end)
    return table.move(names, 1, math.min(count, #names), 1, {})
end

-- The items missed most per time typed.
function M.hardest(h: History, items: { string }, count: number): { string }
    local rates: { [string]: number } = {}
    for _, text in items do
        local item = h.items[text]
        if item and item.misses > 0 then
            rates[text] = item.misses / item.count
        end
    end
    return worst(rates, count)
end

-- The letters missed most often, once there is enough to judge by.
function M.hardestKeys(h: History, count: number): { string }
    local rates: { [string]: number } = {}
    for letter, key in h.keys do
        local total = key.hits + key.misses
        if key.misses > 0 and total >= 8 then
            rates[letter] = key.misses / total
        end
    end
    return worst(rates, count)
end

-- One line of sections: name;record;record|name;... with commas inside records.
-- Items are only letters and spaces, so nothing needs escaping.
function M.encode(h: History): string
    local out = { VERSION }
    local function section(name: string, records: { string })
        table.insert(out, name .. ';' .. table.concat(records, ';'))
    end
    local function flag(on: boolean): number
        return if on then 1 else 0
    end
    section('total', { `{h.rounds},{h.typed},{math.floor(h.seconds + 0.5)},{h.bestWpm},{h.bestCombo}` })
    section('set', { `{h.pack},{flag(h.muted)},{flag(h.calm)}` })
    local records = {}
    for text, item in h.items do
        table.insert(records, `{text},{item.count},{item.misses},{item.best}`)
    end
    section('item', records)
    records = {}
    for letter, key in h.keys do
        table.insert(records, `{letter},{key.hits},{key.misses}`)
    end
    section('key', records)
    records = {}
    for pack, board in h.boards do
        for _, r in board do
            table.insert(records, `{pack},{r.score},{r.wpm},{r.accuracy},{r.at}`)
        end
    end
    section('board', records)
    records = {}
    for pack, at in h.progress do
        table.insert(records, `{pack},{at.stage},{flag(at.completed)},{table.concat(at.left, ',')}`)
    end
    section('pack', records)
    records = {}
    for _, d in h.days do
        table.insert(records, `{d.day},{d.items},{math.floor(d.seconds + 0.5)}`)
    end
    section('day', records)
    local open = h.open
    if open then
        local r = open.round
        section('open', { `{open.pack},{r.score},{r.wpm},{r.accuracy},{r.at},{open.combo}` })
    end
    -- Lets a reader tell a whole save from one that was cut short.
    table.insert(out, 'end')
    return table.concat(out, '|')
end

local function stagesOf(id: string): { packs.Stage }?
    for _, pack in packs do
        if pack.id == id then
            return pack.stages
        end
    end
    return nil
end

-- Nil when the text is not a save. Records that make no sense are skipped, so
-- a pack that changed since costs only its own place.
function M.decode(text: string): History?
    local sections = string.split(text, '|')
    if sections[1] ~= VERSION then
        return nil
    end
    local h = M.new()
    for s = 2, #sections do
        local records = string.split(sections[s], ';')
        for r = 2, #records do
            local f = string.split(records[r], ',')
            local function number(i: number): number
                return tonumber(f[i]) or 0
            end
            local name = records[1]
            if f[1] == '' then
                continue
            elseif name == 'total' then
                h.rounds, h.typed, h.seconds = number(1), number(2), number(3)
                h.bestWpm, h.bestCombo = number(4), number(5)
            elseif name == 'set' then
                h.pack, h.muted, h.calm = f[1], f[2] == '1', f[3] == '1'
            elseif name == 'item' then
                h.items[f[1]] = { count = math.max(1, number(2)), misses = number(3), best = number(4) }
            elseif name == 'key' then
                h.keys[f[1]] = { hits = number(2), misses = number(3) }
            elseif name == 'board' then
                local board = h.boards[f[1]] or {}
                h.boards[f[1]] = board
                if #board < M.BOARD then
                    table.insert(board, { score = number(2), wpm = number(3), accuracy = number(4), at = number(5) })
                end
            elseif name == 'open' then
                local round = { score = number(2), wpm = number(3), accuracy = number(4), at = number(5) }
                h.open = { pack = f[1], round = round, combo = number(6) }
            elseif name == 'day' then
                table.insert(h.days, { day = number(1), items = number(2), seconds = number(3) })
            elseif name == 'pack' then
                local stages = stagesOf(f[1])
                local stage = if stages then stages[number(2)] else nil
                if stage then
                    local left = {}
                    for i = 4, #f do
                        if table.find(stage.items, f[i]) and not table.find(left, f[i]) then
                            table.insert(left, f[i])
                        end
                    end
                    if #left == 0 then
                        left = table.clone(stage.items)
                    end
                    h.progress[f[1]] = { stage = number(2), left = left, completed = f[3] == '1' }
                end
            end
        end
    end
    -- The game was closed in the middle of a round.
    M.leaveRound(h)
    return h
end

return M
