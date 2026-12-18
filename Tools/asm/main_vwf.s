; ================================================================================================
;  Record of Lodoss War (Sega CD) - variable-width dialogue printer, MAIN CPU part (patches MSTART.BIN)
;  MSTART.BIN file offset = Main RAM address - $FF0000 + $1AA4
;
;  Text format read by the printer (message buffer $FFE55C, work buffer $FFEE82, any string passed to
;  Print_String):  one byte per character.
;     $00         end of text
;     $01         %S  insert a name (next argument = index into the name pool $20E000/$20E400)
;     $02         %D  insert a number (next argument)
;     $03 / $04   %E / %F  insert argument 1 / argument 2 (as before)
;     $0A         new line
;     $1F         no-op (pads a text record to an even length)
;     $81 $8F     new line (the separator the script's TEXT command inserts between records)
;     $20-$7F     ASCII character, printed in the 12x16 variable-width font
;     any other   dictionary code: printed as the two characters of its dictionary entry
;                 (codes $05-$09, $0B-$1E, $80, $82-$FF; the table is in 1216.FNT at offset $0970)
; ================================================================================================

Comm_RequestAndWaitAck equ $FF492A
Comm_WaitDone          equ $FF4946
Vdp_SetWriteAddr       equ $FF3C6A      ; d1 = VRAM address (d0 used)
Wait_VBlank            equ $FF61F2
Format_Number          equ $FF3AB8
SpellName              equ $FF773E      ; name of spell $9288 -> $EF82
T_Copy                 equ $FF26D0
T_Append               equ $FF26D8

; ------------------------------------------------------------------------------------------------
; Region A: $FF49A6-$FF4ABD (old Print_String, Print_Delay, Print_ExpandCodes)
; ------------------------------------------------------------------------------------------------
        org $FF49A6
Print_String:                           ; In: a0 text, d1 VRAM byte address of the first free tile,
        bsr.w   ExpandCodes             ;     d2 column, d3 row, d4 colour.  Out: d1 = next free tile address
Print_String_NoExpand:
        moveq   #0,d0                   ; d0 = 0: draw
PrintCore:
        movem.l d2-d7/a1-a6,-(a7)
        move.w  d0,-(a7)                ; mode: 0 draw, 4 measure only
        move.w  d2,$F988.w              ; start column
        move.w  d1,d5                   ; d5 = VRAM address of the current line's first tile
        moveq   #0,d6                   ; d6 = tile columns used on the current line
        moveq   #3,d7                   ; d7 = flags for the next command (new message + new line)
        moveq   #0,d2                   ; d2 = characters drawn since the last typewriter pause
.next:  moveq   #0,d0
        move.b  (a0)+,d0
        beq.s   .done
        cmpi.b  #$0A,d0
        beq.s   .nl
        cmpi.b  #$81,d0
        bne.s   .plain
        move.b  (a0)+,d0                ; $81 xx: two-byte control, $81 $8F = new line
        beq.s   .done
        cmpi.b  #$8F,d0
        beq.s   .nl
        bra.s   .next
.plain: cmpi.b  #$1F,d0                 ; padding
        beq.s   .next
        cmpi.b  #$04,d0                 ; $01-$04 left over (not expanded): ignore
        bls.s   .next
.send:  or.w    (a7),d7                 ; add the measure flag
        bsr.w   PrintCmd                ; returns the status bits in d1
        moveq   #0,d7
        btst    #1,d1
        bne.s   .wrap
        btst    #0,d1
        beq.s   .next
        moveq   #0,d0                   ; the sub CPU has more to do: continue
        bra.s   .send
.wrap:  bsr.s   .adv
        moveq   #0,d0
        bra.s   .send
.nl:    tst.w   d6                      ; nothing on this line yet: ignore (as the original printer)
        beq.s   .next
        bsr.s   .adv
        bra.s   .next
.adv:   move.w  d6,d1                   ; next line: tiles continue after the columns used
        lsl.w   #6,d1
        add.w   d1,d5
        moveq   #0,d6
        addq.w  #2,d3
        moveq   #1,d7
        rts
.done:  move.w  d6,d1
        lsl.w   #6,d1
        add.w   d5,d1                   ; d1 = first free tile after the text
        addq.l  #2,a7
        movem.l (a7)+,d2-d7/a1-a6
        rts

; Expand %S %D %E %F into the work buffer $FFEE82; out: a0 = $FFEE82
ExpandCodes:
        movem.l d0-d7/a1-a6,-(a7)
        lea     $EE82.w,a1
        lea     $90D6.w,a2              ; argument array
.l:     move.b  (a0)+,d0
        beq.s   .end
        cmpi.b  #$81,d0                 ; keep two-byte controls together
        bne.s   .c
        move.b  d0,(a1)+
        move.b  (a0)+,d0
        beq.s   .end
        bra.s   .copy
.c:     cmpi.b  #$04,d0
        bhi.s   .copy
        cmpi.b  #$01,d0
        beq.s   .name
        cmpi.b  #$02,d0
        bne.s   .ef
        move.l  (a2)+,d0                ; %D: next argument
        bra.s   .num
.ef:    subq.b  #3,d0                   ; %E -> 0, %F -> 1
        ext.w   d0
        lsl.w   #2,d0
        move.l  4(a2,d0.w),d0
.num:   bsr.w   Format_Number           ; ASCII digits at (a1)+
        bra.s   .l
.copy:  move.b  d0,(a1)+
        bra.s   .l
.name:  move.l  (a2)+,d0                ; %S: pool string
        add.w   d0,d0
        lea     $20E000,a3
        move.w  0(a3,d0.w),d0
        lea     $20E400,a3
        lea     0(a3,d0.w),a3
.s:     move.b  (a3)+,d0
        beq.s   .l
        move.b  d0,(a1)+
        bra.s   .s
.end:   clr.b   (a1)+
        clr.b   (a1)
        movem.l (a7)+,d0-d7/a1-a6
        lea     $EE82.w,a0
        rts
RegionA_End:

; ------------------------------------------------------------------------------------------------
; Region B: $FF4D26-$FF4EB5 (old Print_SkipTiles, Print_SendPair, Print_UploadPair)
; ------------------------------------------------------------------------------------------------
        org $FF4D26
Print_SkipTiles:                        ; menu: advance d1 past the tiles string a0 would use, draw nothing
        movem.l d0/d2-d7/a0-a6,-(a7)
        bsr.w   ExpandCodes
        moveq   #4,d0
        bsr.w   PrintCore
        movem.l (a7)+,d0/d2-d7/a0-a6
        rts

; send one command 6 and handle its result.  In: d0 byte, d7 flags, d4 colour.  Out: d1 status bits
PrintCmd:
        movem.l d0/d3-d4/d7/a0-a1,-(a7)
        lea     $A12000,a1
        move.w  d0,$12(a1)
        move.w  d7,$14(a1)
        move.w  d4,$16(a1)
        move.b  #6,$10(a1)
        bsr.w   Comm_RequestAndWaitAck
        bsr.w   Comm_WaitDone
        move.w  $26(a1),-(a7)           ; status
        move.w  $24(a1),d0              ; first column (high byte), number of columns (low byte)
        btst    #2,d7
        bne.s   .noup                   ; measuring: columns are only counted
        moveq   #0,d1
        move.b  d0,d1
        beq.s   .cnt
        lsr.w   #8,d0
        bsr.s   Upload
        bra.s   .cnt
.noup:  moveq   #0,d1
        move.b  d0,d1
        beq.s   .cnt
        lsr.w   #8,d0
        add.w   d0,d1
        cmp.w   d6,d1
        bls.s   .cnt
        move.w  d1,d6
.cnt:   move.w  (a7)+,d1
        btst    #2,d7
        bne.s   .r
        btst    #2,d1                   ; a character was drawn: typewriter pacing every 2 characters
        beq.s   .r
        addq.w  #1,d2
        cmpi.w  #2,d2
        bcs.s   .r
        moveq   #0,d2
        bsr.s   Print_Delay
.r:     movem.l (a7)+,d0/d3-d4/d7/a0-a1
        rts

; typewriter pacing: 5 frames (2 when the fast flag $F734 is set), nothing when $F732 = 0
Print_Delay:
        tst.b   $F732.w
        beq.s   .r
        tst.b   $F734.w
        bne.s   .f
        bsr.w   Wait_VBlank
        bsr.w   Wait_VBlank
        bsr.w   Wait_VBlank
.f:     bsr.w   Wait_VBlank
        bsr.w   Wait_VBlank
.r:     rts

; copy d1 tile columns (first column d0) from Word RAM $200000 to VRAM and write the name table.
; Tiles of a line: column c = tiles at d5 + c*64 (top) and d5 + c*64 + 32 (bottom).
Upload: movem.l d0-d4/a0-a1,-(a7)
        move.w  d0,d2                   ; d2 = first column
        move.w  d1,d4                   ; d4 = number of columns
        add.w   d2,d1
        cmp.w   d6,d1
        bls.s   .u1
        move.w  d1,d6                   ; columns used on this line
.u1:    move.w  d2,d1
        lsl.w   #6,d1
        add.w   d5,d1                   ; VRAM address of the first tile
        move.w  d1,-(a7)
        bsr.w   Vdp_SetWriteAddr
        lea     $200000,a0
        lea     $C00000,a1
        move.w  d4,d0
        lsl.w   #4,d0
        subq.w  #1,d0
.cp:    move.l  (a0)+,(a1)
        dbf     d0,.cp
        move.w  d3,d1                   ; name-table address = (row*64 + start column + column) * 2
        lsl.w   #6,d1
        add.w   $F988.w,d1
        add.w   d2,d1
        add.w   d1,d1
        move.w  (a7)+,d2
        lsr.w   #5,d2
        ori.w   #$E000,d2               ; tile number, priority, palette 3 (as the original)
        bsr.s   .row                    ; top row: even tiles
        addi.w  #$80,d1
        addq.w  #1,d2                   ; bottom row: odd tiles
        bsr.s   .row
        movem.l (a7)+,d0-d4/a0-a1
        rts
.row:   bsr.w   Vdp_SetWriteAddr
        move.w  d4,d0
        subq.w  #1,d0
        move.w  d2,-(a7)
.c:     move.w  d2,(a1)
        addq.w  #2,d2
        dbf     d0,.c
        move.w  (a7)+,d2
        rts
RegionB_End:

; ------------------------------------------------------------------------------------------------
; Name conversion $FF4ABE (battle names): copy a name slot / spell name (ASCII, padded with spaces)
; to $EF82 without the trailing spaces.  The katakana table it used ($FF4B32) is no longer needed.
; ------------------------------------------------------------------------------------------------
        org $FF4ABE
NameConv:
        movem.l a2/a1/a0/d1/d0,-(a7)
        lea     $EF82.w,a2
        movea.l a2,a1                   ; a1 = end of the text without trailing spaces
        moveq   #22,d1                  ; at most 23 characters
.l:     move.b  (a0)+,d0
        beq.s   .e
        move.b  d0,(a2)+
        cmpi.b  #$20,d0
        beq.s   .sp
        movea.l a2,a1
.sp:    dbf     d1,.l
.e:     clr.b   (a1)
        movem.l (a7)+,d0-d1/a0-a2
        rts
NameConv_End:

; ------------------------------------------------------------------------------------------------
; Format_Number now writes ASCII digits, one byte each
; ------------------------------------------------------------------------------------------------
        org $FF3AF4
        addq.l  #2,a1                   ; right-aligned entry: skip 2 characters (was 2 words)
        org $FF3AFA
        addq.l  #1,a1                   ; skip 1 character
        org $FF3B6A
        addi.b  #$30,d0                 ; digit -> "0".."9"
        move.b  d0,(a1)+
        nop
        nop

; ------------------------------------------------------------------------------------------------
; Byte versions of the two string helpers used by the battle messages (same size and entry points)
; ------------------------------------------------------------------------------------------------
        org $FF26D0
        move.b  (a0)+,(a1)+             ; T_Copy: copy a0 to a1, a1 left on the terminator
        bne.s   T_Copy
        subq.l  #1,a1
        rts
.app:   tst.b   (a1)                    ; T_Append ($FF26D8): find the end of a1, then copy
        beq.s   .a2
        addq.l  #1,a1
        bra.s   .app
.a2:    move.b  (a0)+,(a1)+
        bne.s   .a2
        subq.l  #1,a1
        rts

; ------------------------------------------------------------------------------------------------
; Battle messages ($FF2458-$FF25E3), rebuilt in English.  The dispatcher calls are re-pointed below.
;   prefix:  "<attacker> attacks!" / "<attacker> casts <SPELL>!"  then a new line
;   heal:    "<target> recovers <n> LP."  /  "<target> and the others recover."
;   damage:  "<target> takes <n> damage." /  "<target> and the others take damage."
;   failure: "<attacker>'s attack failed." / "<attacker>'s spell failed."
; ------------------------------------------------------------------------------------------------
        org $FF2458
B_Heal: bsr.s   B_Prefix
        tst.b   $EDDC.w
        beq.s   B_Ret
        lea     $EDDC.w,a0
        bsr.s   B_Add
        cmpi.w  #1,$FA32.w
        beq.s   .one
        lea     S_HealAll(pc),a0
        bra.s   B_Add
.one:   lea     S_Recovers(pc),a0
        bsr.s   B_Add
        lea     $EDFC.w,a0
        bsr.s   B_Add
        lea     S_LP(pc),a0
B_Add:  lea     $EE1C.w,a1
        bra.w   T_Append
B_Ret:  rts
B_Prefix:
        lea     $EDBC.w,a0
        lea     $EE1C.w,a1
        bsr.w   T_Copy
        tst.w   $9288.w
        bne.s   .sp
        lea     S_Attacks(pc),a0
        bra.s   B_Add
.sp:    lea     S_Casts(pc),a0
        bsr.s   B_Add
        bsr.w   SpellName
        lea     $EF82.w,a0
        bsr.s   B_Add
        lea     S_Bang(pc),a0
        bra.s   B_Add
B_Damage:
        bsr.w   B_Prefix
        tst.b   $EDDC.w
        beq.w   B_Ret
        lea     $EDDC.w,a0
        bsr.w   B_Add
        cmpi.w  #1,$FA32.w
        beq.s   .one
        lea     S_HurtAll(pc),a0
        bra.w   B_Add
.one:   lea     S_Takes(pc),a0
        bsr.w   B_Add
        lea     $EDFC.w,a0
        bsr.w   B_Add
        lea     S_Damage(pc),a0
        bra.w   B_Add
B_Fail: lea     $EDBC.w,a0
        lea     $EE1C.w,a1
        bsr.w   T_Copy
        lea     S_AtkFail(pc),a0
        tst.b   $FA10.w
        beq.w   B_Add
        lea     S_MagFail(pc),a0
        bra.w   B_Add
S_Attacks:  dc.b " attacks!",10,0
S_Casts:    dc.b " casts ",0
S_Bang:     dc.b "!",10,0
S_Recovers: dc.b " recovers ",0
S_LP:       dc.b " LP.",0
S_HealAll:  dc.b " and the others recover.",0
S_Takes:    dc.b " takes ",0
S_Damage:   dc.b " damage.",0
S_HurtAll:  dc.b " and the others take damage.",0
S_AtkFail:  dc.b "'s attack failed.",0
S_MagFail:  dc.b "'s spell failed.",0
        even
Battle_End:

        org $FF23A2                     ; dispatcher case 0 (damage) - was left pointing at the old $FF2524
        bsr.w   B_Damage
        org $FF23A8                     ; dispatcher: damage / failure / prefix only / heal
        bsr.w   B_Damage
        org $FF23AE
        bsr.w   B_Fail
        org $FF23B4
        bsr.w   B_Prefix
        org $FF23BA
        bsr.w   B_Heal

; ------------------------------------------------------------------------------------------------
; Messages printed by resident code
; ------------------------------------------------------------------------------------------------
        org $FF1712
        dc.b "Select a file.     ",0    ; was "ファイルを選んで下さい" (24 bytes available)
                                        ; trailing spaces cover "Checking files..." (TITLE.X), printed
                                        ; just before into the same tiles at VRAM $1420 (13 tile columns)
        org $FF172A
        dc.b "Data is damaged.",0       ; was "データが壊れています" (22 bytes available)
                                        ; 14 tile columns: covers "Checking files...", ends at $17A0
                                        ; (the window plane starts at $1800)
        org $FF261A
        dc.b "Not enough MP.",0         ; was "ＭＰが足りません" (18 bytes available)
