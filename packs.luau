-- The packs to play, in the order they come up on the title.
--
-- A pack of your own goes above Arcade. Only letters and spaces: the keyboard
-- has no other keys.
--
--     {
--         id = 'kitchen',
--         title = 'Kitchen',
--         about = 'things within reach of the stove',
--         stages = {
--             { title = 'Drawer', items = { 'fork', 'spoon', 'bread knife' } },
--             { title = 'Shelf', items = { 'bowl', 'frying pan' } },
--         },
--     },
--
-- A .vocabulary/packs.luau, which git ignores, takes this file's place in
-- ./play and in HOTKEY.app.
local words = require('words')

export type Stage = { title: string, items: { string } }
export type Pack = {
    id: string,
    title: string,
    about: string,
    -- Milestones, in order. Each is dealt like cards, so nothing comes twice.
    stages: { Stage }?,
    -- Or three pools, easy to hard, for a round that ramps up.
    tiers: { { string } }?,
}

local packs: { Pack } = {
    {
        id = 'arcade',
        title = 'Arcade',
        about = 'single words, longer as you go',
        tiers = words,
    },
}

return packs
