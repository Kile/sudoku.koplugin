# Sudoku for KOReader

A Sudoku game for [KOReader](https://github.com/koreader/koreader), made for e-ink.

Open it from **Tools → Sudoku**. Made for the Kindle Colorsoft; it also works in black and white,
in night mode and on other screen sizes. Everything runs offline.

| | | |
|---|---|---|
| ![Home screen with the four daily puzzles and the streak](docs/home.png) | ![A game with notes](docs/game.png) | ![Choosing a hint](docs/hints.png) |
| ![A hint: you can place a 9 now](docs/hint.png) | ![Perfect: the finished board in colour](docs/perfect.png) | ![Statistics](docs/stats.png) |

## What's in it

- **Four daily puzzles** (Easy, Medium, Hard, Extreme), plus free play with as many as you like.
  Every puzzle has one solution and never needs guessing.
- **Streak**: solve at least one puzzle a day, daily or free play. A daily finished before 3 am
  still counts for the evening before.
- **Lives**: 3, 5 or 10 per puzzle, set on the home screen. A wrong number costs one and turns red at once.
- **Hints**, chosen in the game:
  - *Which number?* names a number you can place now, but not where (1 life).
  - *Which cell?* points at a cell you can solve now and says why, but not the number (1 life).
  - Take both and they describe the same move, for 2 lives. A hint never takes your last life.
  - *Check my notes* marks notes whose number is already in the same row, column or box. It costs no
    life, and it never looks at the solution, so it can't be used to test a guess.
- **Notes**: tap *Notes* to switch, or hold a number to do the other thing just once. Placing a number
  clears the notes it rules out.
- **Perfect** means solved at the first try with no lost life and no notes check.
- **Statistics**: fastest times by difficulty and slips (a slip is a lost life or a notes check, so games
  with more lives compare fairly), averages, best streak, and the last 26 weeks. Only the first try at a
  puzzle counts for records.
- Games are saved when you leave, and the clock stops while the Kindle sleeps.

## Install

Copy this folder to KOReader's `plugins/` directory as `sudoku.koplugin` and restart KOReader.
On a Kindle that's `koreader/plugins/sudoku.koplugin/`.

It also registers an **Open Sudoku** action, so it can go on a gesture, or on a home-screen
tile with an app-shortcut plugin (`plugin = "sudoku"`).

## Development

- `luajit spec/run.lua` runs the tests (puzzles, rules, streak, records).
- `luajit tools/generate_puzzles.lua > sudoku_puzzles.lua` makes a new set of puzzles.
- `tools/simulator/run.sh` runs the plugin in the real KOReader in your browser (needs Docker) and
  reloads it whenever a file changes.
- Progress is stored in `koreader/settings/sudoku.lua`.

## License

MIT, see [LICENSE](LICENSE).
