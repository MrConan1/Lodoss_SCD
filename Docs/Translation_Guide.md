# Translation guide: the `.X` text CSVs

All dialogue, menus and names are in `Translation\X\NNN.X.csv`, one CSV per overlay file
(`000.X` … `254.X`, `STARTUP.X`, `TITLE.X`). Each `.X` file is built from its own CSV only.

## Editing

- Open the CSV in an editor that keeps **UTF-8**. In LibreOffice Calc choose UTF-8 when opening.
  In Excel use *Data > From Text/CSV* with UTF-8, then save as *CSV UTF-8*. A CSV saved in
  another encoding still builds, but its Japanese column turns into `?`.
- Change **`new_text`**, and if needed `window_width`, `width_offset` and `autowrap`. Leave the
  other columns as they are.
- Write whole sentences. The build wraps every message to its window, so don't add line breaks
  just to fit the width.
- The common script (region `common`) and the engine strings (region `code`) are inside every
  `.X` file, so the same row appears in all 121 CSVs. To change such a line everywhere, change it
  in every CSV; an editor with "replace in files" does this in one step.
- To check the result, look at `Build\tmp\X_layout\NNN.X.csv` after a build. It holds the final
  line breaks, padded menu entries and window-width rows exactly as they go into the file.
  Warnings in `Build\build_log.txt` point to the CSV row.

## Columns

The build reads `type`, `record_offset`, `check`, `original_text`, `new_text`, `window_width`,
`width_offset` and `autowrap`. The other columns are for information only.

| Column | Meaning |
|---|---|
| `id` | Row number |
| `type` | What the record is. The build works this out from the script and stops if the column disagrees, so don't change it. The types are listed below. |
| `region` | `code` (engine strings), `common` (common script, in every `.X`) or `scene` |
| `record_offset` | Where the record starts in the decompressed original (hex) |
| `words` | Size of the original record in 16-bit words |
| `check` | CRC-32 of the original text. It makes sure the CSV belongs to this original file. |
| `window` | What the build found for this record: window size in tiles, pixels per line and number of lines (messages), or the menu window width (menus) |
| `window_width` | Optional: make the window this many tiles wide (8 px each). For a menu, the script word that sets the menu width after the entries is changed, but only if this makes the window wider. A message also needs `width_offset`. |
| `width_offset` | Optional: hex offset of the script word that receives `window_width`, for windows whose width is set somewhere the build does not look by itself |
| `autowrap` | `yes`: the message is stored on one line, and the game's printer wraps it at 216 px. This only applies to a one-record message in a full-width window. Used for the shop's "%S is worth %D gold." so that "gold." stays on the first line whenever it fits. |
| `original_text` | The Japanese. Don't edit it: its length sets some of the limits. |
| `new_text` | The English |

Record types:

| `type` | `new_text` holds |
|---|---|
| `message` | The **whole** message of a text window (its first record) |
| `message_cont` | Nothing. It must stay **empty**; the build spreads the message over these records. |
| `menu` | Menu entries. A record can hold several entries separated by `{n}`, matching `original_text`. |
| `engine` | A string in the 68000 code area (inventory and party menus, item prompts) |
| `name` | A character name, copied by the game into a 16-byte name slot |
| `pool` | The `STARTUP.X` name pool: character and item names used by `%S` and by the 8x8 status screen |

## Writing `new_text`

Use plain ASCII; the dialogue font has characters `$20`–`$7F`, upper and lower case.

| Code | Meaning |
|---|---|
| `{n}` | Forced line break in a message; separates entries in a menu record |
| `%S` | A name or item name inserted by the game |
| `%D` `%E` `%F` | A number inserted by the game |
| `{7B}` `{7D}` | The characters `{` and `}` |
| `{XX}` | Any raw byte, in two hex digits (advanced) |
| `{DEL}` | Only in the laid-out CSV: a record the message no longer needs |

Menu entries can also use these:

