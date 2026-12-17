local Game = require('game')
local packs = require('packs')
local History = require('history')
local Sound = require('sound')

-- Two packs of ten milestones of six, ahead of the real ones.
for n = 2, 1, -1 do
    local stages = {}
    for s = 1, 10 do
        local items = {}
        for i = 1, 6 do
            table.insert(items, `{string.char(96 + s)}{string.char(96 + i)} test`)
        end
        table.insert(stages, { title = `Stage {s}`, items = items })
    end
    table.insert(packs, 1, { id = `sample-{n}`, title = `Sample {n}`, about = '', stages = stages })
end

local function typeWord(g: Game.Game): Game.Result
    local result: Game.Result
    repeat
        result = Game.press(g, Game.expected(g))
    until result ~= 'hit'
    return result
end

local function wrongLetter(g: Game.Game): string
    return if Game.expected(g) == 'q' then 'z' else 'q'
end

return function(): Tests
    return function(test: Tester)
        test.group('words', function()
            test.case('only use letters on the keyboard', function(expect)
                for _, pack in packs do
                    local pools = if pack.tiers then table.clone(pack.tiers) else {}
                    for _, stage in pack.stages or {} do
                        table.insert(pools, stage.items)
                    end
                    for _, pool in pools do
                        for _, item in pool do
                            expect(string.match(item, '^[a-z ]+$') ~= nil).is(true)
                            expect(string.match(item, '^ ') or string.match(item, ' $') or string.match(item, '  ')).is(nil)
                        end
                    end
                end
            end)
        end)
        test.group('packs', function()
            test.case('deal a stage at a time, nothing twice', function(expect)
                local g = Game.new()
                Game.start(g)
                local seen = {}
                for _, stage in packs[1].stages :: { packs.Stage } do
                    for _ = 1, #stage.items do
                        local item = g.queue[1]
                        expect(table.find(stage.items, item) ~= nil).is(true)
                        expect(seen[item]).is(nil)
                        seen[item] = true
                        typeWord(g)
                    end
                end
            end)
            test.case('the last item of a stage is a milestone and buys time', function(expect)
                local g = Game.new()
                Game.start(g)
                for _ = 1, 5 do
                    expect(typeWord(g)).is('word')
                end
                expect(g.timeLeft).is(60)
                expect(typeWord(g)).is('milestone')
                expect(g.timeLeft).is(65)
                local stage, at = Game.stageOf(g)
                expect((stage :: packs.Stage).title).is('Stage 2')
                expect(#(at :: History.Progress).left).is(6)
            end)
            test.case('progress carries over to the next round', function(expect)
                local g = Game.new()
                Game.start(g)
                local done = {}
                for _ = 1, 3 do
                    done[g.queue[1]] = true
                    typeWord(g)
                end
                Game.tick(g, 61)
                g = Game.new(g.history)
                Game.start(g)
                for _ = 1, 2 do
                    expect(done[g.queue[1]]).is(nil)
                    expect(typeWord(g)).is('word')
                end
                expect(typeWord(g)).is('milestone')
            end)
            test.case('finishing the pack ends the round and opens it again', function(expect)
                local g = Game.new()
                Game.start(g)
                for _ = 1, 59 do
                    typeWord(g)
                end
                expect(typeWord(g)).is('complete')
                expect(g.phase).is('over')
                expect(g.completed).is(true)
                expect(g.best).is(g.score)
                Game.tick(g, 1)
                Game.start(g)
                expect(g.completed).is(false)
                expect(#g.queue).is(4)
                local _, at = Game.stageOf(g)
                expect((at :: History.Progress).stage).is(1)
                expect((at :: History.Progress).completed).is(true)
            end)
            test.case('a pack without stages never runs out', function(expect)
                local g = Game.new()
                Game.choose(g, -1)
                Game.start(g)
                for _ = 1, 200 do
                    expect(typeWord(g)).is('word')
                end
            end)
            test.case('never ask for the space in a phrase', function(expect)
                local g = Game.new()
                Game.start(g)
                g.queue[1] = 'do it'
                Game.press(g, 'd')
                expect(Game.press(g, 'o')).is('hit')
                expect(Game.expected(g)).is('i')
                Game.press(g, 'i')
                expect(Game.press(g, 't')).is('word')
                expect(g.hits).is(4)
            end)
            test.case('wrap around, and change only on the title', function(expect)
                local g = Game.new()
                expect(Game.choose(g, -1)).is(true)
                expect(g.pack).is(#packs)
                Game.choose(g, 1)
                expect(g.pack).is(1)
                Game.start(g)
                expect(Game.choose(g, 1)).is(false)
            end)
            test.case('each keep their own best score', function(expect)
                local g = Game.new()
                Game.start(g)
                typeWord(g)
                Game.tick(g, 61)
                local best = g.best
                g = Game.new(g.history)
                expect(g.best).is(best)
                Game.choose(g, 1)
                expect(g.best).is(0)
                Game.choose(g, -1)
                expect(g.best).is(best)
            end)
        end)
        test.group('history', function()
            -- A round with one slip on its first item, and a full milestone.
            local function played(): Game.Game
                local g = Game.new()
                Game.start(g)
                Game.press(g, wrongLetter(g))
                for _ = 1, 8 do
                    Game.tick(g, 2)
                    typeWord(g)
                end
                return g
            end
            test.case('remembers each item, its misses and its best time', function(expect)
                local g = Game.new()
                Game.start(g)
                local first, second = g.queue[1], g.queue[2]
                local asked = Game.expected(g)
                Game.press(g, wrongLetter(g))
                Game.tick(g, 3)
                typeWord(g)
                Game.tick(g, 2)
                typeWord(g)
                local a, b = g.history.items[first], g.history.items[second]
                expect(a.count).is(1)
                expect(a.misses).is(1)
                expect(a.best).is(0)
                expect(b.misses).is(0)
                expect(b.best).is(2000)
                expect(g.history.keys[asked].misses).is(1)
                expect(g.history.typed).is(2)
                expect(History.hardest(g.history, { first, second }, 3)[1]).is(first)
            end)
            test.case('keeps the five best rounds of a pack, best first', function(expect)
                local h = History.new()
                local function round(score: number): number?
                    return History.finishRound(h, 'arcade', { score = score, wpm = 1, accuracy = 1, at = 1 }, 0)
                end
                expect(round(0)).is(nil)
                for _, score in { 30, 10, 50, 20, 40 } do
                    round(score)
                end
                expect(round(5)).is(nil)
                expect(round(45)).is(2)
                local scores = {}
                for _, r in h.boards['arcade'] do
                    table.insert(scores, r.score)
                end
                expect(table.concat(scores, ' ')).is('50 45 40 30 20')
                expect(h.rounds).is(8)
            end)
            test.case('groups thousands and tells the minute', function(expect)
                expect(History.commas(0)).is('0')
                expect(History.commas(999)).is('999')
                expect(History.commas(10000)).is('10,000')
                expect(History.commas(1234567)).is('1,234,567')
                expect(History.when(20804 * 1440 + 14 * 60 + 5)).is('17 Dec 14:05')
                expect(History.when(20804)).is('17 Dec')
                expect(History.now() // 1440).is(History.today())
            end)
            test.case('a round left early counts once, but not for best WPM', function(expect)
                local g = Game.new()
                local pack = g.history.pack
                Game.start(g)
                expect(g.history.open == nil).is(true)
                for _ = 1, 3 do
                    Game.tick(g, 2)
                    typeWord(g)
                end
                -- Closed: the next launch finds it in the save.
                local h = History.decode(History.encode(g.history)) :: History.History
                expect(h.open == nil).is(true)
                expect(h.rounds).is(1)
                expect(h.boards[pack][1].score).is(g.score)
                expect(h.bestWpm).is(0)
                -- Left for the title.
                History.leaveRound(g.history)
                History.leaveRound(g.history)
                expect(g.history.rounds).is(1)
                expect(History.best(g.history, pack)).is(g.score)
                -- Played to the end, it is not counted again.
                Game.start(g)
                Game.tick(g, 2)
                typeWord(g)
                Game.tick(g, 100)
                expect(g.history.rounds).is(2)
                expect(g.history.open == nil).is(true)
                expect(g.history.bestWpm).is(Game.wpm(g))
            end)
            test.case('counts days in a row', function(expect)
                local h = History.new()
                expect(History.streak(h, 10)).is(0)
                for _, day in { 5, 7, 8, 9 } do
                    History.finishItem(h, 'a', 0, 1, day)
                end
                expect(History.streak(h, 9)).is(3)
                expect(History.streak(h, 10)).is(3)
                expect(History.streak(h, 11)).is(0)
                History.finishItem(h, 'a', 0, 1, 10)
                expect(History.streak(h, 10)).is(4)
            end)
            test.case('comes back whole from its saved text', function(expect)
                local g = played()
                Game.tick(g, 100)
                g.history.muted = true
                local text = History.encode(g.history)
                expect(string.find(text, '\n') == nil).is(true)
                local h = History.decode(text) :: History.History
                expect(h.typed).is(8)
                expect(h.rounds).is(1)
                expect(h.muted).is(true)
                expect(h.calm).is(false)
                for item, was in g.history.items do
                    expect(h.items[item].count).is(was.count)
                    expect(h.items[item].misses).is(was.misses)
                    expect(h.items[item].best).is(was.best)
                end
                local again = Game.new(h)
                expect(again.best).is(g.score)
                local _, at = Game.stageOf(again)
                expect((at :: History.Progress).stage).is(2)
                expect(#(at :: History.Progress).left).is(4)
            end)
            test.case('an unreadable save is refused, a stale one repaired', function(expect)
                expect(History.decode('')).is(nil)
                expect(History.decode('hello')).is(nil)
                local h = History.decode('H1|pack;sample-1,2,0,gone;lost,1,0,x;sample-2,99,0,y|junk|item;')
                expect(h ~= nil).is(true)
                local progress = (h :: History.History).progress
                expect(#progress['sample-1'].left).is(6)
                expect(progress['lost']).is(nil)
                expect(progress['sample-2']).is(nil)
            end)
        end)
        test.group('lobby music', function()
            type Pass = { at: number, volume: number, stopped: boolean, time: (Pass) -> number, stop: (Pass, number?) -> () }
            -- A sound engine whose clock the test moves.
            local function rig(device: boolean): (Sound.Sound, { Pass }, (number, boolean) -> ())
                local now = 100
                local passes: { Pass } = {}
                local sound = Sound.new({
                    time = function()
                        return now
                    end,
                    playAtTime = function(_: any, at: number): any
                        if not device then
                            return nil
                        end
                        local pass: Pass = {
                            at = at, volume = 1, stopped = false,
                            time = function(self)
                                return math.max(0, now - self.at)
                            end,
                            stop = function(self)
                                self.stopped = true
                            end,
                        }
                        table.insert(passes, pass)
                        return pass
                    end,
                })
                local function run(seconds: number, wanted: boolean)
                    for _ = 1, math.floor(seconds * 20 + 0.5) do
                        now += 0.05
                        Sound.music(sound, wanted, 0.5, 0.05)
                    end
                end
                return sound, passes, run
            end
            test.case('loops without a gap and fades in', function(expect)
                local _, passes, run = rig(true)
                run(0.2, true)
                expect(passes[1].volume).is(0)
                run(100, true)
                expect(#passes).is(3)
                expect(math.abs(passes[2].at - passes[1].at - 38.4) < 0.001).is(true)
                expect(math.abs(passes[3].at - passes[2].at - 38.4) < 0.001).is(true)
                expect(passes[1].volume).is(1)
                expect(passes[3].volume).is(1)
            end)
            test.case('stops for a round and for mute, and starts over after', function(expect)
                local sound, passes, run = rig(true)
                run(38, true)
                expect(#passes).is(2)
                run(1, false)
                expect(passes[1].stopped and passes[2].stopped).is(true)
                run(10, false)
                expect(#passes).is(2)
                run(1, true)
                expect(#passes).is(3)
                expect(passes[3].stopped).is(false)
                sound.muted = true
                run(1, true)
                expect(passes[3].stopped).is(true)
                sound.muted = false
                run(1, true)
                expect(#passes).is(4)
            end)
            test.case('does nothing without an audio device', function(expect)
                local _, passes, run = rig(false)
                run(60, true)
                run(1, false)
                expect(#passes).is(0)
            end)
        end)
        test.group('press', function()
            test.case('is ignored before the round starts', function(expect)
                local g = Game.new()
                expect(Game.press(g, 'a')).is('ignored')
                expect(g.misses).is(0)
            end)
            test.case('a hit scores, builds combo and advances', function(expect)
                local g = Game.new()
                Game.start(g)
                expect(Game.press(g, Game.expected(g))).is('hit')
                expect(g.score).is(10)
                expect(g.combo).is(1)
                expect(g.pos).is(2)
            end)
            test.case('a miss resets combo and holds position', function(expect)
                local g = Game.new()
                Game.start(g)
                Game.press(g, Game.expected(g))
                expect(Game.press(g, wrongLetter(g))).is('miss')
                expect(g.combo).is(0)
                expect(g.maxCombo).is(1)
                expect(g.pos).is(2)
            end)
            test.case('the last letter completes the word and refills the queue', function(expect)
                local g = Game.new()
                Game.start(g)
                local nextWord = g.queue[2]
                typeWord(g)
                expect(g.wordsDone).is(1)
                expect(g.queue[1]).is(nextWord)
                expect(#g.queue).is(4)
                expect(g.pos).is(1)
            end)
        end)
        test.group('round', function()
            test.case('ends once when the clock runs out, keeping the best', function(expect)
                local g = Game.new()
                Game.start(g)
                typeWord(g)
                local score = g.score
                expect(Game.tick(g, 59)).is(false)
                expect(Game.tick(g, 2)).is(true)
                expect(Game.tick(g, 0.1)).is(false)
                expect(g.phase).is('over')
                expect(g.best).is(score)
            end)
            test.case('cannot restart until the lock passes', function(expect)
                local g = Game.new()
                Game.start(g)
                Game.tick(g, 61)
                expect(Game.canStart(g)).is(false)
                Game.tick(g, 1)
                expect(Game.canStart(g)).is(true)
                Game.start(g)
                expect(g.score).is(0)
                expect(g.timeLeft).is(60)
            end)
        end)
        test.group('stats', function()
            test.case('multiplier steps every ten and caps at eight', function(expect)
                expect(Game.multiplier(9)).is(1)
                expect(Game.multiplier(10)).is(2)
                expect(Game.multiplier(500)).is(8)
            end)
            test.case('wpm and accuracy', function(expect)
                local g = Game.new()
                expect(Game.wpm(g)).is(0)
                expect(Game.accuracy(g)).is(100)
                g.hits = 300
                g.misses = 100
                g.elapsed = 60
                expect(Game.wpm(g)).is(60)
                expect(Game.accuracy(g)).is(75)
                expect(Game.rank(g)).is('C')
            end)
            test.case('one miss in a long round is not 100%', function(expect)
                local g = Game.new()
                g.hits = 299
                g.misses = 1
                expect(Game.accuracy(g)).is(99)
            end)
        end)
    end
end
