# Movies and subtitles (`.AV`)

The game's 16 full-motion movies are `V1.AV` … `V20.AV`; there are no `V2`, `V8`, `V15` or `V16`.
Fourteen have spoken dialogue and get English subtitles. The other two are left unchanged:
`V13` has only a scream and `V17` has no speech.

| Movie | Lines | Movie | Lines |
|---|---|---|---|
| V1 | 6 | V11 | 9 |
| V3 | 4 | V12 | 9 |
| V4 | 7 | V14 | 3 |
| V5 | 6 | V18 | 4 |
| V6 | 11 | V19 | 37 |
| V7 | 5 | V20 | 3 |
| V9 | 7 | | |
| V10 | 23 | | |

The `.srt` files in `Translation\AV_Subtitles` are the subtitle script. There is no separate
copy, so edit them directly.

## Editing the subtitles

`Vn.srt` is an ordinary SRT file. Edit it in Subtitle Edit, Aegisub or any text editor.

- **Timing**: times count from the movie's **first picture**, as a video player shows it, not
  from the start of the file. The first picture comes a few empty frames in (4 frames, about
  0.59 s, in V1).
- **Line breaks**: a break inside an entry is kept, and longer lines are wrapped to the
  248-pixel picture.
- **Frame rate**: the movie runs at 6.82 frames per second (a frame every 0.147 s). A subtitle
  appears on every frame that starts at or after its start time and before its end time.

To check the timing, decode a movie to an MP4 with `Tools\av_preview.py`. It needs ffmpeg on
the PATH, or `FFMPEG` set to its full path.

```
py Tools\av_preview.py Original_Files\AV\V1.AV V1.mp4 4 Translation\AV_Subtitles\V1.srt
py Tools\av_preview.py Build\Patch_Out\V1.AV V1_built.mp4
```

The first command shows the original with smooth, full-resolution subtitles while you edit. The
second shows the subtitles exactly as burned into the game file.

The build redoes only the movies whose `.srt` changed; the rest come from `Build\tmp\av_cache`.

### Notes on the current script

- Some phrases in V10 (around 140–143 s, 152 s and 178 s) could not be made out and are not
  subtitled.
- The V3 chant is spoken twice and is subtitled both times.
- V18 has four quiet lines (33–45 s) that were found only on a second transcription pass.
- Names are spelled as in the game text (see `Translation_Guide.md`).

### Transcribing (optional)

`Tools\av_transcribe.py` turns a movie's Japanese speech into a timed draft, `Vn.ja.srt`, with
the same timing as the English files. The current script was started this way and translated
by hand. It needs numpy, scipy and faster-whisper, and downloads the Whisper large-v3 model
(about 3 GB) on first use. Tips are in the tool's header:

- Normalise quiet files first.
- Try `VAD=0` for quiet passages.
- Use the name prompt only to check spellings, because Whisper tends to repeat it over music.

## How the subtitles are burned in (`av_subtitle_burn.py`)

The movie stays in its own format, so its size, audio and headers never change. Only the tiles
under the text change, along with the palette of the subtitled frames.

- **Font**: Inter Bold at 11 px with a 1.25-px outline, bottom-centred. Inter is in
  `Tools\fonts`, under the SIL Open Font License.
- **Edges**: drawn 4× supersampled and blended in RGB. Each edge pixel then takes the nearest
  colour in that frame's own 15 colours.
- **Outline**: the frame's darkest colour.
- **Text colour**: one colour for the whole movie. It is white if every subtitled frame can spare
  a palette slot for it, otherwise yellow, otherwise green. A slot can be spared when it is
  unused, or when its pixels can move to a colour about one Mega Drive step away, which is at most
  about 3% of the picture.

All 14 movies currently get white text. In about 880 of the 3,150 subtitled frames a slot was
freed this way, moving about 48 pixels by one shade on average.

## The `.AV` format

`.AV` is not Cinepak. It is uncompressed tiles and PCM, interleaved for 1× CD speed (75 sectors
per second).

| Part | Contents |
|---|---|
| Frame | 11 sectors of 2,048 bytes, so 75/11 ≈ 6.82 frames per second |
| Sector 0 | 2,048 bytes of 8-bit sign-magnitude PCM for the RF5C164 (bit 7 = sign), about 13,964 Hz mono |
| Sectors 1–10 | A 32-byte header, then 16 palette words (Mega Drive `0BGR`), then 620 4bpp tiles (31×20, row by row) |

The tiles make a 248×160 picture.

- **First frames**: the frames before the first picture are empty, with an all-zero palette;
  V1 has four of them.
- **End of file**: the last frames are all `0xFF`.
- **Headers**: the 32-byte header is zero, or `FFFF0000` in the last frames.
- **Palette index 0**: transparent and unused in every movie except V9, which uses it as a
  visible colour.
- **Video frames**: a frame holds a picture when its palette is neither all zero nor all `0xFF`.