| Marker | Meaning |
|---|---|
| `^text` | Centre the entry in its space |
| `left~right` | Put `right` at the right edge, for example a price |
| `<blank>` | An empty entry |

Examples:

| `type` | `new_text` | Result |
|---|---|---|
| `message` | `Welcome! What do you need?` | Wrapped to the window by the build |
| `message_cont` | *(empty)* | |
| `menu` | `Buy{n}Sell` | Two entries of one record |
| `menu` | `^Yes` | Centred |

The other types:

- **`name`**: at most 11 characters; the game copies no more.
- **`pool`**: at most 9 characters for party members and 13 for items, so they fit the status
  screen. The status screen's item list shortens a few long names itself (see
  `MSTART_SSTART_English_Text.md`).
- **`engine`**: one where the Japanese is 5 characters or fewer is a menu word and must fit
  24 px per 2 Japanese characters (party names: 80 px). Longer ones may wrap to two 216-px lines.

## How the text is fitted

- **Character width**: each glyph's measured width + 1 px. A space is 4 px.
- **Names and numbers**: `%S` is measured as the widest name or item name in the game (currently
  "Broad Sword+2", 102 px) and `%D` `%E` `%F` as 36 px.
- **Line width**: a window `w` tiles wide allows `min(216, 24 × floor(w/3))` px per line, or the
  width the Japanese line needed (12 px per character, at most 216), whichever is larger.
- **Line count**: the window height, or the Japanese line count if that is larger.
- **Wrapping**: messages wrap at spaces. The lines are spread over the message's records, and
  records left over become `{DEL}`.
- **Menu entries**: up to 24 px per 2 Japanese characters, or the menu window width when the
  script sets it right after the entries.
- **Titles**: shop and place titles printed into VRAM `$D800` must fit before the next window's
  tiles; the build checks this.
- **Overlay size**: each `.X` file may grow to `0x8800` bytes decompressed. Text that grows is
  moved into free space automatically, and the build stops if it runs out.

Problems are reported as warnings, and the text is still built:

- *line too wide* / *N lines, the window has M*
- *title needs N cells*
- *name longer than 11 characters*
- *pool name too long for the status screen*

## Translation conventions

These are the spellings used in the game text. Keep new text consistent with them.

- **People**: Parn, Deedlit, Etoh, Slayn, Ghim, Woodchuck, Neese, Leylia, Fianna, Karla, Wort,
  Fahn, Beld, Kashue, Kadomos, Ashram, Pirotess, Wagnard, Liskante, Estas, Riara, Zakto, Lucid,
  Hobb, Shal, Azumo, Nardia, Jado, Raiza, Davido, Gantz, Lutzkoff, Raster.
- **Places**: Allan, Zaxon, Noviss, Taba, Valis, Lloyd, Adan, Moss, Flaim, Kanon, Marmo,
  Stone Web, Raiden, Blade, Tizan, Dragon Scale, Lake Lunoana, Kastuul, Alecrast.
- **Gods**: Pharis, Marfa, Myrii, Kardis.
- **Speaker labels** end in a colon (`Parn:`).
- **竜牙兵** is "Spartoi" (the dragon-tooth warriors of Greek myth), so that it fits in 11 characters.
- **Credits (`244.X`)**: names are in Western order; the readings are best guesses.
- **Subtitles** (`Translation\AV_Subtitles`) use the same spellings.

Other names:

- The **party menu** (common code at `0x16EA` in every `.X`) is widened from 9 to 10 tiles for
  "Woodchuck". The build adds this patch to every file itself.
- **Map label** names are in `Translation\SY\label_names.csv`; see `Graphics_Guide.md`.

## The dictionary and saved games

The text is compressed with the 152 two-character codes in `Translation\dictionary.txt`, which
makes it about 42% smaller. The same table is written into `1216.FNT`. When you save, the game
copies the current place name, compressed, into the save. A save made with one dictionary
therefore shows a garbled description on the file-select screen when loaded with another, though
the save itself still works. `--new-dictionary` (see `Build_Process.md`) changes the table, so
change it only when needed.
