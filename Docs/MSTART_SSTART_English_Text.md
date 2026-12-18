# English text in MSTART.BIN and SSTART.BIN

These strings are in the resident programs, not in the `.X` overlays, so they are not in the
Translation CSVs. They are fixed in `Tools\vwf_asm_patch.py` and `Tools\asm\*.s` and are not
meant to be edited. Each one had to fit the space of the Japanese string it replaces, and the
wording below is the result.

Addresses are main-CPU RAM addresses: MSTART.BIN file offset = address − `$FF0000` + `$1AA4`.

SSTART.BIN has no text that is shown on screen; it holds only the unused order table of the old
font. Its only change is a 2-byte branch (see `ASM Changes\SSTART_commented_diff.txt`).

## Dialogue printer (12×16 font)

| Text | Address | English |
|---|---|---|
| File-select title | `$FF1712` | "Select a file." plus 5 trailing spaces |
| Damaged save | `$FF172A` | "Data is damaged." |
| Not enough MP | `$FF261A` | "Not enough MP." |
| File-select slots | `$FF16AC` | "1:  ", "2:  ", "3:  " followed by spaces |
| Empty save marker | `$FF18B0` | "Unused" (was 未使用) |
| Battle commands | `$FF6D20` | Fight, Move, Magic, Item, Flee, Wait |
| Potion menu | `$FF5B00` | "LP Potion   n", "Move Potion n", "Wake Potion n", where n is the count |
| Magic schools | `$FF5AC0` | Sorcery, Divine, Spirit, Potion |
| Numbers | | ASCII digits (were full-width Shift-JIS) |

Notes on these strings:

- **File-select title**: the trailing spaces cover "Checking files...", which is printed into
  the same tiles first.
- **Damaged save**: the earlier wording, "The data is damaged.", ran into the window plane at
  VRAM `$1800`.
- **File-select slots**: the save description is copied into each slot when the game runs.
- **Empty save marker**: a slot cleared by the Japanese version still holds 未使用. It is no
  longer seen as empty, and shows garbage until it is overwritten.
- **Battle commands**: the entries use 6-byte slots, and the window is widened from 3 to 5 tiles.
- **Potion menu**: "Move Potion" with a 2-digit count exactly fills the 12-tile window.
- **Magic schools**: no reference to these four strings was found, but they are translated anyway.

### Battle messages

The messages at `$FF2458` are built in English word order from these pieces:

- `<name> attacks!`
- `<name> casts <spell>!`
- `<target> takes <n> damage.`
- `<target> and the others take damage.`
- `<target> recovers <n> LP.`
- `<target> and the others recover.`
- `<attacker>'s attack failed.`
- `<attacker>'s spell failed.`

### Spell names

Spell names are inserted into the battle messages in capitals:

- WEAPON, ENERGY BOLT, SHIELD, ENCHANT WEAPON
- SLEEP CLOUD, SPIDER WEB, FIREBALL, BLIZZARD
- TURN UNDEAD, HEALING, CURE, CURE WOUNDS
- REGENERATE, REFRESH, FROST, SUMMON ELEMENTAL
- ICE STORM, SALAMANDER ATTACK, SALAMANDER ENCH, SYLPH ATTACK
- UNDINE HEALING, GNOME SHIELD, GNOME ATTACK, SYLPH REFRESH
- UNDINE ATTACK, POTION (used three times)

The English names are longer than the Japanese ones, so they are placed in free space and every
pointer to them is rewritten.

## Status screen (8×8 system font, capitals only)

The status screen prints lower case as capitals. Its template is at `$FF526A`–`$FF54A9`, and
every number field stays at its original address.

| Line | Labels |
|---|---|
| Name | `<name>  LV` (name field 9 characters, e.g. WOODCHUCK) |
| `-- GEAR --` | `WPN:` `SHD:` `ARM:` `FT :` `HND:` `ACC:` (equipment names up to 22 characters) |
| `-- ITEM --` | Two columns of 12 characters |
| `-- SKILL LVL --` | `SHLD :` `SWORD:` `2HND:` `BOW  :` `AXE  :` |
| `-- MAGIC LV --` | `SORCERY:` `DIVINE:` `SPIRIT :` |

The item list shortens long names; the full names are used everywhere else. This is `PoolItem`
in `status_8x8.s`.

| Full name | On the status screen |
|---|---|
| Leather Armor | Lthr Armor |
| Resist Ring+1/+2 | Res. Ring+1/+2 |
| Speed Boots+1/+2 | Spd. Boots+1/+2 |

Any other name has a space before `+` or `-` dropped and "Sword" changed to "Swd", then it is cut
at 12 characters.

## Where the other English comes from

- **Status-screen names**: character and item names come from the `STARTUP.X` name pool
  (`Translation\X\STARTUP.X.csv`, type `pool`).
- **Save descriptions**: the place name written into a save comes from the `.X` text.
- **Everything else** is in the `.X` CSVs, except the map labels (`Translation\SY`), the credits
  (`Translation\Credits`), the title screen (`Translation\Title_Screen`) and the movie subtitles
  (`Translation\AV_Subtitles`).
