"""Build every patched file of the English translation.  Run by build_lodoss_patches.bat.

    python Tools/build_all.py [--clean] [--new-dictionary]

Reads   Original_Files/      the untouched Japanese files (X/*.X, SY/*.SY, MSTART.BIN, SSTART.BIN, 1216.FNT)
        Translation/X/*.csv  the English text, one CSV per .X file
        Translation/font/rpg_dialogue.bin   the dialogue font
        Translation/SY/*.bmp the English map labels (editable bitmaps, see Tools/sy_bmp.py)
        Translation/dictionary.txt          the text compression dictionary (shared by .X and 1216.FNT)
        Translation/AV_Subtitles/*.srt      English subtitles for the movies (Original_Files/AV/*.AV)
        Translation/Credits/*.bmp           the five opening credit screens (into Original_Files/PLAY.TSK)
        Translation/Title_Screen/bg_text.txt  text added to the title screen (into Original_Files/START.BG)
Writes  Build/Patch_Out/     121 .X, 57 .SY, MSTART.BIN, SSTART.BIN, 1216.FNT, subtitled .AV movies,
                             PLAY.TSK, START.BG
        Build/tmp/           decompressed originals, laid-out CSVs, decompressed results, listings
        Build/build_log.txt  everything printed, warnings included

--clean deletes Build/tmp first (the compression cache lives there; a clean build takes longer).
--new-dictionary chooses a new Translation/dictionary.txt from the current text before building
  (only worth it after large rewrites; it changes every .X file and 1216.FNT).
Exit code 0 = success (warnings allowed), 1 = error (nothing in Patch_Out is trustworthy).
"""
import sys, os, time, hashlib, shutil, subprocess, traceback

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)

import lzss
import x_text_layout as LAY
import x_text_insert as INS
import fnt_dictionary as DIC

ORIG = os.path.join(ROOT, 'Original_Files')
TR = os.path.join(ROOT, 'Translation')
BUILD = os.path.join(ROOT, 'Build')
TMP = os.path.join(BUILD, 'tmp')
OUT = os.path.join(BUILD, 'Patch_Out')
LOG_PATH = os.path.join(BUILD, 'build_log.txt')


class Log:
    def __init__(self, path):
        self.f = open(path, 'w', encoding='utf-8')
        self.warnings = 0

    def __call__(self, *a):
        s = ' '.join(str(x) for x in a)
        print(s)
        self.f.write(s + '\n'); self.f.flush()

    def warn(self, s):
        self.warnings += 1
        self.f.write('WARNING: ' + s + '\n'); self.f.flush()
        print('WARNING: ' + s)


def compress_job(args):
    src, dst = args
    data = open(src, 'rb').read()
    out = lzss.compress(data)
    if lzss.decompress(out) != data:
        raise RuntimeError('compression round trip failed for ' + src)
    open(dst, 'wb').write(out)
    return dst


def compress_many(pairs, log):
    """pairs: (plain bytes, output path).  Uses Build/tmp/lzss_cache keyed by content hash."""
    cache = os.path.join(TMP, 'lzss_cache')
    os.makedirs(cache, exist_ok=True)
    jobs = []
    for data, dst in pairs:
        h = hashlib.sha1(data).hexdigest()
        c = os.path.join(cache, h + '.lz')
        if not os.path.exists(c):
            src = os.path.join(cache, h + '.plain')
            open(src, 'wb').write(data)
            jobs.append((src, c))
    if jobs:
        log('  compressing %d file(s)%s...' % (len(jobs), '' if len(jobs) < 4 else ' in parallel'))
        if len(jobs) >= 4:
            import multiprocessing
            n = max(1, min(len(jobs), (os.cpu_count() or 2)))
            with multiprocessing.Pool(n) as pool:
                for _ in pool.imap_unordered(compress_job, jobs):
                    pass
        else:
            for j in jobs:
                compress_job(j)
        for src, _ in jobs:
            os.remove(src)
    for data, dst in pairs:
        h = hashlib.sha1(data).hexdigest()
        shutil.copyfile(os.path.join(cache, h + '.lz'), dst)


