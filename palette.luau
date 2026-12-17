-- VieSpeak's colours on its Ink canvas. Blue is what to press and what you hit,
-- yellow is kept for finishing a word and for combos, red only for a miss.
local M = {}

M.hits = {
    Color.rgb(42, 125, 255),
    Color.rgb(0, 107, 255),
    Color.rgb(0, 153, 255),
    Color.rgb(92, 151, 255),
    Color.rgb(0, 153, 255),
    Color.rgb(255, 214, 10),
}
-- Index of Spotlight Yellow above.
M.CHEER = 6
M.target = Color.rgb(92, 151, 255)
M.miss = Color.rgb(255, 92, 92)
M.ink = Color.rgb(10, 14, 39)
M.white = Color.rgb(255, 255, 255)

-- A key's column picks its blue.
function M.forColumn(x: number): number
    return math.clamp(math.floor((x + 5) / 2) + 1, 1, 5)
end

return M
