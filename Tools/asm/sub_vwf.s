; ================================================================================================
;  Record of Lodoss War (Sega CD) - variable-width dialogue renderer, SUB CPU part
;  Lives in the data appended to the 12x16 font file (1216.FNT), loaded by the sub program at $15000.
;  Replaces command 6 (the old "draw a pair of Shift-JIS characters").
;
;  File layout (sub-CPU addresses; file offset = address - $15000):
;    $15000  96 glyphs x 24 bytes: ASCII $20-$7F, 12x16, 1 bit per pixel, rows packed MSB first
;            (all 96 come from Translation/font/rpg_dialogue.bin; Tools/vwf_asm_patch.py puts them in front)
;    $15900  header  "VWF1", line width in pixels, gap between characters
;    $15910  width table, 96 bytes (pixels used by each glyph; the advance is width + gap)
;    $15970  DICTIONARY, 256 entries x 2 bytes, indexed by the code byte (entry for byte b at $15970+2*b,
;            file offset $0970+2*b).  Each entry holds the two ASCII characters the byte stands for
;            ($00 in the second byte = only one character).  Assembled empty; Tools/fnt_dictionary.py
;            fills it from Translation/dictionary.txt.
;    $15B70  nibble table, then the code below
;    $17000  work area (not in the file): line bitmap, pending queue, history, variables
;
;  Protocol (command 6).  Main CPU -> sub:  $FF8012 = text byte (0 = nothing new, just continue)
;                                            $FF8014 = flags: bit 0 new line, bit 1 new message, bit 2 measure only
;                                            $FF8016 = colour (low byte: high nibble text, low nibble background)
;                         sub -> Main CPU:  $FF8024 = first tile column (high byte), number of columns (low byte)
;                                            $FF8026 = bit 0 call again, bit 1 start a new line first, bit 2 a character was drawn
;                                            Word RAM $0C0000 (Main $200000): the columns, 64 bytes each
;                                            (top tile then bottom tile), at most 3 columns = 192 bytes.
; ================================================================================================

GLYPHS  equ $15000
LINEBUF equ $17000              ; 30 columns x 64 bytes (tile column = top tile, bottom tile)
PEND    equ $17780              ; pending characters (128 bytes)
HISTC   equ $17800              ; characters on the current line (128 bytes)
HISTX   equ $17880              ; their x positions (128 words)
VARS    equ $17980
V_PENDN equ 0
V_HISTN equ 2
V_PEN   equ 4
V_DLO   equ 6                   ; dirty (not yet sent) columns DLO..DHI, empty when DLO > DHI
V_DHI   equ 8
V_WRAP  equ 10                  ; the line is finished; the Main CPU must start a new one
V_MEAS  equ 12                  ; measure only: no pixels, no Word RAM copy
V_FG    equ 16                  ; text colour repeated in all 8 nibbles
V_BG    equ 20                  ; background colour repeated in all 8 nibbles
NCOLS   equ 30
LASTCOL equ 28

ENSURE  equ $11712              ; Sub_EnsureWordRam (sub program)
FLIP    equ $116B8              ; Sub_FlipWordRam
DONE    equ $10668              ; Sub_CommandDone
C_IN    equ $FF8012
C_FLAGS equ $FF8014
C_COL   equ $FF8016
C_RES   equ $FF8024
C_STAT  equ $FF8026
WRAM    equ $0C0000

        org $15900
        dc.b "VWF1"
MAXPX:  dc.w 216                ; line width in pixels (27 tiles, as the old 9 pairs of 12-pixel characters)
GAP:    dc.w 1                  ; blank pixels between characters
        dc.w 0,0,0,0
WIDTHS: ds.b 96                 ; filled by the build script
DICT:   ds.b 512                ; dictionary (empty)
NIBTAB: dc.w $0000,$000F,$00F0,$00FF,$0F00,$0F0F,$0FF0,$0FFF
        dc.w $F000,$F00F,$F0F0,$F0FF,$FF00,$FF0F,$FFF0,$FFFF

