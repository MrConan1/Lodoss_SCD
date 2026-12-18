# Record of Lodoss War (Sega CD) — English Translation Build

This folder rebuilds every patched file of the English translation from the original Japanese
files and the editable translation sources. Edit the files in `Translation`, then run the build:
double-click `build_lodoss_patches.bat` on Windows, or run `./build_lodoss_patches.sh` on a Mac.
The updated game files appear in `Build\Patch_Out`.

The build only creates files. Putting them on a disc image is done separately with your own tools.

## Quick start

1. Make sure `Original_Files` holds the original Japanese files listed in
   [`Original_Files\README.md`](Original_Files/README.md) (names, sizes and MD5 checksums).
2. Install **Python 3.8 or later** from [python.org](https://www.python.org).
3. Once, install the two packages that the map-label, movie, credit and title-screen steps use:
   - Windows (command prompt): `py -m pip install numpy pillow`
   - Mac (Terminal): `python3 -m pip install numpy pillow`
4. Run the build:
   - **Windows**: double-click **`build_lodoss_patches.bat`**.
   - **Mac** (Untested): in Terminal, `cd` to this folder and run **`./build_lodoss_patches.sh`**. If it says
     "permission denied", run `chmod +x build_lodoss_patches.sh` once first.
5. Collect the results from **`Build\Patch_Out`**. Warnings, if any, are in `Build\build_log.txt`.

Both scripts run the same build (`Tools/build_all.py`) and produce the same files.

**Mac notes**: Python from python.org works as is. Homebrew's Python refuses a plain `pip install`
("externally-managed-environment"); use `python3 -m pip install --user numpy pillow`, or a virtual
environment: `python3 -m venv .venv && source .venv/bin/activate && pip install numpy pillow`, then
run the script from that same Terminal. The `python3` that comes with Apple's Command Line Tools
also works if it is 3.8 or later.

The first build takes about 20–30 seconds. Later builds are faster, because compressed files and subtitled
movies are cached and only redone when their sources change.

Options (run from a command prompt or Terminal in this folder; on a Mac use `./build_lodoss_patches.sh`):

| Command | Effect |
|---|---|
| `build_lodoss_patches.bat --clean` | Deletes `Build\tmp` (including the caches) first |
| `build_lodoss_patches.bat --new-dictionary` | Picks a new text-compression dictionary from the current text, then builds |

## What gets built

| Output | Contents | Built from |
|---|---|---|
| 121 `.X` files | All dialogue, menus and names (scene/script overlays) | `Translation\X\*.csv` |
| 57 `.SY` files | Map location labels | `Translation\SY\*.bmp` |
| `MSTART.BIN`, `SSTART.BIN` | Main- and sub-CPU programs: variable-width text printer, status screen, battle and file-select text | `Tools\asm\*.s` |
| `1216.FNT` | Dialogue font, sub-CPU printer code and the text dictionary | `Translation\font\rpg_dialogue.bin`, `Translation\dictionary.txt` |
| 14 `.AV` files | FMV movies with English subtitles burned in | `Translation\AV_Subtitles\*.srt` |
| `PLAY.TSK` | Opening program with the five English credit screens | `Translation\Credits\*.bmp` |
| `START.BG` | Title screen with the team name and version string | `Translation\Title_Screen\bg_text.txt` |

## Folder layout

```
build_lodoss_patches.bat   double-click to build (Windows)
build_lodoss_patches.sh    run to build (macOS / Linux, zsh)
README.md                  this file
Original_Files\            the untouched Japanese files (never modified); README.md there lists them
    X\  SY\  AV\           .X overlays, .SY map labels, .AV movies
    MSTART.BIN  SSTART.BIN  1216.FNT  PLAY.TSK  START.BG
Translation\               everything meant to be edited
    X\                     one CSV per .X file: the English text
    font\                  rpg_dialogue.bin, the 12x16 variable-width dialogue font
    SY\                    English map labels as editable bitmaps + label_names.csv
    AV_Subtitles\          one .srt per movie
    Credits\               five 256x224 credit-screen bitmaps
    Title_Screen\          bg_text.txt, the text added to the title screen
    dictionary.txt         text-compression dictionary
Tools\                     the build scripts (Python) and the 68000 assembly sources
Build\
    Patch_Out\             the results
    tmp\                   working files, caches, previews, assembler listings
    build_log.txt          log of the last build
Docs\                      guides, the commented assembly changes, Research\ (white papers)
```

## Editing

**Dialogue and menus**: `Translation\X\NNN.X.csv`. Change only the `new_text` column. Write whole
sentences; the build wraps them to each window's width and height. `{n}` forces a line break. A message
spanning several records goes entirely in its `message` row, and the `message_cont` rows stay empty.
Text that every `.X` shares (rows with region `common` or `code`) appears in every CSV, so change it in
all of them. Details, conventions and name spellings: `Docs\Translation_Guide.md`.

**Movie subtitles**: `Translation\AV_Subtitles\Vn.srt`, standard SRT files. Times count from the
movie's first picture. `Tools\av_preview.py` makes an MP4 to check the timing (needs ffmpeg).

**Credit screens**: `Translation\Credits\*.bmp`, 16-colour indexed 256x224 bitmaps. Use index 15 for
white text and index 0 for black. Each screen can have at most 256 different 8x8 tiles.
See `Docs\Graphics_Guide.md`.

**Title screen version string**: `Translation\Title_Screen\bg_text.txt` (text, colour, size,
position). A preview is written to `Build\tmp\START_preview.png`. See `Docs\Graphics_Guide.md`.

**Map labels**: `Translation\SY\NAME.bmp`, one 256x128 16-colour bitmap per label. The top half is
the normal label and the bottom half the highlighted one (the label shown when the cursor is on it).
The label's map position is pixel (96, 16) of each half. Magenta is transparent. The build turns
each bitmap back into sprites: the icon (castle, cave and so on) keeps its original place, and
everything else is cut into 32x16 sprites. Each frame can have at most 15 sprites. To redraw the
text of all labels from `Translation\SY\label_names.csv`, run `Tools\sy_make_labels.py`, which
overwrites the bitmaps (see its header).

> **Keep the label colours.** When you edit a `.bmp` in `Translation\SY`, draw only with the
> colours already in the image's palette and save it as an indexed (16- or 256-colour) bitmap.
> Each label uses the Sega CD / Genesis palette of its original file: the build reads every pixel
> as one of those 16 palette entries and never changes the palette. A new or slightly different
> colour has no entry, so the build stops with an error. If the palette inside the bitmap is
> edited or reordered, the build ignores it (with a warning) and the label won't look like the
> picture. All labels on a map screen share one palette line (the last label loaded sets it), so
> the label's own entries are the only safe colours. In GIMP, keep *Image > Mode > Indexed* and don't
> convert to RGB. Paint programs that save 24-bit images are accepted only if every pixel still
> exactly matches a palette colour.

**Font**: replace `Translation\font\rpg_dialogue.bin` with another 96-glyph 12x16 1bpp font. Glyph
widths are measured automatically, and the text layout follows the new widths.

The English inside `MSTART.BIN` and `SSTART.BIN` (status screen, battle messages, file select) is
fixed in the assembly patch and not meant to be edited. It is listed in
`Docs\MSTART_SSTART_English_Text.md`.

## When something goes wrong

- **`BUILD FAILED`**: the `ERROR` line names the file and the CSV line. Typical causes are text in a
  `message_cont` row, a menu row with the wrong number of `{n}`-separated entries, or an overlay
  running out of space.
- **Warnings**: the build still finishes. Common ones are a line too wide or too many lines for its
  window, or a shop or place title overlapping the window below it. Fix the text and build again.
- **"needs two Python packages"**: run `py -m pip install numpy pillow` (Windows) or
  `python3 -m pip install numpy pillow` (Mac).

## Documentation

Start with `Docs\README.md`, which indexes everything:

| File | About |
|---|---|
| `Docs\Build_Process.md` | The build steps, every tool, errors and warnings, the dictionary, file sizes on the disc |
| `Docs\Translation_Guide.md` | The CSV columns, codes, layout rules and translation conventions |
| `Docs\Graphics_Guide.md` | Map labels, credit screens and the title screen: formats and limits |
| `Docs\Movies_and_Subtitles.md` | Editing the subtitles and the .AV movie format |
| `Docs\MSTART_SSTART_English_Text.md` | The fixed English in the resident programs |
| `Docs\ASM Changes\` | How MSTART.BIN, SSTART.BIN and 1216.FNT are patched: commented diffs, listings |
| `Docs\Changelog.md` | History of the v2–v16 releases |
| `Docs\Research\` | The reverse-engineering white papers and their data files (with errata in `Docs\README.md`) |

## Credits and licenses

The subtitle font `Tools\fonts\Inter-Bold.otf` (Inter, The Inter Project Authors) is under the SIL Open
Font License 1.1; see `Tools\fonts\Inter_OFL_LICENSE.txt`. The original game files belong to their
rights holders and are included only to build the patch.
