# Documentation

## Working with the build

| Document | What it covers |
|---|---|
| `../README.md` | Quick start, folder layout, what to edit |
| `Build_Process.md` | The eight build steps, every tool, errors and warnings, the dictionary, file sizes on the disc |
| `Translation_Guide.md` | The `.X` text CSVs: columns, codes, layout rules, name spellings, saved games |
| `Graphics_Guide.md` | Map labels (`.SY`), opening credits (`PLAY.TSK`), title screen (`START.BG`) |
| `Movies_and_Subtitles.md` | Subtitle editing and the `.AV` movie format |
| `MSTART_SSTART_English_Text.md` | The fixed English inside the resident programs |
| `ASM Changes/README.md` | How `MSTART.BIN`, `SSTART.BIN` and `1216.FNT` are patched, with commented diffs and listings |
| `Changelog.md` | History of the v2–v16 releases and the build system |

## Research papers (`Research/`)

These reverse-engineering reports were written before the English patch, from the original
Japanese files and RAM dumps. They describe the original game, so they are kept as written.
Where later work proved them wrong or settled an open question, the errata below take
precedence.

| File | Contents |
|---|---|
| `01_X_Overlay_Format_Report.pdf` | The `.X` overlay format: LZSS container, memory map, file layout, text records, script commands, space budget |
| `02_Text_Rendering_White_Paper.pdf` | How dialogue reaches the screen: message buffer, sub-CPU command 6, the 12×16 font and its code table |
| `03_Window_Frame_Addendum.pdf` | Window frames, and the second text path (8×8 byte strings, `Print8x8_ByteString`) |
| `04_Menu_Text_Report.pdf` | Where the menu and status text comes from: script name records, the name pool, `MSTART.BIN` strings |
| `05_Byte_String_Text_Screens_Update.pdf` | The remaining 8×8 text routines (status panel, TRAP #15 function `$38`), listing Part 6 |
| `dialog_text_print_routines.asm` | Annotated disassembly of the original text routines (Parts 1–6), referenced by the papers |
| `X_text_inventory.csv` | Every text record in the original `.X` files |
| `MSTART_byte_strings.csv` | The byte strings found in the original `MSTART.BIN` |
| `halfwidth_name_records.csv` | The half-width katakana name records in the scene scripts |
| `Lodoss_function_names.csv`, `LodossNames.java` | Routine names and descriptions for `cpu0.bin` (MSTART, `.X` common code, SSTART), and the Ghidra script that applies them without changing any bytes |

Paper 05 was split out of the former combined `Lodoss_Reverse_Engineering_Reports.pdf`. The
first 33 pages of that file were just papers 01–04 again, so it was removed.

## Errata to the research papers

**01 X Overlay Format Report**

- **§3, memory map**: `0x200000`–`0x200FFF` is not an unknown loader area. It is the start of
  Word RAM. The `.SY` map labels load there, up to 4 KB, which is why a `.SY` must stay under
  4,096 bytes. The sub CPU also returns the dialogue printer's drawn tiles there.
- **§9 and §2**: the recommended approach, half-width English in the original two-byte printer
  with literal-only recompression, was not used. The game now has a variable-width printer
  (`ASM Changes/README.md`). `Tools/lzss.py` compresses with the same parse as the game's own
  compressor, so rebuilt files are no bigger than necessary.
- **§10**:
  - The script VM *is* in the overlay: the interpreter loop is in the common code at `$201010`.
    Script commands are therefore readable; for example `0201` is a jump, `0026 n` a text record,
    and `011D … 0E88` sets the window width.
  - Half-width ASCII does not render through the original dialogue printer (see 02 §8–9),
    which is why the printer was replaced.
  - The window width and line limits are worked out by `Tools/x_text_layout.py` from the script
    (`Translation_Guide.md`).
  - A decompressed overlay may be up to `0x8800` bytes.

**02 Text Rendering White Paper**

- **§11**: the 3,192-entry code table at sub `$132A2` is in `SSTART.BIN`, at file offset
  `0x32A2` (SSTART loads at `$10000`). The patched game no longer uses it.
- **§10**: the options for English text are superseded by the variable-width printer.

**03 Window Frame Addendum**

- The window widths (1 + 28 + 2 = 31 cells and so on) fit a **32-cell** screen, not a 40-cell
  one. The game runs in H32 mode (256 pixels wide) with 64×32 planes, and the window plane is at
  VRAM `$1800`.
- The addendum says TRAP #15 function `$38` (`$FF5586`) was not covered. It is a separate
  routine, documented in paper 05.

**04 Menu Text Report and 05 Byte-String Update**

- **`MSTART.BIN` load address**: it is confirmed. `MSTART.BIN` holds the main RAM image from
  `$FF0000`, behind a header of `$1AA4` bytes, so a string at address A is at file offset
  **A − `$FF0000` + `$1AA4`**, not A − `$FF0000`.
- **Free space**: it is known. It is the space of routines and tables the English patch no
  longer needs; see `ASM Changes/MSTART_commented_diff.txt`.
- **8×8 status screen**: it is now English. Names are copied byte for byte from the pool, lower
  case prints as capitals, and the Shift-JIS → half-width conversion table is no longer used
  (`MSTART_SSTART_English_Text.md`).
