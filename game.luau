-- Pure game rules: no drawing, no view model. Covered by game_test.luau.
local packs = require('packs')
local History = require('history')

export type Phase = 'title' | 'play' | 'over'
-- 'milestone' and 'complete' are words too: the last of a stage, and of a pack.
export type Result = 'hit' | 'word' | 'milestone' | 'complete' | 'miss' | 'ignored'

export type Game = {
    phase: Phase,
    timeLeft: number,
    elapsed: number,
    overFor: number,
    score: number,
    best: number,
    combo: number,
    maxCombo: number,
    hits: number,
    misses: number,
    wordsDone: number,
    queue: { string },
    pos: number,
    -- Set when the round ended by finishing the pack, not by the clock.
    completed: boolean,
    -- Index into packs.luau; the stage being dealt runs ahead of the one typed.
    pack: number,
    dealing: number,
    bag: { string },
    -- The item being typed: when it began, and its misses so far.
    itemStart: number,
    itemMisses: number,
    -- What was typed with a miss this round.
    slips: { string },
    -- The finished round's place on its pack's board.
    place: number?,
    -- Outlives the round, and the launch when somebody keeps it.
    history: History.History,
}

local M = {}

M.ROUND_SECONDS = 60
M.MILESTONE_SECONDS = 5
-- Keys still flying when the clock runs out must not restart the round.
M.RESTART_LOCK = 0.9

-- Back to the title, with what is remembered.
function M.new(remembered: History.History?): Game
    local history = remembered or History.new()
    local pack = 1
    for i, candidate in packs do
        if candidate.id == history.pack then
            pack = i
        end
    end
    return {
        phase = 'title',
        timeLeft = M.ROUND_SECONDS,
        elapsed = 0,
        overFor = 0,
        score = 0,
        best = History.best(history, packs[pack].id),
        combo = 0,
        maxCombo = 0,
        hits = 0,
        misses = 0,
        wordsDone = 0,
        queue = {},
        pos = 1,
        itemStart = 0,
        itemMisses = 0,
        slips = {},
        place = nil,
        history = history,
        completed = false,
        pack = pack,
        dealing = 1,
        bag = {},
    }
end

function M.packOf(g: Game): packs.Pack
    return packs[g.pack]
end

-- The stage being typed and how the pack stands; nil for a pack without stages.
function M.stageOf(g: Game): (packs.Stage?, History.Progress?)
    local pack = packs[g.pack]
    local stages = pack.stages
    if stages == nil then
        return nil, nil
    end
    local at = g.history.progress[pack.id]
    if at == nil then
        at = { stage = 1, left = table.clone(stages[1].items), completed = false }
        g.history.progress[pack.id] = at
    end
    return stages[at.stage], at
end