def av_job(args):
    src, srt, dst = args
    import av_subtitle_burn as AVB
    out, colour, n = AVB.burn(open(src, 'rb').read(), AVB.read_srt(srt))
    open(dst, 'wb').write(out)
    return os.path.basename(src), colour, n


def av_jobs():
    """(original .AV, .srt, name) for every subtitle file that has an original movie"""
    sdir = os.path.join(TR, 'AV_Subtitles')
    adir = os.path.join(ORIG, 'AV')
    jobs, missing = [], []
    if os.path.isdir(sdir):
        for f in sorted(os.listdir(sdir)):
            if not f.lower().endswith('.srt'):
                continue
            name = f[:-4].upper() + '.AV'
            src = os.path.join(adir, name)
            if os.path.exists(src):
                jobs.append((src, os.path.join(sdir, f), name))
            else:
                missing.append(name)
    return jobs, missing


def need_files():
    missing = []
    for p in ('MSTART.BIN', 'SSTART.BIN', 'X', 'SY'):
        if not os.path.exists(os.path.join(ORIG, p)):
            missing.append('Original_Files/' + p)
    for p in ('X', 'SY', os.path.join('font', 'rpg_dialogue.bin'), 'dictionary.txt'):
        if not os.path.exists(os.path.join(TR, p)):
            missing.append('Translation/' + p.replace(os.sep, '/'))
    return missing


