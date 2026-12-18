; ================================================================================================
;  Record of Lodoss War (Sega CD) - 8x8 text path for English (patches MSTART.BIN, main CPU)
;
;  The status screen, the HUD, the party list and the list menus print byte strings with ready-made
;  8x8 tiles (Print8x8_ByteString, $FF3C1C).  The tiles (SYSFONT) cover ASCII $20-$5C only.
;  1. Print8x8_ByteString now folds a-z to A-Z, prints $5D-$7F (no tile) as a space and skips the
;     $1F pad byte.  Half-width katakana ($80-$FF) still print as before.
;  2. PoolName_ToBytes ($FF3A14) no longer converts Shift-JIS katakana with the 95-entry table at
;     $FF4BA6 (that table and Kana_ToHalfWidth are unused now; this code lives in the table's space).
;     The pool strings ($20E000 index / $20E400 strings, filled by script command $2F in STARTUP.X)
;     are ASCII now, so they are copied byte for byte, $1F skipped, at most N bytes, where N is the
;     width of the template field being filled: 9 (character name), 22 (equipment line), 13 (item
;     list column).  The old entry $FF3A14 jumps to the copy with no practical limit.
; ================================================================================================

        org $FF4BA6
PoolCap9:                               ; status screen: character name field (9 cells)
        move.w  #9,-(a7)
        bra.s   PoolCopy
PoolCap13:                              ; status screen: item list column (12 cells, see PoolItem)
        bra.w   PoolItem
PoolCap22:                              ; status screen: equipment line (22 cells)
        move.w  #22,-(a7)
        bra.s   PoolCopy
PoolCapAny:                             ; old entry point $FF3A14
        move.w  #255,-(a7)
PoolCopy:                               ; In: d0 = pool string number, a0 = destination, (sp) = limit
        movem.l d0-d1/a0/a3,-(a7)       ; Out: nothing (no terminator written, a0 unchanged)
        move.w  16(a7),d1               ; limit word (just above the 4 saved longs)
        add.w   d0,d0
        lea     $0020E000,a3            ; index table
        move.w  0(a3,d0.w),d0
        lea     $0020E400,a3            ; string pool
        lea     0(a3,d0.w),a3
.copy:  move.b  (a3)+,d0
        beq.s   .end
        cmpi.b  #$1F,d0                 ; pad byte
        beq.s   .copy
        move.b  d0,(a0)+
        subq.w  #1,d1
        bne.s   .copy
.end:   movem.l (a7)+,d0-d1/a0/a3
        addq.l  #2,a7                   ; drop the limit word
        rts

P8Loop:                                 ; continuation of Print8x8_ByteString from $FF3C50
.next:  moveq   #0,d0                   ; d1 = $E760 (ASCII cell base), d2 = $E71C, a1 = VDP data port
        move.b  (a0)+,d0
        beq.s   .end
        bmi.s   .kana
        cmpi.b  #$1F,d0                 ; pad byte: nothing
        beq.s   .next
        cmpi.b  #$61,d0
        bcs.s   .chk
        cmpi.b  #$7B,d0
        bcc.s   .blank
        subi.b  #$20,d0                 ; a-z -> A-Z
.chk:   cmpi.b  #$5D,d0
        bcs.s   .put
.blank: moveq   #$20,d0                 ; ] ^ _ ` { | } ~ $7F: no tile, print a space
.put:   add.w   d1,d0
        move.w  d0,(a1)
        bra.s   .next
.kana:  add.w   d2,d0                   ; half-width katakana as before
        move.w  d0,(a1)
        bra.s   .next
.end:   movem.l (a7)+,d1-d2/a1
        rts
;  Item list columns: 12 cells (the right column's 13th cell would be the template line's terminator,
;  the left one's is under the item cursor).  Names longer than 12 are shortened here only (dialogue and
;  the equipment lines keep the full name): table entries first, otherwise a space before + or - is
;  dropped and "Sword" becomes "Swd"; anything still longer is cut at 12.
PoolItem:                               ; In: d0 = pool string number, a0 = destination
        movem.l d0-d2/a1-a3,-(a7)
        lea     AbbrTab,a1
.find:  move.b  (a1)+,d1                ; entry: pool number, 12 bytes (0-padded); 0 ends the table
        beq.w   .rule
        cmp.b   d0,d1
        beq.s   .tab
        lea     12(a1),a1
        bra.s   .find
.tab:   moveq   #11,d2
.tc:    move.b  (a1)+,d1
        beq.w   .done
        move.b  d1,(a0)+
        dbf     d2,.tc
        bra.w   .done
.rule:  add.w   d0,d0
        lea     $0020E000,a3            ; index table
        move.w  0(a3,d0.w),d0
        lea     $0020E400,a3            ; string pool
        lea     0(a3,d0.w),a3
        movea.l a3,a2
        moveq   #0,d2                   ; d2 = length without pad bytes
.cnt:   move.b  (a2)+,d1
        beq.s   .go
        cmpi.b  #$1F,d1
        beq.s   .cnt
        addq.w  #1,d2
        bra.s   .cnt
.go:    moveq   #12,d0                  ; cells left
.copy:  move.b  (a3)+,d1
        beq.s   .done
        cmpi.b  #$1F,d1
        beq.s   .copy
        cmpi.w  #12,d2
        ble.s   .put                    ; fits: copy as is
        cmpi.b  #$20,d1
        bne.s   .sw
        cmpi.b  #$2B,(a3)               ; ' +' -> '+'
        beq.s   .copy
        cmpi.b  #$2D,(a3)               ; ' -' -> '-'
        beq.s   .copy
        bra.s   .put
.sw:    cmpi.b  #$53,d1                 ; "Sword" -> "Swd"
        bne.s   .put
        cmpi.b  #$77,(a3)
        bne.s   .put
        cmpi.b  #$6F,1(a3)
        bne.s   .put
        cmpi.b  #$72,2(a3)
        bne.s   .put
        cmpi.b  #$64,3(a3)
        bne.s   .put
        move.b  d1,(a0)+
        move.b  #$77,(a0)+
        addq.l  #3,a3                   ; the 'd' is copied next
        subq.w  #2,d0
        bra.s   .copy
.put:   move.b  d1,(a0)+
        subq.w  #1,d0
        bne.s   .copy
.done:  movem.l (a7)+,d0-d2/a1-a3
        rts
AbbrTab:                                ; pool number, 12-byte status-screen name
        dc.b    67,"Lthr Armor",0,0
        dc.b    97,"Res. Ring+1",0
        dc.b    98,"Res. Ring+2",0
        dc.b    100,"Spd. Boots+1"
        dc.b    101,"Spd. Boots+2"
        dc.b    0
        even
Status_End:

        org $FF3A14
        bra.w   PoolCapAny

        org $FF3C50
        bra.w   P8Loop
