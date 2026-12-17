# HOTKEY

A 60-second typing game with 3D metal keys, letters that crack and shatter, and milestones to clear. Built with the [Rive CLI](https://rive.app): the HUD is Rive layouts, the 3D is Luau and WGSL on Rive's GPU canvas.

![A round in play](docs/round.png)

You need macOS, the Rive CLI (made with 1.15.0) and Python 3; building `HOTKEY.app` also needs Xcode's command line tools.

```bash
python3 tools/make_app.py   # build and install HOTKEY.app, or update it
./play          # play from the project, keeping progress on this computer
rive .          # preview while editing: rebuilds on save, keeps nothing
rive . --test   # game-rule tests
rive . --verify # compile check
```

The game opens on a short splash, and ESC out of a round plays it again at twice the pace. Any key skips it; after a round, SPACE goes straight into the next. Music plays on the title and the results, never during a round.

SPACE or ENTER starts, TAB toggles calm mode (no screen shake or flashes), 0 turns sound on or off, ESC returns to the title.
The 3D keys can also be clicked or tapped. LEFT and RIGHT pick a pack on the title; DOWN opens the statistics, then the pack's words.

A pack is a list of words or phrases to type. The one here is Arcade: single words, longer as you go. [`packs.luau`](packs.luau) shows how to add your own.

**Want the vocabulary?** The English collocation, phrasal verb and essential word packs are not in this repository. Get them at [viespeak.app](https://viespeak.app).

A pack can be split into milestones, best at about six items each. Clearing one adds 5 seconds; what is left of one waits for the next round. A round left early, by ESC or by closing the window, still counts on the board, but not for the best WPM.

Rive scripts cannot write files, so `play` starts the game, passes the last save in as the view model's `save` property, and writes each new one the game prints to `save/progress.txt`. Deleting the game folder, or just `save/`, starts afresh. Nothing leaves the computer. Edits made while playing show at the next `./play`.

`HOTKEY.app` goes to `~/Applications` and works the same way, with a save of its own in `~/Library/Application Support/HOTKEY/`. Updating keeps it. Delete the app and install it again, and the game starts from nothing; `--with-save` then starts it from the save of `./play`. It opens as large as the screen allows. The app carries its own Rive engine, which is Rive's and not covered by this project's licence, so build the app for yourself and do not pass it on.

| File | What it holds |
|---|---|
| `scene.rml` | The HUD: Rive layouts, text, view model |
| `main.luau` | Input, game flow, the beams from key to letter, publishing values to the HUD |
| `game.luau` | Rules, scoring, milestones, dealing from a pack (tested in `game_test.luau`) |
| `history.luau` | What is remembered: words typed, misses, best rounds, days played, milestone progress; to and from one line of text |
| `play` | Starts the game and keeps its save (Python 3, macOS or Linux) |
| `tools/make_app.py`, `tools/app/` | Packs the game, the engine and the icon into `HOTKEY.app`; `launcher.m` is its `play`, `make_icon.py` draws the icon |
| `packs.luau` | The packs to play; `.vocabulary/packs.luau`, which git ignores, takes its place in `./play` and `HOTKEY.app` |
| `words.luau` | The Arcade pack: single words in three difficulty pools |
| `letters.luau` | The word or phrase as 3D letters, in one row or two: cracking, shattering, shadows, the next word rising |
| `letterforms.luau` | Letter shapes and their cracks, made by `tools/cut_letters.py` |
| `keyboard.luau` | 3D keyboard, camera, lights and the GPU pass |
| `keys.wgsl` | Shaders for keys, letters and floor |
| `fx.luau`, `palette.luau` | Hit effects and colours |
| `sound.luau`, `sfx/` | Sound effects and the lobby music, synthesised by `tools/make_sfx.py` |

Web and app builds need signed scripts: run `rive login`, then `rive . --publish`.

Colours and type follow VieSpeak's Ink palette: blue for what to press, yellow for a finished word.

## Licence

[MIT](LICENSE), except Baloo 2 in `fonts/`, and the letter shapes cut from it in `letterforms.luau`: those are under the [SIL Open Font License 1.1](fonts/OFL.txt), © 2019 The Baloo 2 Project Authors.

Rive itself is not included; it has its own terms.