def main():
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(errors='replace')        # Windows consoles cannot show every character
        except (AttributeError, ValueError):
            pass
    os.makedirs(BUILD, exist_ok=True)
    if '--clean' in sys.argv and os.path.isdir(TMP):
        shutil.rmtree(TMP)
    for d in (TMP, OUT):
        os.makedirs(d, exist_ok=True)
    log = Log(LOG_PATH)
    t0 = time.time()
    log('Record of Lodoss War - English patch build  (%s, Python %s)' % (time.strftime('%Y-%m-%d %H:%M:%S'),
                                                                        sys.version.split()[0]))
    missing = need_files()
    if missing:
        log('ERROR: missing ' + ', '.join(missing)); return 1
    avj, av_missing = av_jobs()
    if True:
        import av_subtitle_burn as AVB
        if AVB.np is None:
            log('ERROR: the map labels, movie subtitles, credit screens and title screen need two Python packages.')
            log('       Install them once with')
            if os.name == 'nt':
                log('         py -m pip install numpy pillow')
                log('       (or "python -m pip install numpy pillow") and run the build again.')
            else:
                log('         python3 -m pip install numpy pillow')
                log('       (Homebrew Python: add --user, or use a virtual environment) and run the build again.')
            return 1
    for f in os.listdir(OUT):                         # stale results never survive a build
        p = os.path.join(OUT, f)
        if os.path.isfile(p):
            os.remove(p)
    errors = []

    # ------------------------------------------------------------ 1. font, MSTART, SSTART
    log('\n[1/8] MSTART.BIN, SSTART.BIN, 1216.FNT code (Tools/vwf_asm_patch.py)')
    font_path = os.path.join(TR, 'font', 'rpg_dialogue.bin')
    font = open(font_path, 'rb').read()
    try:
        widths = LAY.font_widths(font)
    except ValueError as e:
        log('ERROR: Translation/font/rpg_dialogue.bin: %s' % e); return 1
    asm_out = os.path.join(TMP, 'asm')
    env = dict(os.environ, PYTHONIOENCODING='utf-8')
    r = subprocess.run([sys.executable, os.path.join(HERE, 'vwf_asm_patch.py'), ORIG, font_path,
                        os.path.join(TR, 'X', 'STARTUP.X.csv'), asm_out, os.path.join(TMP, 'asm_listings')],
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env)
    for line in r.stdout.decode('utf-8', errors='replace').splitlines():
        if line.startswith('warning:'):
            log.warn(line[9:])
        else:
            log(line)
    if r.returncode:
        log('ERROR: vwf_asm_patch.py failed'); return 1
    for n in ('MSTART.BIN', 'SSTART.BIN'):
        shutil.copyfile(os.path.join(asm_out, n), os.path.join(OUT, n))

    # ------------------------------------------------------------ 2. decompress the original .X files
    log('\n[2/8] Original .X files (Tools/lzss.py)')
    xdir = os.path.join(ORIG, 'X')
    dec_dir = os.path.join(TMP, 'X_original_dec')
    os.makedirs(dec_dir, exist_ok=True)
    csv_dir = os.path.join(TR, 'X')
    names = sorted(f[:-4] for f in os.listdir(csv_dir) if f.lower().endswith('.x.csv'))
    if not names:
        log('ERROR: no CSV files in Translation/X'); return 1
    decs = {}
    for n in names:
        src = os.path.join(xdir, n)
        if not os.path.exists(src):
            errors.append('Translation/X/%s.csv has no original Original_Files/X/%s' % (n, n)); continue
        dst = os.path.join(dec_dir, n + '.dec')
        if os.path.exists(dst) and os.path.getmtime(dst) >= os.path.getmtime(src):
            decs[n] = open(dst, 'rb').read()
        else:
            decs[n] = lzss.decompress(open(src, 'rb').read())
            open(dst, 'wb').write(decs[n])
    for n in sorted(os.listdir(xdir)):
        if n not in decs and n.upper().endswith('.X'):
            log.warn('Original_Files/X/%s has no CSV in Translation/X; it is not built' % n)
    log('  %d files' % len(decs))

    # ------------------------------------------------------------ 3. layout
    log('\n[3/8] Fitting the text into the windows (Tools/x_text_layout.py)')
    user = {}
    for n in names:
        try:
            user[n] = LAY.read_csv(os.path.join(csv_dir, n + '.csv'))
        except Exception as e:
            errors.append('Translation/X/%s.csv: %s' % (n, e))
    met = LAY.Metrics(widths)
    vals = [LAY.blank(r.get('new_text', '')) for rs in user.values() for r in rs if r.get('type') in ('name', 'pool')]
    try:
        met.names_px = max(met.px(v) for v in vals) if vals else 102
    except ValueError as e:
        errors.append('a name: %s' % e)
    log('  widest name or item name (%%S): %d px' % met.names_px)
    lay_dir = os.path.join(TMP, 'X_layout')
    os.makedirs(lay_dir, exist_ok=True)
    laid = {}
    for n in names:
        if n not in user or n not in decs:
            continue
        try:
            rows, warns = LAY.layout(n, decs[n], user[n], met)
        except (ValueError, INS.XError) as e:
            errors.append(str(e)); continue
        for w in warns:
            log.warn(w)
        LAY.write_csv(os.path.join(lay_dir, n + '.csv'), LAY.LAYOUT_FIELDS, rows)
        laid[n] = rows
    if errors:
        for e in errors:
            log('ERROR: ' + e)
        return 1
    log('  %d files laid out' % len(laid))

    # ------------------------------------------------------------ dictionary + 1216.FNT
    dict_path = os.path.join(TR, 'dictionary.txt')
    if '--new-dictionary' in sys.argv:
        import x_dictionary_build
        log('\n  --new-dictionary: choosing a new dictionary from the laid-out text (Tools/x_dictionary_build.py)')
        if os.path.exists(dict_path):
            shutil.copyfile(dict_path, os.path.join(TMP, 'dictionary_previous.txt'))
        n_ent, raw, packed = x_dictionary_build.build_from_rows([laid[n] for n in names], dict_path)
        log('  wrote Translation/dictionary.txt: %d entries, text %d -> %d bytes (the old one is in '
            'Build/tmp/dictionary_previous.txt)' % (n_ent, raw, packed))
    try:
        dictionary = INS.read_dictionary(dict_path)
        fnt = DIC.apply(open(os.path.join(asm_out, '1216_nodict.FNT'), 'rb').read(), dictionary)
    except INS.XError as e:
        log('ERROR: %s' % e); return 1
    open(os.path.join(OUT, '1216.FNT'), 'wb').write(fnt)
    log('  1216.FNT: font, printer code and the %d-entry dictionary (Tools/fnt_dictionary.py)' % len(dictionary))

    # ------------------------------------------------------------ 4. insert + compress
    log('\n[4/8] Inserting the text and compressing (Tools/x_text_insert.py, Tools/lzss.py)')
    out_dec = os.path.join(TMP, 'X_dec')
    os.makedirs(out_dec, exist_ok=True)
    pairs = []
    for n in names:
        try:
            data, warns = INS.insert(decs[n], laid[n], dictionary, n)
        except INS.XError as e:
            errors.append(str(e)); continue
        for w in warns:
            log.warn(w)
        open(os.path.join(out_dec, n + '.dec'), 'wb').write(data)
        pairs.append((data, os.path.join(OUT, n)))
    if errors:
        for e in errors:
            log('ERROR: ' + e)
        return 1
    compress_many(pairs, log)
    log('  %d .X files written' % len(pairs))

    # ------------------------------------------------------------ 5. map labels
    log('\n[5/8] Map labels (Translation/SY/*.bmp -> .SY, Tools/sy_bmp.py)')
    import sy_bmp
    sydir = os.path.join(TR, 'SY')
    sy_dec = os.path.join(TMP, 'SY_dec')
    os.makedirs(sy_dec, exist_ok=True)
    sy_pairs = []
    for f in sorted(os.listdir(sydir)):
        if not f.lower().endswith('.bmp'):
            continue
        n = f[:-4].upper() + '.SY'
        orig = os.path.join(ORIG, 'SY', n)
        if not os.path.exists(orig):
            errors.append('Translation/SY/%s: there is no Original_Files/SY/%s to take the icon, palette and '
                          'frame count from' % (f, n)); continue
        try:
            data, warns = sy_bmp.from_bmp(os.path.join(sydir, f), sy_bmp.load_original(open(orig, 'rb').read()), f)
        except sy_bmp.SYError as e:
            errors.append(str(e)); continue
        for w in warns:
            log.warn(w)
        open(os.path.join(sy_dec, n + '.dec'), 'wb').write(data)
        sy_pairs.append((data, os.path.join(OUT, n)))
    if errors:
        for e in errors:
            log('ERROR: ' + e)
        return 1
    compress_many(sy_pairs, log)
    log('  %d .SY files written' % len(sy_pairs))

    # ------------------------------------------------------------ 6. movies
    log('\n[6/8] Movie subtitles (Translation/AV_Subtitles -> .AV, Tools/av_subtitle_burn.py)')
    for n in av_missing:
        log.warn('Translation/AV_Subtitles has subtitles for %s, but Original_Files/AV/%s is missing; skipped' % (n, n))
    if avj:
        cache = os.path.join(TMP, 'av_cache')
        os.makedirs(cache, exist_ok=True)
        tool = hashlib.sha1(open(os.path.join(HERE, 'av_subtitle_burn.py'), 'rb').read() +
                            open(os.path.join(HERE, 'fonts', 'Inter-Bold.otf'), 'rb').read()).hexdigest()
        todo = []
        keys = {}
        for src, srt, name in avj:
            h = hashlib.sha1()
            h.update(tool.encode())
            with open(src, 'rb') as f:
                for chunk in iter(lambda: f.read(1 << 20), b''):
                    h.update(chunk)
            h.update(open(srt, 'rb').read())
            c = os.path.join(cache, h.hexdigest() + '.AV')
            keys[name] = c
            if not os.path.exists(c):
                todo.append((src, srt, c))
        if todo:
            log('  subtitling %d movie(s)%s...' % (len(todo), ' in parallel' if len(todo) > 1 else ''))
            try:
                if len(todo) > 1:
                    import multiprocessing
                    with multiprocessing.Pool(max(1, min(len(todo), os.cpu_count() or 2))) as pool:
                        res = list(pool.imap_unordered(av_job, todo))
                else:
                    res = [av_job(todo[0])]
            except (ValueError, RuntimeError) as e:
                log('ERROR: movie subtitles: %s' % e); return 1
            for name, colour, n in sorted(res):
                if n == 0:
                    log.warn('%s: no subtitle falls on a picture of the movie' % name)
                elif colour != 'white':
                    log.warn('%s: no free palette slot for white in every subtitled frame; the text is %s' % (name, colour))
        for src, srt, name in avj:
            shutil.copyfile(keys[name], os.path.join(OUT, name))
        log('  %d movies written' % len(avj))
    else:
        log('  no movies to subtitle (Original_Files/AV holds no .AV with a matching .srt)')
    if errors:
        for e in errors:
            log('ERROR: ' + e)
        return 1

    # ------------------------------------------------------------ 7. opening credits
    log('\n[7/8] Opening credit screens (Translation/Credits -> PLAY.TSK, Tools/bmp2play.py)')
    play = os.path.join(ORIG, 'PLAY.TSK')
    cdir = os.path.join(TR, 'Credits')
    screens = ['credits1_original_work.bmp', 'credits2_cast1.bmp', 'credits3_cast2.bmp',
               'credits4_theme_songs.bmp', 'credits5_copyright.bmp']
    if not os.path.exists(play):
        log.warn('Original_Files/PLAY.TSK is missing; the credit screens are not built')
    else:
        miss = [b for b in screens if not os.path.exists(os.path.join(cdir, b))]
        if miss:
            log('ERROR: Translation/Credits is missing ' + ', '.join(miss)); return 1
        env = dict(os.environ, PYTHONIOENCODING='utf-8')
        r = subprocess.run([sys.executable, os.path.join(HERE, 'bmp2play.py'), play, os.path.join(OUT, 'PLAY.TSK')] +
                           [os.path.join(cdir, b) for b in screens],
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env)
        for line in r.stdout.decode('utf-8', errors='replace').splitlines():
            log('  ' + line.replace(ROOT + os.sep, ''))
        if r.returncode:
            p = os.path.join(OUT, 'PLAY.TSK')
            if os.path.exists(p):
                os.remove(p)
            log('ERROR: bmp2play.py failed (see above)'); return 1

    # ------------------------------------------------------------ 8. title screen
    log('\n[8/8] Title screen text (Translation/Title_Screen/bg_text.txt -> START.BG, Tools/bg_text.py)')
    bg = os.path.join(ORIG, 'START.BG')
    txt = os.path.join(TR, 'Title_Screen', 'bg_text.txt')
    if not os.path.exists(bg):
        log.warn('Original_Files/START.BG is missing; the title screen is not built')
    elif not os.path.exists(txt):
        log.warn('Translation/Title_Screen/bg_text.txt is missing; the title screen is not built')
    else:
        env = dict(os.environ, PYTHONIOENCODING='utf-8')
        r = subprocess.run([sys.executable, os.path.join(HERE, 'bg_text.py'), bg, txt,
                            '-o', os.path.join(OUT, 'START.BG'), '--preview', os.path.join(TMP, 'START_preview.png')],
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env, cwd=os.path.dirname(txt))
        for line in r.stdout.decode('utf-8', errors='replace').splitlines():
            line = line.replace(ROOT + os.sep, '')
            if line.startswith('warning:'):
                log.warn('START.BG: ' + line[8:].strip())
            else:
                log('  ' + line)
        if r.returncode:
            p = os.path.join(OUT, 'START.BG')
            if os.path.exists(p):
                os.remove(p)
            log('ERROR: bg_text.py failed (see above)'); return 1

    log('\nDone in %.0f s: %d files in Build/Patch_Out, %d warning(s).' % (time.time() - t0, len(os.listdir(OUT)),
                                                                          log.warnings))
    return 0


if __name__ == '__main__':
    try:
        rc = main()
    except Exception:
        traceback.print_exc()
        try:
            with open(LOG_PATH, 'a', encoding='utf-8') as f:
                f.write('\nERROR: unexpected failure\n' + traceback.format_exc())
        except OSError:
            pass
        rc = 1
    sys.exit(rc)
