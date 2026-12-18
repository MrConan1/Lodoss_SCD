"""Burn subtitles into a Record of Lodoss War (Sega CD) .AV movie, in its own format.

    python av_subtitle_burn.py <original Vn.AV> <Vn.srt> <out Vn.AV>

Needs numpy and Pillow (py -m pip install numpy pillow) and Tools/fonts/Inter-Bold.otf.

.AV layout, per frame: 11 sectors of 2048 bytes (1x CD speed, 75/11 = 6.82 frames per second)
  sector 0      2048 bytes of 8-bit sign-magnitude PCM (RF5C164), about 13,964 Hz mono
  sectors 1-10  32-byte header, 16 palette words (0BGR), 620 4bpp tiles (31 x 20, row-major)
                = a 248 x 160 picture
Frames before the first picture are empty (all zero palette) and the last ones are all FF.

Subtitles (SRT): times count from the FIRST PICTURE of the movie, the way a player shows the
decoded video (av_preview.py makes such a video).  A line break inside an entry is kept;
longer lines are wrapped to the picture width.

What changes: only the tiles under the text and the palette of the subtitled frames.  The text
is Inter Bold 11 px with a 1.25 px outline, drawn 4x supersampled and blended in RGB; each edge
pixel takes the nearest colour of that frame's own palette.  The outline uses the frame's darkest
colour.  The text gets an exact palette slot of one colour for the whole movie: white if every
subtitled frame can spare a slot for it, else yellow, else green.  A slot is spared when it is
unused, or when its pixels can move to a colour at most about one Mega Drive step away (at most
~3% of the picture per frame).  Audio and headers are never touched; the size stays the same.
"""
import os, re, sys

try:
    import numpy as np
    from PIL import Image, ImageDraw, ImageFont
except ImportError:                       # reported by build_all.py / main()
    np = None

SEC = 2048
FPS_FRAMES = 11          # sectors per frame
TW, TH = 31, 20          # tiles
W, H = TW * 8, TH * 8
NT = TW * TH
RATE = 75 * SEC / FPS_FRAMES   # 1x CD: 75 sectors/s -> ~13963.6 Hz audio, 75/11 fps video
FPS = 75 / FPS_FRAMES

FONT_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'fonts', 'Inter-Bold.otf')
FONT_PX = 11          # size at native 248x160
STROKE = 1.25         # outline width in native pixels
BOTTOM_MARGIN = 3
SS = 4                # supersampling for antialiased edges
TIME_SLACK = 0.001    # SRT times are rounded to 1 ms; a frame that starts within 1 ms of a
                      # subtitle's start or end counts as starting exactly on it


def need_libs():
    if np is None:
        raise RuntimeError('the .AV subtitle step needs numpy and Pillow: run  %s -m pip install numpy pillow'
                           % ('py' if os.name == 'nt' else 'python3'))


def frame_off(f):
    return (f * FPS_FRAMES + 1) * SEC


def read_frame(d, f):
    o = frame_off(f)
    pw = np.frombuffer(d[o + 32:o + 64], '>u2')
    t = np.frombuffer(d[o + 64:o + 64 + NT * 32], np.uint8).reshape(NT, 8, 4)
    px = np.empty((NT, 8, 8), np.uint8)
    px[:, :, 0::2] = t >> 4
    px[:, :, 1::2] = t & 15
    img = px.reshape(TH, TW, 8, 8).transpose(0, 2, 1, 3).reshape(H, W)
    return pw, img


def write_frame(buf, f, img, pw=None):
    o = frame_off(f)
    if pw is not None:
        buf[o + 32:o + 64] = np.asarray(pw, '>u2').tobytes()
    px = img.reshape(TH, 8, TW, 8).transpose(0, 2, 1, 3).reshape(NT, 8, 8)
    t = (px[:, :, 0::2] << 4) | px[:, :, 1::2]
    buf[o + 64:o + 64 + NT * 32] = t.astype(np.uint8).tobytes()


def pal_rgb(pw):
    r = (pw & 0xE) * 255 // 14
    g = ((pw >> 4) & 0xE) * 255 // 14
    b = ((pw >> 8) & 0xE) * 255 // 14
    return np.stack([r, g, b], 1).astype(np.uint8)


