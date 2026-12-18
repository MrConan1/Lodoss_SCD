# ASM changes: MSTART.BIN, SSTART.BIN, 1216.FNT

## Why the resident programs change

The Japanese game prints dialogue as 12×16 Shift-JIS characters, two bytes each, at fixed
positions. English needs one byte per character, a variable-width font, word wrap, and a
dictionary to keep the text small, so the printer was rewritten:

- The main CPU (`MSTART.BIN`) sends the text one byte at a time to the sub CPU.
- The sub CPU draws it into tile columns, using the glyph widths of
  `Translation\font\rpg_dialogue.bin`.
- The sub CPU returns the columns through Word RAM.

The sub-CPU code is stored in `1216.FNT`, which loads at sub address `$15000`, after the glyphs.
`SSTART.BIN` therefore only needs its command 6 pointed at it.

Elsewhere, code that read Shift-JIS (numbers, names, the status screen, battle messages) now
reads bytes, and the rest of the Japanese in `MSTART.BIN` was translated. That text is listed in
`../MSTART_SSTART_English_Text.md`.

## How they are built

`Tools\vwf_asm_patch.py` builds the three files from the originals in `Original_Files`:

1. It assembles `Tools\asm\sub_vwf.s` (org `$15900`) as the code part of `1216.FNT`. The width
   table is filled from the font. The resulting `1216.FNT` is 96 glyphs × 24 bytes plus this
   code, 4,088 bytes in all.
2. In `SSTART.BIN` it points the `bra.w` of command 6 at `$10082` to `Cmd6` (`$15B90`).
3. It assembles `Tools\asm\main_vwf.s` into `MSTART.BIN`. There are several org blocks, and each
   is checked against the end of the space it replaces.
4. It moves the spell names, which are longer in English, into free space and rewrites every
   pointer to them: 52 pointers for 26 names.
5. It assembles `Tools\asm\status_8x8.s` into `MSTART.BIN` and redirects the status-screen calls.
6. It patches window widths, the status template and the remaining strings in place. Each patch
   checks the original bytes first, so a wrong `MSTART.BIN` makes the build fail.

`Tools\fnt_dictionary.py` then writes `Translation\dictionary.txt` into `1216.FNT` at `0x0970`.

On every build, assembler listings of the three sources are written to
`Build\tmp\asm_listings`, showing address, bytes, and each source line with its comment.

## Files here

| File | Contents |
|---|---|
| `MSTART_commented_diff.txt` | Every changed region of `MSTART.BIN` (53 regions, 2,293 bytes) |
| `SSTART_commented_diff.txt` | The one change in `SSTART.BIN` (2 bytes) |
| `listings\*.txt` | Assembler listings of `main_vwf.s`, `status_8x8.s` and `sub_vwf.s` |

Each region in `MSTART_commented_diff.txt` shows what it is, the original disassembly or bytes,
and the new code from the assembler listing with its comments.

The sources are `Tools\asm\main_vwf.s`, `status_8x8.s` and `sub_vwf.s`. Each starts with a long
header that explains the design, including the main-CPU text format and the main↔sub protocol
of command 6.

These diffs and listings match the current sources. If you change a `.s` file, the up-to-date
listings are in `Build\tmp\asm_listings` after the next build.

## Addresses

- **MSTART.BIN**: file offset = main RAM address − `$FF0000` + `$1AA4`.
- **SSTART.BIN**: loads at sub address `$10000`, so file offset = address − `$10000`.
- **1216.FNT**: file offset = sub address − `$15000`.

## 1216.FNT layout

| File offset | Contents |
|---|---|
| `0x0000`–`0x08FF` | 96 glyphs, ASCII `$20`–`$7F`: 12×16, 1 bit per pixel, 24 bytes each, rows MSB first |
| `0x0900` | `"VWF1"`, then `MAXPX` (216, the line width in pixels) at `0x0904` and `GAP` (1) at `0x0906` |
| `0x0910`–`0x096F` | Width of each glyph in pixels, measured from the font; an empty glyph counts as 3 |
| `0x0970`–`0x0B6F` | Dictionary: 256 × 2 bytes. The entry for code byte b is at `0x0970 + 2b` (two ASCII bytes) |
| `0x0B70` | Nibble table, then the printer: `Cmd6` (`0x0B90`) and its helpers up to `0x0FF8` |

The original `1216.FNT` is the 76,560-byte Shift-JIS 12×16 font. The build does not use it; it
is kept in `Original_Files` for reference only.

## Main-CPU text format

This is what the `.X` text and the MSTART strings contain:

| Byte | Meaning |
|---|---|
| `$00` | End |
| `$01` | `%S` |
| `$02` | `%D` |
| `$03` | `%E` |
| `$04` | `%F` |
| `$0A` | New line |
| `$1F` | Padding (ignored) |
| `$81 $8F` | New line (the separator the script puts between text records) |
| `$20`–`$7F` | ASCII |
| Anything else | A dictionary code (two characters) |

## Testing

The patched MSTART/SSTART code was run in a 68000 emulator with RAM dumps of the game, covering:

- Dialogue and menus
- Battle messages
- The status screen
- The file-select screen

The problems found in play-testing during releases v5–v16 are fixed in these sources; see
`../Changelog.md`.