; ------------------------------------------------------------------------------------------------
; Command 6 entry (the sub program's command table branches here)
; ------------------------------------------------------------------------------------------------
Cmd6:
        jsr     ENSURE                  ; take the Word RAM bank (as the old command did)
        tst.b   $FF8020                 ; ownership error?
        beq.s   .ok
        jmp     DONE
.ok:    lea     VARS,a6
        moveq   #0,d7                   ; d7 = status bits for the Main CPU
        moveq   #0,d0
        move.b  C_COL+1,d0
        move.w  d0,d1
        lsr.w   #4,d1
        bsr.w   Fill                    ; text colour
        move.l  d2,V_FG(a6)
        move.w  d0,d1
        bsr.w   Fill                    ; background colour
        move.l  d2,V_BG(a6)
        move.w  C_FLAGS,d0
        move.w  d0,d1
        andi.w  #4,d1
        move.w  d1,V_MEAS(a6)
        btst    #1,d0                   ; new message: forget anything pending
        beq.s   .nomsg
        clr.w   V_PENDN(a6)
.nomsg: andi.w  #3,d0                   ; new line (or new message): clear the line bitmap
        beq.s   .noline
        bsr.w   ClearLine
.noline:
        move.w  C_IN,d0
        andi.w  #$FF,d0
        beq.s   .nobyte
        bsr.w   Decode                  ; text byte -> one or two pending characters
.nobyte:
        move.w  V_DLO(a6),d0
        cmp.w   V_DHI(a6),d0
        ble.s   .send                   ; columns still waiting to be sent: send them first
        tst.w   V_WRAP(a6)
        bne.s   .send
        tst.w   V_PENDN(a6)
        beq.s   .send
        bsr.w   DrawOne                 ; draw (or wrap before) the next pending character
.send:  bsr.w   SendCols
        move.w  V_DLO(a6),d0
        cmp.w   V_DHI(a6),d0
        ble.s   .more
        tst.w   V_WRAP(a6)
        beq.s   .nowrap
        bset    #1,d7                   ; line finished: Main CPU starts a new line, then calls again
        bra.s   .stat
.nowrap:
        tst.w   V_PENDN(a6)
        beq.s   .stat
.more:  bset    #0,d7                   ; more to do: call again with byte 0
.stat:  move.w  d7,C_STAT
        jsr     FLIP                    ; give the Word RAM bank back to the Main CPU
        jmp     DONE

; d1 = colour nibble -> d2 = nibble repeated 8 times
Fill:   andi.w  #$F,d1
        move.w  d1,d2
        lsl.w   #4,d2
        or.w    d1,d2
        move.w  d2,d1
        lsl.w   #8,d1
        or.w    d1,d2
        move.w  d2,d1
        swap    d2
        move.w  d1,d2
        rts

; clear the line bitmap to the background colour and reset the line state
ClearLine:
        lea     LINEBUF,a0
        move.l  V_BG(a6),d0
        move.w  #(NCOLS*64/4)-1,d1
.c:     move.l  d0,(a0)+
        dbf     d1,.c
        clr.w   V_PEN(a6)
        clr.w   V_HISTN(a6)
        clr.w   V_WRAP(a6)
        move.w  #$7F,V_DLO(a6)
        move.w  #-1,V_DHI(a6)
        rts

; d0 = text byte (1-255) -> pending characters.  $20-$7F print as themselves, any other byte is a
; dictionary code standing for the two characters in its entry.
Decode: cmpi.w  #$20,d0
        bcs.s   .dict
        cmpi.w  #$80,d0
        bcs.s   Push
.dict:  lea     DICT,a0
        add.w   d0,d0
        adda.w  d0,a0
        moveq   #0,d0
        move.b  (a0)+,d0
        beq.s   .r
        bsr.s   Push
        moveq   #0,d0
        move.b  (a0),d0
        beq.s   .r
        bra.s   Push
.r:     rts

; append character d0 to the pending queue (only $20-$7F are accepted)
Push:   cmpi.w  #$20,d0
        bcs.s   .x
        cmpi.w  #$80,d0
        bcc.s   .x
        move.w  V_PENDN(a6),d1
        cmpi.w  #127,d1
        bcc.s   .x
        lea     PEND,a1
        move.b  d0,0(a1,d1.w)
        addq.w  #1,V_PENDN(a6)
.x:     rts

; remove the first pending character
PopPend:
        move.w  V_PENDN(a6),d1
        beq.s   .r
        subq.w  #1,d1
        move.w  d1,V_PENDN(a6)
        lea     PEND,a1
        bra.s   .t
.l:     move.b  1(a1),(a1)+
.t:     dbf     d1,.l
.r:     rts

; add tile column d1 to the dirty range
DirtyCol:
        cmpi.w  #LASTCOL,d1
        bls.s   .ok
        moveq   #LASTCOL,d1
.ok:    cmp.w   V_DLO(a6),d1
        bge.s   .1
        move.w  d1,V_DLO(a6)
.1:     cmp.w   V_DHI(a6),d1
        ble.s   .2
        move.w  d1,V_DHI(a6)
.2:     rts

; ------------------------------------------------------------------------------------------------
; DrawOne: draw the first pending character, or end the line if it does not fit.
; A character that does not fit ends the line.  If it is a space it is dropped.  Otherwise the
; partial word after the last space on the line is erased and put back in front of the pending
; characters, so it starts the next line (word wrap).  A word with no space before it on the line is
; broken where it stands.
; ------------------------------------------------------------------------------------------------
DrawOne:
        lea     PEND,a1
        moveq   #0,d0
        move.b  (a1),d0                 ; d0 = character
        lea     WIDTHS-$20,a0
        moveq   #0,d2
        move.b  0(a0,d0.w),d2           ; d2 = width in pixels
        move.w  V_PEN(a6),d3            ; d3 = x
        move.w  d3,d1
        add.w   d2,d1
        cmp.w   MAXPX,d1
        bls.w   .fits
        tst.w   d3
        beq.w   .fits                   ; empty line: draw it anyway
        move.w  #1,V_WRAP(a6)
        cmpi.b  #$20,d0
        bne.s   .word
        bra.w   PopPend                 ; a space at the end of a line is dropped
.word:  move.w  V_HISTN(a6),d4          ; find the last space on the line
        lea     HISTC,a2
        move.w  d4,d5
.find:  subq.w  #1,d5
        bmi.s   .none
        cmpi.b  #$20,0(a2,d5.w)
        bne.s   .find
        move.w  d4,d6                   ; d6 = characters after the space
        sub.w   d5,d6
        subq.w  #1,d6
        beq.s   .erase
        move.w  V_PENDN(a6),d1          ; make room at the front of the queue
        move.w  d1,d2
        add.w   d6,d2
        cmpi.w  #128,d2
        bcc.s   .erase                  ; (cannot happen with a 216-pixel line)
        lea     PEND,a1
        bra.s   .sh2
.sh:    move.b  0(a1,d1.w),d2
        move.w  d1,d3
        add.w   d6,d3
        move.b  d2,0(a1,d3.w)
.sh2:   subq.w  #1,d1
        bpl.s   .sh
        lea     1(a2,d5.w),a3           ; copy the carried characters to the front
        move.w  d6,d1
        subq.w  #1,d1
.cp:    move.b  (a3)+,(a1)+
        dbf     d1,.cp
        add.w   d6,V_PENDN(a6)
.erase: lea     HISTX,a3
        move.w  d5,d1
        add.w   d1,d1
        move.w  0(a3,d1.w),d0           ; x of the space
        move.w  V_PEN(a6),d1
        subq.w  #1,d1                   ; last pixel used
        move.w  d0,V_PEN(a6)
        move.w  d5,V_HISTN(a6)
        cmp.w   d0,d1
        blt.s   .none
        bra.w   Erase
.none:  rts
.fits:  move.w  V_HISTN(a6),d4          ; remember the character and its position
        cmpi.w  #127,d4
        bcc.s   .nohist
        lea     HISTC,a2
        move.b  d0,0(a2,d4.w)
        lea     HISTX,a3
        add.w   d4,d4
        move.w  d3,0(a3,d4.w)
        addq.w  #1,V_HISTN(a6)
.nohist:
        tst.w   V_MEAS(a6)
        bne.s   .nodraw
        bsr.w   DrawGlyph
.nodraw:
        move.w  d3,d1
        lsr.w   #3,d1
        bsr.w   DirtyCol
        move.w  d3,d1
        add.w   d2,d1
        subq.w  #1,d1
        lsr.w   #3,d1
        bsr.w   DirtyCol
        add.w   d2,d3
        add.w   GAP,d3
        move.w  d3,V_PEN(a6)
        bset    #2,d7
        bra.w   PopPend

; ------------------------------------------------------------------------------------------------
; DrawGlyph: OR the text colour into the line bitmap where glyph d0 has set pixels, at x = d3.
; Each 12-pixel row becomes a 48-bit nibble mask (3 table look-ups), shifted to the pixel position
; and applied to up to 3 consecutive tile columns: long = (long & ~mask) | (textcolour & mask).
; ------------------------------------------------------------------------------------------------
DrawGlyph:
        movem.l d0-d7/a0-a4,-(a7)
        subi.w  #$20,d0
        mulu.w  #24,d0
        lea     GLYPHS,a0
        adda.w  d0,a0                   ; a0 -> glyph
        move.w  d3,d4
        andi.w  #7,d4
        lsl.w   #2,d4                   ; d4 = shift in bits (4 per pixel)
        moveq   #32,d5
        sub.w   d4,d5                   ; d5 = 32 - shift
        lea     LINEBUF,a1
        move.w  d3,d0
        lsr.w   #3,d0
        lsl.w   #6,d0
        adda.w  d0,a1                   ; a1 -> first tile column
        lea     NIBTAB,a2
        move.l  V_FG(a6),d6
        moveq   #0,d7                   ; d7 = row
.row:   move.w  d7,d0                   ; byte offset of the row = 3*y/2
        add.w   d0,d0
        add.w   d7,d0
        lsr.w   #1,d0
        moveq   #0,d1
        move.b  0(a0,d0.w),d1
        lsl.w   #8,d1
        move.b  1(a0,d0.w),d1
        btst    #0,d7
        bne.s   .odd
        lsr.w   #4,d1                   ; even row: top 12 bits
        bra.s   .got
.odd:   andi.w  #$FFF,d1                ; odd row: low 12 bits
.got:   move.w  d1,d0                   ; build M0 (pixels 0-7) in d2, M1 (pixels 8-11) in d3
        lsr.w   #7,d0
        andi.w  #$1E,d0
        move.w  0(a2,d0.w),d2
        swap    d2
        move.w  d1,d0
        lsr.w   #3,d0
        andi.w  #$1E,d0
        move.w  0(a2,d0.w),d2
        move.w  d1,d0
        add.w   d0,d0
        andi.w  #$1E,d0
        move.w  0(a2,d0.w),d3
        swap    d3
        clr.w   d3
        move.w  d7,d0                   ; a3 -> this row in the first column
        andi.w  #8,d0
        lsl.w   #2,d0
        movea.l a1,a3
        adda.w  d0,a3
        move.w  d7,d0
        andi.w  #7,d0
        lsl.w   #2,d0
        adda.w  d0,a3
        move.l  d2,d0                   ; column 0: M0 >> s
        lsr.l   d4,d0
        bsr.s   .apply
        lea     64(a3),a3
        move.l  d2,d0                   ; column 1: (M0 << (32-s)) | (M1 >> s)
        lsl.l   d5,d0
        move.l  d3,d1
        lsr.l   d4,d1
        or.l    d1,d0
        bsr.s   .apply
        lea     64(a3),a3
        move.l  d3,d0                   ; column 2: M1 << (32-s)
        lsl.l   d5,d0
        bsr.s   .apply
        addq.w  #1,d7
        cmpi.w  #16,d7
        bcs.w   .row
        movem.l (a7)+,d0-d7/a0-a4
        rts
.apply: tst.l   d0
        beq.s   .ar
        move.l  (a3),d1
        not.l   d0
        and.l   d0,d1
        not.l   d0
        and.l   d6,d0
        or.l    d0,d1
        move.l  d1,(a3)
.ar:    rts

; ------------------------------------------------------------------------------------------------
; Erase: fill pixels d0..d1 (x, inclusive) of the line with the background colour, mark the
; columns dirty.
; ------------------------------------------------------------------------------------------------
Erase:  movem.l d0-d7/a0-a1,-(a7)
        move.w  d0,d4                   ; d4 = x0
        move.w  d1,d5                   ; d5 = x1
        move.w  d4,d1
        lsr.w   #3,d1
        bsr.w   DirtyCol
        move.w  d5,d1
        lsr.w   #3,d1
        bsr.w   DirtyCol
        tst.w   V_MEAS(a6)
        bne.s   .done
        move.l  V_BG(a6),d6
.col:   cmp.w   d5,d4
        bgt.s   .done
        move.w  d4,d0                   ; first pixel in this column
        andi.w  #7,d0
        move.w  d4,d1                   ; last pixel in this column = min(x1, column end)
        ori.w   #7,d1
        cmp.w   d5,d1
        ble.s   .e1
        move.w  d5,d1
.e1:    move.w  d1,d3
        andi.w  #7,d3
        moveq   #-1,d2                  ; mask = nibbles d0..d3
        lsl.w   #2,d0
        lsr.l   d0,d2
        moveq   #-1,d0
        moveq   #7,d7
        sub.w   d3,d7
        lsl.w   #2,d7
        lsl.l   d7,d0
        and.l   d0,d2
        move.w  d4,d0
        lsr.w   #3,d0
        lsl.w   #6,d0
        lea     LINEBUF,a0
        adda.w  d0,a0
        moveq   #15,d3                  ; 16 rows (top tile, then bottom tile)
        move.l  d2,d7
        not.l   d7
        and.l   d6,d2
.r:     move.l  (a0),d0
        and.l   d7,d0
        or.l    d2,d0
        move.l  d0,(a0)+
        dbf     d3,.r
        move.w  d1,d4
        addq.w  #1,d4
        bra.s   .col
.done:  movem.l (a7)+,d0-d7/a0-a1
        rts

; ------------------------------------------------------------------------------------------------
; SendCols: copy up to 3 dirty columns to Word RAM and report them in $FF8024
; ------------------------------------------------------------------------------------------------
SendCols:
        move.w  V_DLO(a6),d0
        move.w  V_DHI(a6),d1
        cmp.w   d1,d0
        ble.s   .have
        clr.w   C_RES
        rts
.have:  sub.w   d0,d1
        addq.w  #1,d1
        cmpi.w  #3,d1
        bls.s   .n
        moveq   #3,d1
.n:     move.w  d0,d2
        lsl.w   #8,d2
        or.w    d1,d2
        move.w  d2,C_RES
        tst.w   V_MEAS(a6)
        bne.s   .nocopy
        lea     LINEBUF,a0
        move.w  d0,d2
        lsl.w   #6,d2
        adda.w  d2,a0
        lea     WRAM,a1
        move.w  d1,d2
        lsl.w   #4,d2
        subq.w  #1,d2
.c:     move.l  (a0)+,(a1)+
        dbf     d2,.c
.nocopy:
        add.w   d1,d0
        move.w  d0,V_DLO(a6)
        cmp.w   V_DHI(a6),d0
        ble.s   .r
        move.w  #$7F,V_DLO(a6)
        move.w  #-1,V_DHI(a6)
.r:     rts
CodeEnd:
