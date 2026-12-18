# Build process

How to run the build is in `README.md` at the top of the project. This document covers what
each step does, the tools behind it, and the errors and warnings you may see.

## Options

| Command | Effect |
|---|---|
| `build_lodoss_patches.bat` / `./build_lodoss_patches.sh` | Normal build |
| `… --clean` | Empties `Build\tmp` first, including the compression and movie caches |
| `… --new-dictionary` | Chooses a new dictionary for the `.X` text before building (see below) |

Everything the build prints, with every warning, also goes to `Build\build_log.txt`.

A full build takes about 20 s on two CPU cores. A rebuild after editing a few files takes
seconds, because unchanged `.X`/`.SY` compressions and movies come from the caches in `Build\tmp`.

## The eight steps

| Step | Input | Tool | Output in `Build\Patch_Out` |
|---|---|---|---|
| 1 | `MSTART.BIN`, `SSTART.BIN`, `Translation\font\rpg_dialogue.bin`, `Tools\asm\*.s` | `vwf_asm_patch.py`, `asm68k.py` | `MSTART.BIN`, `SSTART.BIN`, `1216.FNT` (without the dictionary) |
| 2 | `Original_Files\X\*.X` | `lzss.py` | Decompressed originals in `Build\tmp\X_original_dec`, kept between builds |
| 3 | `Translation\X\*.csv` | `x_text_layout.py`, then `fnt_dictionary.py` | Laid-out CSVs in `Build\tmp\X_layout`; the dictionary goes into `1216.FNT` |
| 4 | Laid-out CSVs, `dictionary.txt` | `x_text_insert.py`, `lzss.py` | 121 `.X` files |
| 5 | `Translation\SY\*.bmp`, `Original_Files\SY` | `sy_bmp.py`, `lzss.py` | 57 `.SY` files |
| 6 | `Translation\AV_Subtitles\*.srt`, `Original_Files\AV` | `av_subtitle_burn.py` | 14 `.AV` files |
| 7 | `Translation\Credits\*.bmp`, `PLAY.TSK` | `bmp2play.py` | `PLAY.TSK` |
| 8 | `Translation\Title_Screen\bg_text.txt`, `START.BG` | `bg_text.py` | `START.BG`, plus `Build\tmp\START_preview.png` |

What each step does:

1. **Resident programs.** `vwf_asm_patch.py` assembles the printer and patches the original
   programs. The English inside `MSTART.BIN` is part of this patch and is not meant to be edited
   (see `MSTART_SSTART_English_Text.md` and `ASM Changes\README.md`). Listings go to
   `Build\tmp\asm_listings`.
2. **Decompress the `.X` originals** (stored in `Build\tmp\X_original_dec`).
3. **Lay out the text** of every CSV. `x_text_layout.py` wraps messages to their window, pads
   and centres menu entries, and adds the window-width patches, including the party-menu
   widening. The rules are in `Translation_Guide.md`.
4. **Insert and compress.** `x_text_insert.py` writes the text into each decompressed overlay
   without moving any script command:
   - Text that still fits is rewritten in place.
   - Text that grows fills its old space, continues in free space through script jumps (`0201`)
     and jumps back.
   - Engine strings that grow are moved, and every `LEA` that points at them is rewritten.

   Each changed record is then walked the way the game's script interpreter reads it, and
   compared with the CSV. `lzss.py` compresses the result, using the same parse as the game's
   own compressor. Results are cached in `Build\tmp\lzss_cache`, so an unchanged file is not
   compressed again.
5. **Map labels.** Each bitmap becomes the label sprites of its `.SY` file. The icon, palette
   and frame count are kept from the original. The format is in `Graphics_Guide.md`.
6. **Movie subtitles.** Each `.srt` is burned into its movie (see `Movies_and_Subtitles.md`).
   Results are cached in `Build\tmp\av_cache`; a movie is redone only when its `.srt` changes.
7. **Opening credits.** `bmp2play.py` puts the five screens into `PLAY.TSK`, then decodes each
   screen back from the new file and compares it with its bitmap.
8. **Title screen.** `bg_text.py` draws the version text onto `START.BG` and writes a preview.

Steps 1–4 use only the Python standard library. Steps 5–8 need **numpy** and **Pillow**, and
the build checks for them before it starts.

## Errors and warnings

An **error** stops the build with exit code 1 and "BUILD FAILED", naming the file and the CSV
line. Errors include:

- A missing original file
- A CSV whose `check` or `type` does not match its original file
- A `message_cont` row with text
- A menu row with the wrong number of entries
- An overlay that runs out of space (`0x8800` bytes)
- A label bitmap with more than 15 sprite pieces in one frame, or a `.SY` over 4096 bytes
- A missing credit bitmap
- A failure in `bmp2play.py` or `bg_text.py`

A **warning** does not stop it; the text is built anyway.

| Warning | Meaning |
|---|---|
| line too wide / N lines, the window has M | The text does not fit its window |
| title needs N cells | A shop or place title would overwrite the window below it |
| name longer than 11 characters | The game copies at most 11 characters |
| pool name too long for the status screen | Party names may have 9 characters, item names 13 |
| pool string N is now … | The status screen's abbreviation table (`status_8x8.s`) was made for a different item name |

## The dictionary

The printer expands each dictionary byte into two characters. The `.X` text is compressed with
the 152 entries of `Translation\dictionary.txt`, which makes it about 42% smaller. Any English
text can be encoded with the current table, so it normally stays as it is. After large rewrites,
`--new-dictionary` picks a new table from the laid-out text and writes it to `dictionary.txt`.
The old one is kept as `Build\tmp\dictionary_previous.txt`.

Every `.X` file and `1216.FNT` must come from the same dictionary, and the build always writes
them together. The effect on saved games is in `Translation_Guide.md`.

## Tools

| Tool | Purpose |
|---|---|
| `build_all.py` | Runs the eight steps; called by the `.bat` and `.sh` files |
| `lzss.py` | LZSS for `.X`, `.SY`, `.BG` and `.TSK` (decompress / compress) |
| `x_text_layout.py` | Fits one CSV into the game's windows |
| `x_text_insert.py` | Writes laid-out text into a decompressed `.X` |
| `x_dictionary_build.py` | Picks a new `dictionary.txt` (`--new-dictionary` only) |
| `fnt_dictionary.py` | Writes `dictionary.txt` into `1216.FNT` at `0x0970` |
| `vwf_asm_patch.py`, `asm68k.py` | Assemble `Tools\asm\*.s` and patch `MSTART.BIN`, `SSTART.BIN`, `1216.FNT` |
| `asm\main_vwf.s` | Main-CPU printer, battle messages and file-select strings |
| `asm\sub_vwf.s` | Sub-CPU variable-width renderer (stored in `1216.FNT`) |
| `asm\status_8x8.s` | 8x8 status-screen text: name pool and item abbreviations |
| `sy_bmp.py` | Label bitmaps → `.SY` (`from-bmp`), and `.SY` → bitmap (`to-bmp`) |
| `sy_make_labels.py` | Optional: redraws `Translation\SY\*.bmp` from `label_names.csv`, using `sy_format.py` and `sy_label_font.py` |
| `av_subtitle_burn.py` | Burns an `.srt` into an `.AV` movie; uses `fonts\Inter-Bold.otf` (SIL Open Font License) |
| `av_preview.py` | Optional: decodes an `.AV` to MP4 (needs ffmpeg) |
| `av_transcribe.py` | Optional: Whisper transcription of a movie's Japanese speech to a draft `.srt` |
| `bmp2play.py` | Credit bitmaps → `PLAY.TSK` |
| `bg_text.py` | Title-screen text → `START.BG` |

The optional tools are not run by the build.

## Output size and the disc

The build writes files only; putting them on the disc is up to you. Some files keep their exact
original size: `MSTART.BIN`, `SSTART.BIN`, the movies and `PLAY.TSK`, which is padded to its
old length. Every other file changes size:

- `.X` files grow or shrink; the largest is now about 14.4 KB (8 sectors of 2,048 bytes).
- Each `.SY` stays within one sector.
- `1216.FNT` shrinks from 76,560 to 4,088 bytes.

With the current text, three files need more sectors than the originals:

| File | Sectors before | Sectors now |
|---|---|---|
| `001.X` | 7 | 8 |
| `244.X` | 6 | 7 |
| `START.BG` | 6 | 7 |

The game reads each file's size from a table (sub-CPU `$8828`), so build the disc image with a
tool that writes new sizes, or update that table, whenever a file needs more sectors. A quick
check is to compare the file sizes in `Build\Patch_Out` with `Original_Files` after editing.

## Verification

When the build system was set up, building the unedited `Translation` folder reproduced the
earlier releases byte for byte:

- `.X`, `.SY`, `MSTART.BIN`, `SSTART.BIN` and `1216.FNT` matched release v16.
- The 14 movies matched the subtitled set.
- `PLAY.TSK` and `START.BG` matched direct runs of `bmp2play.py` and `bg_text.py`.

The build does not repeat this comparison, because the outputs change as soon as the
translation is edited. Every `.SY` bitmap also converts back to its `.SY` exactly
(`sy_bmp.py to-bmp` / `from-bmp`).
