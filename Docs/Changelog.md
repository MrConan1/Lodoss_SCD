# Changelog

These are the earlier releases, Lodoss_English_v2 … v16, condensed. Those packages shipped
ready-made files plus C tools (`xtext`, `dictfnt`, `xcomp`). The build system replaced them and
reproduces v16 exactly, so their install and rebuild instructions no longer apply. Technical
details that are still current have moved to the other documents in this folder.

## Build system (December 2026)

- One double-click build (`build_lodoss_patches.bat`, or `.sh` on a Mac) makes every patched file
  from `Original_Files` and the editable `Translation` folder.
- The C tools were rewritten in Python with the same output:
  - `xtext` became `x_text_layout.py` and `x_text_insert.py`.
  - `dictfnt` became `fnt_dictionary.py`.
  - `xcomp` became `lzss.py`.
- Map labels are now editable bitmaps instead of decompressed `.SY` files.
- Added to the build:
  - Movie subtitles: 14 `.AV` files, burned in from `.srt`.
  - The English opening credits in `PLAY.TSK`.
  - The title-screen version text in `START.BG`.

## v16: file-select title

- **Problem**: the title window shows "Checking files..." and then "Select a file." in the same
  tiles. The shorter second title left "...les..." on screen ("Select a file:s...").
- **Fix**: "Select a file." is padded with 5 spaces.
- **Also**: "The data is damaged." ran past VRAM `$1800` into the window plane, so it is now
  "Data is damaged.".
- Only `MSTART.BIN` changed.

## v15: shop sell prompt

The forced line break before "gold." in "%S is worth %D gold." was removed. The message now uses
the printer's own wrap at 216 px, so "gold." moves to line 2 only with the longest names and a
3–4 digit price. This is the `autowrap` column in the CSVs.

## v14: map labels in English

57 of the 61 `.SY` files had Japanese text. START, CONTINUE, PUSH and COPY were already in
English. The icons were kept. The text was redrawn in a small 1-px font with the original drop
shadow and highlight colours, centred where the Japanese was.

## v13: status-screen item list

- **Problem**: a 13-character item name in the right column overwrote the line's terminator.
- **Fix**: both columns now take 12 characters, and long names are shortened for this list only
  (Lthr Armor, Res. Ring+n, Spd. Boots+n, Swd, no space before + or −).

## v11–v12: menu choices

- The shops' buy confirmation, the save prompt and the inn now offer **Decline**.
- The shop sell prompt offers **Keep**.
- These replaced "Never mind" (v7–v8) and "Leave".

## v10: shop titles

- A shop title is printed at VRAM `$D800`, and the item list starts at `$DA00`, so the title has
  8 cells (64 px).
- With the new font "Arms Shop" needs 9 cells, so the shop is now **Armory**.
- The sell prompt was rearranged so it cannot overflow with the longest item name.
- The layout checks these title budgets from now on.

## v9: new dialogue font

- `rpg_dialogue.bin` replaced the first VWF font. It is about 9% wider, so the whole script was
  laid out again:
  - 97 lines were tightened, for example "Flee battle".
  - Several windows were widened instead of shortening names: Buy/Sell, shop lists, the travel
    menu and three menus in `008.X`.
- The party-member menu is 10 tiles wide (was 9) so it fits "Woodchuck".
- The `%S` width became the widest name-pool string ("Broad Sword+2", 102 px).

## v8: "Leave"

The save prompt and the inn changed from "Never mind" to "Leave". `004.X` returned to its
original 7 sectors.

## v7: "Keep"

The shop sell prompt changed from "Never mind" to "Keep".

## v6: shop title

"Weapon Shop" overflowed its 8 cells, so it became "Arms Shop" (later "Armory", see v10).

## v5: two fixes in MSTART.BIN

- **Hang after "Fight"**: the first of the battle dispatcher's two damage cases (`$FF23A2`)
  still called the old routine, whose address now held text. It now calls `B_Damage`.
- **Leftover menu columns**: the Fight/Wait menu was widened to 5 tiles, but its clear
  (`$FF06D4`) still erased 3.

## v4: the rest of the Japanese in MSTART.BIN

Translated the battle command menus, the potion menu, the magic-school names, the file-select
labels and the "Unused" save marker. See `MSTART_SSTART_English_Text.md`.

## v3: status screen

- **Problem**: the status screen, HUD, party list and list menus print 8×8 system-font tiles
  from the name pool. They converted names from Shift-JIS katakana, so English names came out
  blank.
- **Fix** (`status_8x8.s`):
  - Names are copied byte for byte.
  - Lower case prints as capitals.
  - The fields are widened.
  - The template labels are in English.
- **Name pool**: the 103 pool records in `STARTUP.X` are stored uncompressed, because the
  8×8 path has no dictionary.

## v2: full English script with the variable-width printer

- **Printer**: the main CPU sends bytes; the sub CPU draws the 12×16 variable-width font. It
  includes word wrap and a 152-entry two-character dictionary in `1216.FNT`, which makes the
  text 42.6% smaller.
- **Translation**: a full retranslation, with nothing cut for space. Every message was laid out
  with the real glyph widths against the window the script opens for it.
- **Window change**: the `002.X` Taba "talk to" menu was widened from 3 to 7 tiles.
