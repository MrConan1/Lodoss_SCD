@echo off
rem build_lodoss_patches.bat - builds every patched file of the English translation of
rem Record of Lodoss War (Sega CD) into Build\Patch_Out.  Double-click it.
rem
rem   Reads   Original_Files\   the untouched Japanese files
rem           Translation\      English text, font, map labels, subtitles, credit screens, title text
rem   Writes  Build\Patch_Out\  121 .X, 57 .SY, MSTART.BIN, SSTART.BIN, 1216.FNT, 14 .AV, PLAY.TSK, START.BG
rem           Build\build_log.txt  (warnings included)
rem
rem   Options (from a command prompt):  build_lodoss_patches.bat --clean
rem                                     build_lodoss_patches.bat --new-dictionary
rem   Needs Python 3.8 or later (python.org) and, once:  py -m pip install numpy pillow
setlocal
cd /d "%~dp0"
set PY=
where py >nul 2>nul && set PY=py -3
if not defined PY (
    where python >nul 2>nul && set PY=python
)
if not defined PY (
    echo Python 3 was not found.  Install it from https://www.python.org and run this again.
    pause
    exit /b 1
)
%PY% "Tools\build_all.py" %*
if errorlevel 1 (
    echo.
    echo BUILD FAILED - see the ERROR lines above, or Build\build_log.txt
) else (
    echo.
    echo The patched files are in Build\Patch_Out
)
pause