-- Everything a pack can ask for, in order.
function M.itemsOf(g: Game): { string }
    local pack = packs[g.pack]
    local items: { string } = {}
    for _, stage in pack.stages or {} do
        table.move(stage.items, 1, #stage.items, #items + 1, items)
    end
    for _, tier in pack.tiers or {} do
        table.move(tier, 1, #tier, #items + 1, items)
    end
    return items
end

-- Steps through the packs, around the ends. Only before a round.
function M.choose(g: Game, step: number): boolean
    if g.phase ~= 'title' then
        return false
    end
    g.pack = (g.pack - 1 + step) % #packs + 1
    g.history.pack = packs[g.pack].id
    g.best = History.best(g.history, g.history.pack)
    return true
end

-- Words get longer as the round goes on.
function M.tierFor(wordsDone: number): number
    if wordsDone < 6 then
        return 1
    elseif wordsDone < 16 then
        return 2
    end
    return 3
end

local function shuffled(items: { string }): { string }
    local bag = table.clone(items)
    for i = #bag, 2, -1 do
        local j = math.random(1, i)
        bag[i], bag[j] = bag[j], bag[i]
    end
    return bag
end

-- Nil once the whole pack has been dealt.
local function draw(g: Game): string?
    local pack = packs[g.pack]
    local stages = pack.stages
    if stages then
        while #g.bag == 0 do
            g.dealing += 1
            if g.dealing > #stages then
                return nil
            end
            g.bag = shuffled(stages[g.dealing].items)
        end
        return table.remove(g.bag)
    end
    local tiers = pack.tiers :: { { string } }
    local pool = tiers[M.tierFor(g.wordsDone + #g.queue)]
    local word = pool[math.random(1, #pool)]
    -- Never show the same word twice within the visible queue.
    for _ = 1, 8 do
        if not table.find(g.queue, word) then
            break
        end
        word = pool[math.random(1, #pool)]
    end
    return word
end

local function fill(g: Game)
    while #g.queue < 4 do
        local item = draw(g)
        if item == nil then
            break
        end
        table.insert(g.queue, item)
    end
end

function M.start(g: Game)
    g.phase = 'play'
    g.timeLeft = M.ROUND_SECONDS
    g.elapsed = 0
    g.overFor = 0
    g.score = 0
    g.combo = 0
    g.maxCombo = 0
    g.hits = 0
    g.misses = 0
    g.wordsDone = 0
    g.queue = {}
    g.pos = 1
    g.completed = false
    g.itemStart = 0
    g.itemMisses = 0
    g.slips = {}
    g.place = nil
    -- Pick up where the pack was left.
    local _, at = M.stageOf(g)
    if at then
        g.dealing = at.stage
        g.bag = shuffled(at.left)
    end
    fill(g)
end

function M.canStart(g: Game): boolean
    return g.phase == 'title' or (g.phase == 'over' and g.overFor >= M.RESTART_LOCK)
end

local function result(g: Game): History.Round
    return { score = g.score, wpm = M.wpm(g), accuracy = M.accuracy(g), at = History.now() }
end

local function finish(g: Game)
    g.phase = 'over'
    g.overFor = 0
    g.best = math.max(g.best, g.score)
    g.place = History.finishRound(g.history, packs[g.pack].id, result(g), g.maxCombo)
end

-- Returns true on the tick the round ends.
function M.tick(g: Game, seconds: number): boolean
    if g.phase == 'over' then
        g.overFor += seconds
        return false
    elseif g.phase ~= 'play' then
        return false
    end
    g.elapsed += seconds
    g.timeLeft = math.max(0, g.timeLeft - seconds)
    if g.timeLeft > 0 then
        return false
    end
    finish(g)
    return true
end

function M.multiplier(combo: number): number
    return math.min(8, 1 + math.floor(combo / 10))
end

function M.expected(g: Game): string
    local word = g.queue[1]
    if g.phase ~= 'play' or word == nil then
        return ''
    end
    return string.sub(word, g.pos, g.pos)
end

-- Counts a finished item toward its stage.
local function tickOff(g: Game, item: string): Result
    local _, at = M.stageOf(g)
    local stages = packs[g.pack].stages
    if at == nil or stages == nil then
        return 'word'
    end
    local i = table.find(at.left, item)
    if i then
        table.remove(at.left, i)
    end
    if #at.left > 0 then
        return 'word'
    end
    local last = at.stage == #stages
    at.stage = if last then 1 else at.stage + 1
    at.left = table.clone(stages[at.stage].items)
    if last then
        at.completed = true
        g.completed = true
        finish(g)
        return 'complete'
    end
    g.timeLeft += M.MILESTONE_SECONDS
    return 'milestone'
end

function M.press(g: Game, letter: string): Result
    if g.phase ~= 'play' then
        return 'ignored'
    end
    local expected = M.expected(g)
    History.press(g.history, expected, letter == expected)
    if letter ~= expected then
        g.misses += 1
        g.itemMisses += 1
        g.combo = 0
        return 'miss'
    end
    g.hits += 1
    g.combo += 1
    g.maxCombo = math.max(g.maxCombo, g.combo)
    g.score += 10 * M.multiplier(g.combo)
    g.pos += 1
    local word = g.queue[1]
    -- Spaces type themselves.
    if string.sub(word, g.pos, g.pos) == ' ' then
        g.pos += 1
    end
    if g.pos <= #word then
        return 'hit'
    end
    g.score += 20 * #word * M.multiplier(g.combo)
    g.wordsDone += 1
    History.finishItem(g.history, word, g.itemMisses, g.elapsed - g.itemStart, History.today())
    if g.itemMisses > 0 then
        table.insert(g.slips, word)
    end
    g.itemStart = g.elapsed
    g.itemMisses = 0
    table.remove(g.queue, 1)
    g.pos = 1
    fill(g)
    g.history.open = { pack = packs[g.pack].id, round = result(g), combo = g.maxCombo }
    return tickOff(g, word)
end

-- Five correct letters count as one word, the usual typing-test convention.
function M.wpm(g: Game): number
    if g.elapsed < 1 then
        return 0
    end
    return math.floor((g.hits / 5) / (g.elapsed / 60) + 0.5)
end

function M.accuracy(g: Game): number
    local total = g.hits + g.misses
    if total == 0 then
        return 100
    end
    -- Rounded down, so 100% always means a perfect round.
    return math.floor(100 * g.hits / total)
end

function M.rank(g: Game): string
    local power = M.wpm(g) * (M.accuracy(g) / 100) ^ 2
    if power >= 80 then
        return 'S'
    elseif power >= 60 then
        return 'A'
    elseif power >= 40 then
        return 'B'
    elseif power >= 22 then
        return 'C'
    end
    return 'D'
end

return M
