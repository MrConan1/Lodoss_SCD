"""Decode a Lodoss War .AV movie into an MP4 to watch (optional tool, not run by the build).

    python av_preview.py <Vn.AV> <out.mp4> [scale] [subs.srt]

Needs numpy, Pillow and ffmpeg (on the PATH, or set FFMPEG=C:\\path\\to\\ffmpeg.exe).
The video starts at the first picture (SRT times count from there), nearest-neighbour upscaled
(scale 4 by default), at the original 75/11 fps with the original audio.
Use it on a built file (Build\\Patch_Out\\Vn.AV) to check the burned subtitles, or on an
original with an .srt to see smooth full-resolution subtitles while editing the timing.
"""
import os, sys, subprocess, tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import av_subtitle_burn as burn


def main(src, dst, scale=4, srt=None):
    burn.need_libs()
    np = burn.np
    subs = burn.read_srt(srt) if srt else []
    d = open(src, 'rb').read()
    n = len(d) // (burn.SEC * burn.FPS_FRAMES)
    frames = [f for f in range(n) if burn.is_video_frame(d, f)]
    first, last = frames[0], frames[-1]
    pcm = []
    for f in range(first, last + 1):
        a = np.frombuffer(d[f * 11 * 2048:(f * 11 + 1) * 2048], np.uint8).astype(np.int16)
        m = a & 0x7F
        pcm.append(np.where(a & 0x80, m, -m) * 256)
    pcm = np.concatenate(pcm).astype('<i2')
    tmp = tempfile.NamedTemporaryFile(suffix='.raw', delete=False)
    tmp.write(pcm.tobytes()); tmp.close()
    ff = os.environ.get('FFMPEG', 'ffmpeg')
    try:
        p = subprocess.Popen([ff, '-y', '-loglevel', 'error',
                              '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-s', '%dx%d' % (burn.W * scale, burn.H * scale),
                              '-framerate', '75/11', '-i', '-',
                              '-f', 's16le', '-ar', str(round(burn.RATE)), '-ac', '1', '-i', tmp.name,
                              '-vf', 'format=yuv420p', '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '16',
                              '-tune', 'animation', '-r', '75/11', '-c:a', 'aac', '-b:a', '128k', '-ar', '44100',
                              '-movflags', '+faststart', dst], stdin=subprocess.PIPE)
    except FileNotFoundError:
        os.unlink(tmp.name)
        sys.exit('ffmpeg was not found: put it on the PATH or set FFMPEG to ffmpeg.exe')
    cache = {}
    for f in range(first, last + 1):
        pw, img = burn.read_frame(d, f)
        rgb = burn.pal_rgb(pw)[img]
        t = (f - first) / burn.FPS
        active = '\n'.join(tx for st, en, tx in subs if st - burn.TIME_SLACK <= t < en - burn.TIME_SLACK)
        if active:
            if active not in cache:
                fa, oa = burn.text_alpha(active, scale=scale * 2, out_size=(burn.W * scale, burn.H * scale))
                cache[active] = (fa[..., None], oa[..., None])
            fa, oa = cache[active]
            big = rgb.repeat(scale, 0).repeat(scale, 1).astype(np.float32)
            big = big * (1 - oa)
            big = big * (1 - fa) + 255 * fa
            p.stdin.write(big.astype(np.uint8).tobytes())
        else:
            p.stdin.write(rgb.repeat(scale, 0).repeat(scale, 1).tobytes())
    p.stdin.close()
    p.wait()
    os.unlink(tmp.name)
    print('%s: %d frames, %.1f s' % (dst, last - first + 1, (last - first + 1) / burn.FPS))


if __name__ == '__main__':
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2], int(sys.argv[3]) if len(sys.argv) > 3 else 4,
         sys.argv[4] if len(sys.argv) > 4 else None)
