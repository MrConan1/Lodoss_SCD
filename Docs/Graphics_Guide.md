# Graphics guide: map labels, credit screens, title screen

`README.md` covers the basic editing of each item. This guide adds the file formats and limits.
All three need Python with numpy and Pillow.

## Map labels (`Translation\SY\*.bmp` → `.SY`)

The 57 `.SY` files are the place-name labels on the world and town maps. Each one is a
compressed sprite set with 16 animation frames, or 2 for the town labels. Even frames hold the
normal label and odd frames the highlighted one, shown when the cursor is on the label. Each set
also has a 16-colour palette, and many have an icon (castle, cave …) next to the name.

### The bitmap

| Property | Value |
|---|---|
| Size | 256×128, 16-colour indexed |
| Top half (rows 0–63) | Normal label |
| Bottom half (rows 64–127) | Highlighted label |
| Anchor | Pixel (96, 16) of each half is the map position the game places the label at |
| Index 0 | Transparent, shown as magenta |
| Indexes 1–14 | The label's own palette, in the game's order |
| Index 15 | Light grey: the map always shows colour 15 as `$CCC` |

**Use only the colours already in the bitmap's palette.** All labels on one map screen share a
palette line, and the label loaded last sets it, so the label's own entries are the only safe
colours. A pixel in any other colour stops the build. A changed or reordered palette inside the
bitmap is ignored, with a warning.

### How the build converts it (`sy_bmp.py from-bmp`)

- The header, palette and frame count come from the original `.SY` in `Original_Files\SY`.
- The icon pieces of the original keep their size and position; their pixels come from the
  bitmap's normal half.
- Every other non-transparent pixel is text. Its bounding box is covered with 32×16 sprites, row
  by row, with a 16×16 sprite at the end of a row when 16 pixels or fewer are left.

Limits, checked by the build:

- At most 15 sprites per frame
- Sprite x from −128 to 127
- The decompressed file under 4,096 bytes, because it loads at `$200000` and the overlay starts
  at `$201000`

`sy_bmp.py to-bmp` converts a `.SY` back to a bitmap. The round trip is exact for all 57 files.

### Redrawing the text

`Translation\SY\label_names.csv` lists each file's Japanese label and its English name. To
change a name:

1. Edit `english_label` in the CSV.
2. Run `py Tools\sy_make_labels.py Original_Files\SY Translation\SY\label_names.csv Translation\SY`.
3. Build.

The tool redraws every listed bitmap from scratch, so hand edits to those bitmaps are lost. To
keep them, write to another folder and copy over only the labels you want.

How it draws:

- Font: a small 1-px-stroke variable-width font (`sy_label_font.py`) with a 1-px drop shadow.
- Characters: `A–Z a–z ' & . -` and space.
- Placement: centred on the original text's centre, on its baseline.
- Colours: the original ink, shadow and highlight colours.

## Opening credits (`Translation\Credits\*.bmp` → `PLAY.TSK`)

There are five screens, each a 256×224 16-colour indexed BMP:

1. `credits1_original_work.bmp`
2. `credits2_cast1.bmp`
3. `credits3_cast2.bmp`
4. `credits4_theme_songs.bmp`
5. `credits5_copyright.bmp`

Use **index 15 for white text and index 0 for black**. Indexes 1–14 are greys in the bitmap but
show the game's own palette colours on screen. An RGB bitmap also works; its bright pixels become
white.

Limits:

- At most 256 different 8×8 tiles per screen. The game always copies 256 tiles to VRAM `$3020`.
- All five screens must compress into 8,160 bytes together. The current English set leaves about
  2,600 bytes free, and even the original Japanese screens fit.

Build step 7 runs `bmp2play.py`, which also decodes each screen back from the new file and
compares it with its bitmap. To run it by hand:

```
py Tools\bmp2play.py Original_Files\PLAY.TSK PLAY_new.TSK Translation\Credits\credits1_original_work.bmp Translation\Credits\credits2_cast1.bmp Translation\Credits\credits3_cast2.bmp Translation\Credits\credits4_theme_songs.bmp Translation\Credits\credits5_copyright.bmp
```

On a Mac, use `python3` and `/` in the paths.

### How the screens are stored

`PLAY.TSK` is the opening program; it also loads `OP1`–`OP6.CEL`. It is one LZSS stream that
decompresses to an 18,894-byte 68000 program loaded at `$23B000`.

- The five screens are LZSS blobs packed back to back from program offset `0x29EE`.
- Each screen is reached only by a `lea.l <addr>,a0`; the operands are at `0x279A`, `0x27A6`,
  `0x27B0`, `0x27BA` and `0x27C4`.
- A screen decompresses to a 32×28 word map followed by 4bpp tiles:
  - Map value 0 is blank.
  - Bit 11 flips the tile horizontally and bit 12 vertically.
  - The game adds `$8181` to each map word.

`bmp2play.py` repacks the screens, updates the lea operands and pads the file to the original
13,331 bytes. With the current screens only four operands change, which is 8 code bytes: the
first screen does not move.

The cast names are written as the screen credits them. Ghim is 坂本 芳貞 and Slayn is 田中 周平;
both differ from the usual cast lists and were kept as written.

## Title screen text (`Translation\Title_Screen\bg_text.txt` → `START.BG`)

`bg_text.txt` holds the text drawn at the bottom of the title screen, currently
"Team SlopXtreme" and the version string. Build step 8 runs `bg_text.py`, which:

1. Decompresses the original `START.BG`.
2. Draws the text with colours from the image's own palette.
3. Adds any new tiles; the original tiles are kept.
4. Recompresses the file.

The step also writes `Build\tmp\START_preview.png` so you can check the result.

### `bg_text.txt` format

Lines starting with `#` are comments. All settings are optional.

| Setting | Default | Meaning |
|---|---|---|
| `font_size` | 8 | Font size in pixels |
| `font` | `default` | `default` (Pillow's built-in font) or a path to a `.ttf`/`.otf`, relative to `Translation\Title_Screen` |
| `baseline_y` | 221 | Baseline of the last row (the screen is 0–223) |
| `gap` | 16 | Pixels between items on the same row |
| `line_spacing` | 10 | Pixels between rows |
| `align` | `center` | `center`, `left` or `right` |
| `margin` | 4 | Edge margin for left/right alignment |

Text items are written `text | colour`. Items with no `[row]` line between them share a row,
left to right, and `[row]` starts a new one. A colour can be any of:

- A name: `yellow`, `gold`, `blue`, `red`, `white`, `green`, `darkblue`, `purple` or `black`
- A palette index, 0–15
- `#RRGGBB`, which uses the nearest palette colour

### `START.BG` format

After LZSS decompression the file holds:

| Part | Size |
|---|---|
| Palette | 32 bytes: 16 big-endian `0BGR` words |
| Tilemap | 32×28 words, for a 256×224 image |
| Tiles | 32 bytes each: 8×8 pixels, 4 bits per pixel |

The added tiles make the file grow from 6 to 7 sectors; see `Build_Process.md`.
