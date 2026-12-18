"""Transcribe the Japanese speech of Lodoss War .AV movies with Whisper (optional tool, not run
by the build).  This is how the subtitle script was started; the English was then written by hand.

    python av_transcribe.py <out_dir> <V1.AV> [V3.AV ...]

Writes <out_dir>/Vn.ja.srt: the Japanese lines with times from the first picture (the same
timing as Translation\\AV_Subtitles), ready to translate line by line.
Needs numpy, scipy and faster-whisper (py -m pip install numpy scipy faster-whisper); the first
run downloads the large-v3 model (about 3 GB).  One file takes a few minutes on a CPU.

Tips from the first pass:
  * quiet files are normalised first; for very quiet passages also try VAD=0 (environment
    variable), which found 4 lines in V18 the voice detection missed;
  * the names prompt (PROMPT=1) helps spell names but makes Whisper repeat it over music:
    use it only to check names;
  * re-run short stretches on their own when a line is unclear.
"""
import os, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import av_subtitle_burn as burn

NAMES = ('ロードス島戦記。パーン、ディードリット、エト、ギム、スレイン、ウッド・チャック、ファーン王、フィアンナ王女、'
         'ヴァリス、カーラ、灰色の魔女、ウォート、ベルド、マーモ、アシュラム、カシュー、フレイム、モス公国、竜騎士団、'
         'レイリア、ニース、マーファ、英雄戦争、ザクソン。')


def ts(t):
    ms = max(0, int(round(t * 1000)))
    return '%02d:%02d:%02d,%03d' % (ms // 3600000, ms // 60000 % 60, ms // 1000 % 60, ms % 1000)


def main(out_dir, paths):
    burn.need_libs()
    np = burn.np
    from scipy.signal import resample_poly
    from faster_whisper import WhisperModel
    model = WhisperModel('large-v3', device='cpu', compute_type='int8')
    os.makedirs(out_dir, exist_ok=True)
    for path in paths:
        name = os.path.splitext(os.path.basename(path))[0]
        d = open(path, 'rb').read()
        n = len(d) // (burn.SEC * burn.FPS_FRAMES)
        vf = [f for f in range(n) if burn.is_video_frame(d, f)]
        a = []
        for f in range(0, vf[-1] + 1):
            b = np.frombuffer(d[f * 11 * 2048:(f * 11 + 1) * 2048], np.uint8).astype(np.int16)
            mg = (b & 0x7F).astype(np.float32)
            a.append(np.where(b & 0x80, mg, -mg) / 128)
        a = np.concatenate(a)
        a = np.clip(a / max(np.percentile(np.abs(a), 99.9), 1e-3) * 0.5, -1, 1)     # normalise quiet files
        a16 = resample_poly(a, 16000 * 11, 75 * 2048).astype(np.float32)          # 13963.6 Hz -> 16 kHz
        vad = os.environ.get('VAD', '1') != '0'
        segs, _ = model.transcribe(a16, language='ja', beam_size=5, vad_filter=vad,
                                   vad_parameters=dict(min_silence_duration_ms=300) if vad else None,
                                   condition_on_previous_text=False,
                                   initial_prompt=NAMES if os.environ.get('PROMPT') == '1' else None)
        off = vf[0] / burn.FPS
        blocks = []
        for i, s in enumerate(segs, 1):
            blocks.append('%d\n%s --> %s\n%s\n' % (i, ts(s.start - off), ts(s.end - off), s.text.strip()))
        out = os.path.join(out_dir, name + '.ja.srt')
        open(out, 'w', encoding='utf-8').write('\n'.join(blocks))
        print('%s: %d lines' % (out, len(blocks)))


if __name__ == '__main__':
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2:])