def layout(text, scale):
    """Wrap and position lines; returns (font, [(x, y, line)]) in a W*scale x H*scale canvas."""
    font = ImageFont.truetype(FONT_PATH, FONT_PX * scale)
    lines = []
    for para in text.split('\n'):
        cur = ''
        for word in para.split():
            trial = (cur + ' ' + word).strip()
            if font.getlength(trial) <= (W - 10) * scale or not cur:
                cur = trial
            else:
                lines.append(cur)
                cur = word
        if cur:
            lines.append(cur)
    lh = int(FONT_PX * 1.18) * scale
    asc, desc = font.getmetrics()
    y0 = H * scale - BOTTOM_MARGIN * scale - lh * len(lines)
    pos = [((W * scale - font.getlength(ln)) / 2, y0 + i * lh + (lh - (asc + desc)) // 2, ln)
           for i, ln in enumerate(lines)]
    return font, pos


def text_alpha(text, scale=SS, out_size=(W, H)):
    """Antialiased coverage maps (fill, fill+outline), 0..1, at out_size."""
    font, pos = layout(text, scale)
    cw, ch = W * scale, H * scale
    fi = Image.new('L', (cw, ch), 0)
    ou = Image.new('L', (cw, ch), 0)
    for im, sw in ((fi, 0), (ou, int(round(STROKE * scale)))):
        dr = ImageDraw.Draw(im)
        for x, y, ln in pos:
            dr.text((x, y), ln, font=font, fill=255, stroke_width=sw, stroke_fill=255)
    if out_size != (cw, ch):
        fi = fi.resize(out_size, Image.BOX)
        ou = ou.resize(out_size, Image.BOX)
    return np.asarray(fi, np.float32) / 255, np.asarray(ou, np.float32) / 255


# Text colour: one fixed colour per file, preferring white, then yellow, then green.
TEXT_COLORS = [('white', 0x0EEE), ('yellow', 0x00EE), ('green', 0x02E2)]
MAX_SHIFT = 64           # max colour change for any moved pixel (~1 Mega Drive step per channel)
MAX_COST = 1300 * 40     # per frame: about 1,300 pixels (3%) moved by one step, at most


def _rgb(w):
    return pal_rgb(np.array([w], '>u2'))[0].astype(np.float32)


def plan_slot(pw, img, tw):
    pal = pal_rgb(pw).astype(np.float32)
    T = _rgb(tw)
    lum = pal @ np.array([.299, .587, .114], np.float32)
    edge = 1 + int(np.argmin(lum[1:]))
    hist = np.bincount(img.ravel(), minlength=16)
    best = None
    for i in range(1, 16):
        if i == edge:
            continue
        if int(pw[i]) == tw:
            return (0.0, i, None, 'exact')
        dT = float(np.sqrt(((pal[i] - T) ** 2).sum()))
        others = [j for j in range(1, 16) if j != i]
        dd = np.sqrt(((pal[others] - pal[i]) ** 2).sum(1))
        j, dj = others[int(np.argmin(dd))], float(dd.min())
        shift, rem, mode = (dT, None, 'recolor') if dT <= dj else (dj, j, 'merge')
        if hist[i] == 0:
            shift = 0.0
        if hist[i] and shift > MAX_SHIFT:
            continue
        c = (hist[i] * shift, i, rem, mode)
        if best is None or c[0] < best[0]:
            best = c
    return best if best is not None and best[0] <= MAX_COST else None


def compose(pw, img, fill_a, out_a, text_word):
    """Give the frame an exact text-colour slot, blend the text in RGB, then map every touched
    pixel to the nearest colour in this frame's palette (indices 1..15).
    Returns (palette_words, indices)."""
    pw = pw.astype('>u2').copy()
    img = img.copy()
    plan = plan_slot(pw, img, text_word)
    if plan is None:
        raise ValueError('no slot for text colour')
    _, fill_i, rem, mode = plan
    if mode == 'merge':
        img[img == fill_i] = rem
    pw[fill_i] = text_word
    pal = pal_rgb(pw).astype(np.float32)
    lum = pal @ np.array([.299, .587, .114], np.float32)
    edge_i = 1 + int(np.argmin(lum[1:]))
    rgb = pal[img]
    rgb = rgb * (1 - out_a[..., None]) + pal[edge_i] * out_a[..., None]
    rgb = rgb * (1 - fill_a[..., None]) + pal[fill_i] * fill_a[..., None]
    m = out_a > 0.06
    px = rgb[m]
    wts = np.array([.30, .59, .11], np.float32)
    dist = (((px[:, None, :] - pal[None, 1:, :]) ** 2) * wts).sum(-1)
    out = img.copy()
    out[m] = 1 + np.argmin(dist, 1)
    # keep letter cores and the outline solid; palette mid-tones only on the soft edges
    out[(out_a > 0.7) & (fill_a < 0.35)] = edge_i
    out[fill_a > 0.6] = fill_i
    return pw, out


def is_video_frame(d, f):
    o = frame_off(f)
    pal = d[o + 32:o + 64]
    return any(pal) and pal != b'\xff' * 32


def first_picture(d):
    n = len(d) // (SEC * FPS_FRAMES)
    for f in range(n):
        if is_video_frame(d, f):
            return f
    return None


# ------------------------------------------------------------------ SRT
_TIME = re.compile(r'(\d+):(\d+):(\d+)[,.](\d+)\s*-->\s*(\d+):(\d+):(\d+)[,.](\d+)')


def read_srt(path):
    """-> [(start, end, text)] in seconds from the first picture"""
    raw = open(path, 'rb').read()
    try:
        text = raw.decode('utf-8-sig')
    except UnicodeDecodeError:
        text = raw.decode('cp1252', errors='replace')
    out = []
    for blk in re.split(r'\r?\n[ \t]*\r?\n', text.strip()):
        lines = [l.rstrip() for l in blk.splitlines()]
        k = next((i for i, l in enumerate(lines) if _TIME.search(l)), None)
        if k is None:
            if any(l.strip() for l in lines):
                raise ValueError('%s: a block without a "00:00:01,000 --> 00:00:02,000" time line: %r'
                                 % (path, blk[:60]))
            continue
        g = [int(x) for x in _TIME.search(lines[k]).groups()]
        ms = lambda h, m, s, f: h * 3600 + m * 60 + s + f / 1000
        st, en = ms(*g[:4]), ms(*g[4:])
        body = '\n'.join(l for l in lines[k + 1:]).strip('\n')
        if body.strip():
            out.append((st, en, body))
    return out


def burn(d, subs):
    """d: original .AV bytes; subs: [(start, end, text)] from the first picture.
    Returns (new bytes, colour name, frames subtitled)."""
    need_libs()
    first = first_picture(d)
    if first is None:
        raise ValueError('no picture in this file')
    off = first / FPS
    buf = bytearray(d)
    nframes = len(d) // (SEC * FPS_FRAMES)
    work = []
    for f in range(nframes):
        if not is_video_frame(d, f):
            continue
        t = f / FPS - off
        active = [tx for st, en, tx in subs if st - TIME_SLACK <= t < en - TIME_SLACK]
        if active:
            work.append((f, '\n'.join(active)))
    if not work:
        return bytes(d), None, 0
    # one colour for the whole file: the first preference every subtitled frame can take
    for name, word in TEXT_COLORS:
        if all(plan_slot(*read_frame(d, f), word) is not None for f, _ in work):
            break
    else:
        raise ValueError('no single text colour fits every subtitled frame')
    alpha = {}
    for f, text in work:
        if text not in alpha:
            alpha[text] = text_alpha(text)
        pw, img = read_frame(d, f)
        pw, img = compose(pw, img, *alpha[text], word)
        write_frame(buf, f, img, pw)
    assert len(buf) == len(d)
    return bytes(buf), name, len(work)


if __name__ == '__main__':
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    try:
        out, colour, n = burn(open(sys.argv[1], 'rb').read(), read_srt(sys.argv[2]))
    except (RuntimeError, ValueError) as e:
        sys.exit('error: %s' % e)
    open(sys.argv[3], 'wb').write(out)
    print('%s: %d frames subtitled, text colour %s' % (os.path.basename(sys.argv[3]), n, colour))
