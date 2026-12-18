; ==============================================================================================================
;  DIALOGUE / MESSAGE TEXT PRINTING ROUTINES  -  Sega Mega-CD (Sega CD) game "Record of Lodoss War"
;  Annotated Motorola 68000 listing, reconstructed from two memory dumps of the running game
; ==============================================================================================================
;
;  SOURCES
;    cpu0.bin  : 16 MB image of the Mega Drive / Mega-CD MAIN 68000 address space (BIOS, Program RAM window, Word RAM, Main RAM)
;    scd.bin   : 16 MB image of the Sega CD SUB 68000 address space (Program RAM $000000-$07FFFF, Word RAM, gate array $FF8000)
;    025_X.dec : the decompressed scene overlay 025.X, which the dump shows loaded at $201000 (Word RAM, Main CPU view)
;    1216.FNT  : the dialogue font, 12 x 16 pixels, 1 bit per pixel, found in the sub-CPU RAM at $15000
;
;  HOW THE LISTING WAS MADE
;    A small 68000 disassembler was written for this work. Addresses, bytes and mnemonics come straight from the dumps; the labels
;    and comments are the result of analysis. Local labels look like .Lxxxxxx (the address of the branch target). The behaviour of
;    the hand-off between the two CPUs was cross-checked against the dumps themselves: the 192-byte glyph buffer at $200000, the comm
;    registers $A12010..$A12016 (command 6, "da", "!", colour $008B) and the font-generator registers all agree with the code.
;
;  OVERVIEW OF THE PIPELINE  (details in the white paper)
;
;     script text record "00 26 n <n words>"                       (inside the .X file)
;              |  Script_Cmd26_Text         appends the words to the message buffer $FFE55C, $818F between lines
;              v
;     script call $13 / $31  (Call13_ShowMessage)   draws the window frame, then TRAP #15 function $17 / $2D
;              |
;              v
;     Print_String (Main RAM, $FF49A6)       expands %S %D %E %F, then walks the string TWO characters at a time
;              |            for each pair:
;              |  Print_SendPair   --> comm registers $A12010..$A12016, command 6, handshake via $A1200E / $A1200F
;              |                                   |
;              |                                   v        (Sega CD sub-CPU)
;              |                         Sub_Cmd06_DrawPair: glyph lookup (Sub_GlyphIndex), font at $15000 (24 bytes per glyph),
;              |                         Sega CD FONT GENERATOR expands 1 bit -> 4 bits per pixel, 192 bytes written to Word RAM,
;              |                         Word RAM bank swapped to the Main CPU
;              |                                   |
;              v                                   v
;     Print_UploadPair   reads the 192 bytes from $200000, re-orders them into 6 VDP tiles, writes them to VRAM, writes 6 name-table cells
;              |
;              v
;     column += 3, VRAM tile address += $C0; 9 pairs (18 characters) per line; next line = row + 2 tile rows
;
;  MEMORY AND REGISTER CONVENTIONS USED BELOW
;    Main CPU address space (the Main CPU sees):          Sub CPU address space (the Sega CD CPU sees):
;      $200000-$21FFFF  Word RAM bank (1M mode)             $0C0000-$0DFFFF  Word RAM bank (1M mode), same RAM after a bank swap
;      $201000          start of the loaded .X file         $015000          font file 1216.FNT (3190 glyphs, 24 bytes each)
;      $FF0000-$FFFFFF  Main RAM                            $0132A2          table of 3192 character codes (word each, 0-terminated)
;      $A12000-$A1203F  Sega CD gate array registers        $FF8000-$FF81FF  gate array registers (the other side of the same ones)
;      $C00000/$C00004  VDP data / control port             $FF804C-$FF8057  FONT GENERATOR: colour, input bits, 8 bytes of output
;
;    Main RAM variables used by the text code:
;      $FFE55C  message buffer (words, zero terminated)          $FFEE82  work buffer after format-code expansion
;      $FF90D6  argument array for %S %D %E %F (longs)           $FFF988  start column of the current print
;      $FFF732  typewriter flag (non-zero = wait after each pair) $FFF734  fast flag (shorter waits)
;      $FFE558  script base address (long)                        $FF913A  script offset (word)       $FFE54C  last command word
;      $FF90B6..$FF90C5  window rectangle (4 longs: x, y, w = interior width in tiles, h = text lines)               $FF90C8  VRAM byte address of the first text tile (word)
;      $FFEBE4 / $FFEC04 / $FFEC24 / $FFEC44   32-byte staging buffers for tile pieces B, C, D, E
;      $FFF026  save buffer for the name-table cells under an open window         $FFFA34  saved lock flag (TRAP #12/#13)
;      $0020E000 / $0020E400  index table / string pool for %S names (in Word RAM, inside the .X overlay area)
;
;    Comm registers (Main CPU address / sub-CPU address):  $A12010/$FF8010 command byte, $A12012/$FF8012 character 1,
;      $A12014/$FF8014 character 2, $A12016/$FF8016 font colour word; $A1200E bit 0 / $FF800E bit 0 request flag (Main -> Sub);
;      $A1200F bit 0 / $FF800F bit 0 busy flag (Sub -> Main); $FF8020 status byte written by the sub-CPU.
;
;    FONT COLOUR WORD: low byte only. High nibble = colour index used for set (1) font pixels, low nibble = colour index for clear (0)
;      pixels. $8B = text colour 8 on background colour $B (normal), $9B = colour 9 on $B (highlighted menu entry), $80 = colour 8 on 0.
;
;  CONTENTS
;    PART 1  Main CPU, script layer  (code inside the .X overlay)            1.1 - 1.8
;    PART 2  Main CPU, system layer  (resident code in Main RAM)             2.1 - 2.9
;    PART 3  Sega CD sub CPU         (sub program in Program RAM)            3.1 - 3.9
;    PART 4  Main CPU, window frame  (opens, draws and closes the dialogue window)  4.1 - 4.16
;    PART 5  Main CPU, second text path: byte strings drawn with 8x8 tiles (menus)    5.1
;

; ============================================================================================
; 1.1  SCRIPT VM: FETCH / DISPATCH LOOP        (inside the loaded .X file, file offset $0010)
; The scene scripts in the .X files are byte-code. This loop reads one 16-bit command word, uses its LOW byte as the
; command number and jumps through the BRA.W table at $201060 (Script_Cmd_Table). The HIGH byte of the word selects how
; the operand is read (see Script_GetOperandPtr). Text records are command $26, "call" is command $27.
;
; State (Main RAM):  $FFE558 = script base address (long)   $FF913A = script offset ("PC", word)   $FFE54C = last command
; ============================================================================================

Script_VM_Loop:
201010  20 78 e5 58              movea.l $E558.w,a0                 ; A0 = base address of the running script ($0020470A common script, $00207D0A scene script; set from the .X header)
201014  70 00                    moveq #0,d0                        ; clear D0 so the later 32-bit add works
201016  30 38 91 3a              move.w $913A.w,d0                  ; D0 = script program counter (byte offset from the script base)
20101A  d1 c0                    adda.l d0,a0                       ; A0 = address of the next command word
20101C  54 78 91 3a              addq.w #2,$913A.w                  ; advance the script PC past the command word
201020  30 10                    move.w (a0),d0                     ; D0 = command word (high byte = operand mode, low byte = command number)
201022  31 c0 e5 4c              move.w d0,$E54C.w                  ; remember the full word; Script_GetOperandPtr reads the operand mode from it
201026  02 40 00 ff              andi.w #$FF,d0                     ; D0 = command number 0..255
20102A  e5 48                    lsl.w #2,d0                        ; x4: the dispatch table has one 4-byte BRA.W per command
20102C  4e bb 00 32              jsr $32(pc,d0.w)                   ; call the handler: table address = $20102E + $32 = $201060 (Script_Cmd_Table)
201030  60 de                    bra.s Script_VM_Loop               ; next command (the loop never ends by itself; scripts end by changing $FFE558/$FF913A)

; ============================================================================================
; 1.2  SCRIPT VM: FETCH ONE INLINE WORD
; Returns the next 16-bit word of the script in D0.w and advances the script PC. Used by the text command to read the
; word count and every text word. (Requires D0.high = 0, which is true when called from the VM loop.)
; ============================================================================================

Script_FetchWord:
20112C  20 78 e5 58              movea.l $E558.w,a0                 ; A0 = script base
201130  30 38 91 3a              move.w $913A.w,d0                  ; D0.w = script PC
201134  30 30 08 00              move.w $0(a0,d0.l),d0              ; D0.w = word at (base + PC)
201138  54 78 91 3a              addq.w #2,$913A.w                  ; PC += 2
20113C  4e 75                    rts                                ; return D0.w = word

; ============================================================================================
; 1.3  SCRIPT COMMAND $26: TEXT RECORD        (script: 00 26 <count> <count words of text>)
; Appends one line of text to the MESSAGE BUFFER at $FFFFE55C (an array of 16-bit words ending with a zero word).
; Each record is one display line. If the buffer already holds text, the word $818F is inserted first; the printer
; treats $818F as "start a new line", so a message made of several records is printed as several lines.
; The words are copied unchanged: Shift-JIS double-byte codes, or the ASCII pair of a format code such as "%D" ($2544).
; ============================================================================================

Script_Cmd26_Text:
2017F2  61 00 f9 38              bsr.w Script_FetchWord             ; D0 = word count n that follows the command word
2017F6  32 00                    move.w d0,d1                       ; D1 = n
2017F8  53 41                    subq.w #1,d1                       ; D1 = n-1 (loop counter for DBF)
2017FA  43 f8 e5 5c              lea $E55C.w,a1                     ; A1 = message buffer ($FFFFE55C)
2017FE  4a 51                    tst.w (a1)                         ; is the buffer empty (first word zero)?
201800  67 0c                    beq.s .L20180E                     ; empty: copy straight to the start, no separator
.L201802:
201802  4a 51                    tst.w (a1)                         ; search for the terminating zero word:
201804  67 04                    beq.s .L20180A                     ;   found the end
201806  54 89                    addq.l #2,a1                       ;   not yet: A1 += 2
201808  60 f8                    bra.s .L201802
.L20180A:
20180A  32 fc 81 8f              move.w #$818F,(a1)+                ; buffer already had a line: write the line separator $818F
.L20180E:
20180E  61 00 f9 1c              bsr.w Script_FetchWord             ; D0 = next text word from the script
201812  32 c0                    move.w d0,(a1)+                    ; append it to the message buffer
201814  51 c9 ff f8              dbf d1,.L20180E                    ; repeat for all n words
201818  42 91                    clr.l (a1)                         ; terminate: two zero words (long clear)
20181A  4e 75                    rts                                ; done; control returns to Script_VM_Loop

; ============================================================================================
; 1.4  SCRIPT COMMAND $27: CALL ENGINE FUNCTION #n
; The operand is a 32-bit function number n. Handler n is reached through the BRA.W table at $20182A (Script_Call_Table).
; Display calls used by dialogue: n = $13 -> Call13_ShowMessage, n = $31 -> Call31_ShowMessageB (both below).
; ============================================================================================

Script_Cmd27_Call:
20181C  61 00 f9 44              bsr.w Script_GetOperandPtr         ; A0 -> the operand (read according to the operand mode in the command high byte)
201820  20 10                    move.l (a0),d0                     ; D0 = function number n (32-bit operand)
201822  e5 48                    lsl.w #2,d0                        ; x4: 4 bytes per table entry
201824  4e bb 00 04              jsr $4(pc,d0.w)                    ; jump through the table at $20182A (= $201826 + 4)
201828  4e 75                    rts                                ; return to the VM loop

; ============================================================================================
; 1.5  ENGINE STRINGS: APPEND A LEA-REFERENCED STRING TO THE MESSAGE BUFFER
; Engine code (menus, status, shop...) keeps its text as literals inside the code and does:
;         lea   <string>,a2      ; 45F9 <abs.l>     (30 such strings per .X file)
;         jsr   Msg_AppendString  or  Msg_AppendAndFlush
; The literal is a run of 16-bit words ending with a zero word. This copies it onto the end of the message buffer using the
; same convention as the script TEXT command ($818F separator when the buffer is not empty).
; ============================================================================================

Msg_AppendAndFlush:
2028F8  48 e7 ff fe              movem.l a6/a5/a4/a3/a2/a1/a0/d7/d6/d5/d4/d3/d2/d1/d0,-(a7) ; save all registers
2028FC  4e b9 00 20 29 0e        jsr Msg_AppendString               ; append the string at A2 to the message buffer
202902  4e b9 00 20 2c 98        jsr Msg_FlushToSlot                ; move the buffer into the next 32-byte menu line slot and clear it (Msg_FlushToSlot)
202908  4c df 7f ff              movem.l (a7)+,d0-d7/a0-a6          ; restore registers
20290C  4e 75                    rts                                ; return

Msg_AppendString:
20290E  48 e7 ff fe              movem.l a6/a5/a4/a3/a2/a1/a0/d7/d6/d5/d4/d3/d2/d1/d0,-(a7) ; save all registers
202912  43 f8 e5 5c              lea $E55C.w,a1                     ; A1 = message buffer
202916  4a 51                    tst.w (a1)                         ; buffer empty?
202918  67 0c                    beq.s .L202926                     ; yes: copy straight to the start, no separator
.L20291A:
20291A  4a 51                    tst.w (a1)                         ; find the terminating zero word:
20291C  67 04                    beq.s .L202922                     ;   found
20291E  54 89                    addq.l #2,a1                       ;   not yet: A1 += 2
202920  60 f8                    bra.s .L20291A                     ;   loop
.L202922:
202922  32 fc 81 8f              move.w #$818F,(a1)+                ; buffer already holds a line: write the line separator $818F
.L202926:
202926  32 da                    move.w (a2)+,(a1)+                 ; copy the literal word by word...
202928  66 fc                    bne.s .L202926                     ; ...until the zero terminator has been copied (the flags come from the moved word)
20292A  42 91                    clr.l (a1)                         ; one more zero long after the string
20292C  4c df 7f ff              movem.l (a7)+,d0-d7/a0-a6          ; restore registers
202930  4e 75                    rts                                ; return

; ============================================================================================
; 1.6  ENGINE STRINGS: MOVE THE MESSAGE BUFFER INTO A 32-BYTE MENU LINE SLOT
; Slot table: $00202CEE + n*32 (12 slots), slot counter at $00202E6E. A slot therefore holds at most 15 characters + terminator.
; The slot pointer table at $00201CBE is passed to the menu trap, which prints the lines through Print_String.
; ============================================================================================

Msg_FlushToSlot:
202C98  43 f8 e5 5c              lea $E55C.w,a1                     ; A1 = message buffer
202C9C  45 f9 00 20 2c ee        lea $00202CEE.l,a2                 ; A2 = slot table base
202CA2  30 39 00 20 2e 6e        move.w $00202E6E.l,d0              ; D0 = current slot number
202CA8  eb 48                    lsl.w #5,d0                        ; D0 *= 32 (slot size)
202CAA  d4 c0                    adda.w d0,a2                       ; A2 -> this slot
.L202CAC:
202CAC  34 d9                    move.w (a1)+,(a2)+                 ; copy words until the zero terminator has been copied
202CAE  66 fc                    bne.s .L202CAC
202CB0  42 9a                    clr.l (a2)+                        ; terminator long after the text
202CB2  52 79 00 20 2e 6e        addq.w #1,$00202E6E.l              ; next slot number
202CB8  42 b8 e5 5c              clr.l $E55C.w                      ; empty the message buffer for the next message
202CBC  4e 75                    rts

; ============================================================================================
; 1.7  SHOW A MESSAGE IN A WINDOW:   script call $13 / $31 / no-frame variant
; These are what the dialogue script calls ($27 with operand $13 or $31) after the TEXT records have filled $FFE55C.
; Window geometry lives in Main RAM:  $FF90B6..$FF90C5 = 4 longs: x, y, w, h   $FF90B8/$FF90BC = x / y low words   $FF90C8 = VRAM
; byte address of the first text tile. TRAP #15 function $16 draws the window frame, then function $17 (typewriter) or
; $2D (instant) prints the buffer. D4 is the font colour word: low nibble = background colour, high nibble = text colour.
; ============================================================================================

Call13_ShowMessage:
202E9E  48 e7 ff fe              movem.l a6/a5/a4/a3/a2/a1/a0/d7/d6/d5/d4/d3/d2/d1/d0,-(a7) ; save all registers
202EA2  61 00 00 96              bsr.w Win_SetupFromRect            ; draw the window frame first (Win_SetupFromRect -> TRAP #15 fn $16)
202EA6  3f 38 80 0e              move.w $800E.w,-(a7)               ; save the flag word at $FF800E
202EAA  50 f8 80 0e              st $800E.w                         ; set it to $FFFF while printing
202EAE  38 3c 00 8b              move.w #$8B,d4                     ; D4 = font colour: $8B = text colour 8, background colour $B
202EB2  4e b9 00 20 2f 24        jsr Msg_LoadPrintParams            ; load A0/D1/D2/D3 (message, VRAM address, column, row)
202EB8  30 3c 00 17              move.w #$17,d0                     ; function $17 = print message, typewriter style
202EBC  4e 4f                    trap #15                           ; TRAP #15 -> Trap15_Dispatch -> Trap17_PrintTypewriter
202EBE  42 b8 e5 5c              clr.l $E55C.w                      ; empty the message buffer
202EC2  31 df 80 0e              move.w (a7)+,$800E.w               ; restore the flag word
202EC6  4c df 7f ff              movem.l (a7)+,d0-d7/a0-a6          ; restore registers
202ECA  4e 75                    rts

Call31_ShowMessageB:
202ECC  48 e7 ff fe              movem.l a6/a5/a4/a3/a2/a1/a0/d7/d6/d5/d4/d3/d2/d1/d0,-(a7) ; (call $31) same as call $13 but ...
202ED0  61 00 00 68              bsr.w Win_SetupFromRect
202ED4  3f 38 80 0e              move.w $800E.w,-(a7)
202ED8  50 f8 80 0e              st $800E.w
202EDC  38 3c 00 8b              move.w #$8B,d4
202EE0  4e b9 00 20 2f 24        jsr Msg_LoadPrintParams
202EE6  30 3c 00 2d              move.w #$2D,d0                     ; ... uses function $2D = print message instantly (no typewriter delay)
202EEA  4e 4f                    trap #15
202EEC  42 b8 e5 5c              clr.l $E55C.w
202EF0  31 df 80 0e              move.w (a7)+,$800E.w
202EF4  4c df 7f ff              movem.l (a7)+,d0-d7/a0-a6
202EF8  4e 75                    rts

Call_ShowMessageNoFrame:
202EFA  48 e7 ff fe              movem.l a6/a5/a4/a3/a2/a1/a0/d7/d6/d5/d4/d3/d2/d1/d0,-(a7) ; (variant) no window frame; colour $80 = text colour 8 on background 0 (transparent)
202EFE  3f 38 80 0e              move.w $800E.w,-(a7)
202F02  50 f8 80 0e              st $800E.w
202F06  38 3c 00 80              move.w #$80,d4
202F0A  4e b9 00 20 2f 24        jsr Msg_LoadPrintParams
202F10  30 3c 00 2d              move.w #$2D,d0
202F14  4e 4f                    trap #15
202F16  42 b8 e5 5c              clr.l $E55C.w
202F1A  31 df 80 0e              move.w (a7)+,$800E.w
202F1E  4c df 7f ff              movem.l (a7)+,d0-d7/a0-a6
202F22  4e 75                    rts

Msg_LoadPrintParams:
202F24  41 f8 e5 5c              lea $E55C.w,a0                     ; Msg_LoadPrintParams: A0 = message buffer
202F28  32 38 90 c8              move.w $90C8.w,d1                  ; D1 = VRAM byte address of the first text tile
202F2C  34 38 90 b8              move.w $90B8.w,d2                  ; D2 = window column
202F30  52 42                    addq.w #1,d2                       ; +1: inside the frame
202F32  36 38 90 bc              move.w $90BC.w,d3                  ; D3 = window row
202F36  52 43                    addq.w #1,d3                       ; +1: inside the frame
202F38  4e 75                    rts

Win_SetupFromRect:
202F3A  43 f8 90 b6              lea $90B6.w,a1                     ; Win_SetupFromRect: A1 -> window rectangle
202F3E  22 19                    move.l (a1)+,d1                    ; D1 = x  (window column of the frame corner)
202F40  24 19                    move.l (a1)+,d2                    ; D2 = y  (window row of the frame corner)
202F42  26 19                    move.l (a1)+,d3                    ; D3 = w  (interior width in tiles)
202F44  28 19                    move.l (a1)+,d4                    ; D4 = h  (number of text lines; each is 2 tile rows)
202F46  30 3c 00 16              move.w #$16,d0                     ; function $16 = open the window (save background + draw frame, see part 4)
202F4A  4e 4f                    trap #15                           ; TRAP #15
202F4C  4e 75                    rts
202F4E  61 00 05 a0              bsr.w $2034F0
202F52  4e 75                    rts

; ============================================================================================
; 1.8  SCRIPT OPERANDS: Script_GetOperandPtr  (modes 0, 1 and 2)
; Called by commands that take an operand. The operand mode is bits 0-1 of the HIGH byte of the command word (saved at $FFE54C).
;     mode 0 : the next script word is a VARIABLE SLOT number; A0 = address of that variable (see the slot map below)
;     mode 1 : the next two script words are a 32-bit immediate value, copied to $FF927E; A0 = $FF927E
;     mode 2 : the next script word is a 16-bit immediate value, copied to $FF927E; A0 = $FF927E   (mode 3 not listed)
; Variable slot map for mode 0 (the code at $201292, not listed in full):
;     slot < $0E40            -> ($FFE554) + slot        (variables local to the running script)
;     $0E40 <= slot < $10D4   -> $FFFF8236 + slot         (global variables; slot $0E80 is $FF90B6, the window x value)
;     slot >= $10D4           -> $FF930A + (slot - $10D4)
; The five assignments "011D <imm32> 0E80/0E84/0E88/0E8C/0E90" that precede a message therefore set x, y, w, h and the VRAM
; text address ($FF90C6, low word $FF90C8) of the window.
; ============================================================================================

Script_GetOperandPtr:
201162  2f 00                    move.l d0,-(a7)                    ; save D0
201164  10 38 e5 4c              move.b $E54C.w,d0                  ; D0.b = high byte of the command word
201168  02 40 00 03              andi.w #$3,d0                      ; operand mode 0..3
20116C  e5 48                    lsl.w #2,d0                        ; x4: table of BRA.W
20116E  4e fb 00 02              jmp $2(pc,d0.w)                    ; jump to the mode handler
201172  60 00 00 0e              bra.w .L201182
201176  60 00 00 3c              bra.w .L2011B4
20117A  60 00 00 5a              bra.w .L2011D6
20117E  60 00 00 78              bra.w $2011F8
.L201182:
201182  42 78 e5 4e              clr.w $E54E.w                      ; (mode 0) clear a work word
201186  70 00                    moveq #0,d0                        ; D0 = 0
201188  20 78 e5 58              movea.l $E558.w,a0                 ; A0 = script base
20118C  30 38 91 3a              move.w $913A.w,d0                  ; D0 = script offset
201190  30 30 08 00              move.w $0(a0,d0.l),d0              ; D0.w = the variable slot number
201194  54 78 91 3a              addq.w #2,$913A.w                  ; advance the script offset
201198  0c 40 0e 40              cmpi.w #$E40,d0                    ; slot >= $0E40 ?
20119C  64 00 00 f4              bcc.w $201292                      ;   yes: global variable areas ($201292)
2011A0  0c 40 10 54              cmpi.w #$1054,d0                   ; slot >= $1054 ?
2011A4  64 00 00 fa              bcc.w $2012A0                      ;   yes: $2012A0
2011A8  20 78 e5 54              movea.l $E554.w,a0                 ; slot < $0E40: A0 = base of the local variable area
2011AC  41 f0 08 00              lea $0(a0,d0.l),a0                 ; A0 = address of the variable
2011B0  20 1f                    move.l (a7)+,d0                    ; restore D0
2011B2  4e 75                    rts                                ; return A0
.L2011B4:
2011B4  31 fc 00 01 e5 4e        move.w #$1,$E54E.w
2011BA  70 00                    moveq #0,d0
2011BC  20 78 e5 58              movea.l $E558.w,a0
2011C0  30 38 91 3a              move.w $913A.w,d0
2011C4  21 f0 08 00 92 7e        move.l $0(a0,d0.l),$927E.w
2011CA  58 78 91 3a              addq.w #4,$913A.w
2011CE  41 f8 92 7e              lea $927E.w,a0
2011D2  20 1f                    move.l (a7)+,d0
2011D4  4e 75                    rts
.L2011D6:
2011D6  31 fc 00 02 e5 4e        move.w #$2,$E54E.w
2011DC  70 00                    moveq #0,d0
2011DE  20 78 e5 58              movea.l $E558.w,a0
2011E2  30 38 91 3a              move.w $913A.w,d0
2011E6  31 f0 08 00 92 7e        move.w $0(a0,d0.l),$927E.w
2011EC  54 78 91 3a              addq.w #2,$913A.w
2011F0  41 f8 92 7e              lea $927E.w,a0
2011F4  20 1f                    move.l (a7)+,d0
2011F6  4e 75                    rts

; ============================================================================================
; 2.1  TRAP #15 SYSTEM-CALL DISPATCHER        (Main RAM, reached through the vector jump table at $FFFFFD72)
; D0.w = function number. Each function has a 4-byte BRA.W entry in the table at $FF1430. Relevant functions:
;     $16 window frame     $17 PRINT MESSAGE (typewriter)     $2D PRINT MESSAGE (instant)     $2F load a file by name
; ============================================================================================

Trap15_Dispatch:
FF1428  e5 48                    lsl.w #2,d0                        ; x4: one BRA.W per function
FF142A  4e bb 00 04              jsr $4(pc,d0.w)                    ; call the function through the table at $FF1430 (= $FF142C + 4)
FF142E  4e 73                    rte                                ; return from exception

; ============================================================================================
; 2.2  TRAP FUNCTIONS $17 / $2D : PRINT THE MESSAGE
; $F732 = "typewriter" flag. When non-zero, Print_UploadPair waits a few frames after each character pair (Print_Delay).
; Inputs: A0 = zero-terminated word string, D1 = VRAM byte address of first tile, D2 = column, D3 = row, D4 = colour word.
; ============================================================================================

Trap17_PrintTypewriter:
FF1EDE  50 f8 f7 32              st $F732.w                         ; typewriter ON ($F732 = $FF)
FF1EE2  61 00 2a c2              bsr.w Print_String                 ; print the string
FF1EE6  42 38 f7 32              clr.b $F732.w                      ; typewriter OFF
FF1EEA  4e 75                    rts                                ; return

Trap2D_PrintInstant:
FF1EEC  42 38 f7 32              clr.b $F732.w                      ; instant: typewriter OFF
FF1EF0  61 00 2a b4              bsr.w Print_String                 ; print the string
FF1EF4  42 38 f7 32              clr.b $F732.w                      ; make sure it is off
FF1EF8  4e 75                    rts                                ; return

; ============================================================================================
; 2.3  Print_String : THE MAIN-CPU TEXT PRINTER (two characters at a time)
; In : A0 = message (words, zero terminated), D1 = VRAM byte address of the next free text tile, D2 = first column (tile x),
;      D3 = first row (tile y), D4 = font colour word ($8B normal, $9B highlighted menu entry, $80 transparent background).
; Every glyph is 12 x 16 pixels. The printer works on PAIRS of characters = 24 x 16 pixels = 3 x 2 tiles:
;      * word 1 and word 2 of the pair go to the Sega CD in comm registers (Print_SendPair); the Sega CD renders the 24x16 bitmap
;      * Print_UploadPair copies the bitmap into VRAM tiles and writes the 6 name-table entries
;      * column += 3, tile address += $C0 (6 tiles); 9 pairs (18 characters) per line, then row += 2 and column restarts.
; $818F in the string means "new line". A line with an odd number of characters is padded with a full-width space ($8140).
; Registers used: D6 = "end of line after this pair" flag, D7 = pairs printed on the current line, $F988 = start column.
; ============================================================================================

Print_String:
FF49A6  61 00 00 98              bsr.w Print_ExpandCodes            ; expand %S %D %E %F codes into the work buffer; returns A0 = $FFEE82

Print_String_NoExpand:
FF49AA  31 c2 f9 88              move.w d2,$F988.w                  ; remember the start column for line wraps
FF49AE  48 e7 3f 7e              movem.l a6/a5/a4/a3/a2/a1/d7/d6/d5/d4/d3/d2,-(a7) ; save registers
FF49B2  7e 00                    moveq #0,d7                        ; D7 = 0 pairs on this line
.LFF49B4:
FF49B4  7c 00                    moveq #0,d6                        ; D6 = 0 (not the last pair of the line)
FF49B6  48 e7 60 00              movem.l d2/d1,-(a7)                ; save column (D2) and VRAM address (D1) for this pair
FF49BA  30 18                    move.w (a0)+,d0                    ; D0 = first character code of the pair
FF49BC  67 00 00 56              beq.w .LFF4A14                     ; zero = end of string
FF49C0  0c 40 81 8f              cmpi.w #$818F,d0                   ; $818F = new-line marker?
FF49C4  66 12                    bne.s .LFF49D8                     ; no: normal character
FF49C6  4c df 00 06              movem.l (a7)+,d1-d2                ; new line: restore D1/D2
FF49CA  4a 47                    tst.w d7                           ; nothing printed on this line yet?
FF49CC  67 e6                    beq.s .LFF49B4                     ;   yes: ignore the marker (no blank line)
FF49CE  7e 00                    moveq #0,d7                        ;   else start a new line: pairs = 0
FF49D0  34 38 f9 88              move.w $F988.w,d2                  ;   column = start column
FF49D4  54 43                    addq.w #2,d3                       ;   row += 2 (a text line is two tile rows high)
FF49D6  60 dc                    bra.s .LFF49B4
.LFF49D8:
FF49D8  32 18                    move.w (a0)+,d1                    ; D1 = second character code of the pair
FF49DA  67 0a                    beq.s .LFF49E6                     ; zero: string ended on an odd character
FF49DC  0c 41 81 8f              cmpi.w #$818F,d1                   ; $818F as second character?
FF49E0  67 02                    beq.s .LFF49E4                     ;   yes
FF49E2  60 06                    bra.s .LFF49EA                     ;   no: normal pair
.LFF49E4:
FF49E4  7c 01                    moveq #1,d6                        ; $818F second: this pair ends the line (D6 = 1)
.LFF49E6:
FF49E6  32 3c 81 40              move.w #$8140,d1                   ; replace the missing / marker character by a full-width space $8140
.LFF49EA:
FF49EA  34 04                    move.w d4,d2                       ; D2 = font colour word
FF49EC  61 00 03 5c              bsr.w Print_SendPair               ; send the pair to the Sega CD and wait for the 24x16 bitmap
FF49F0  4c df 00 06              movem.l (a7)+,d1-d2                ; restore D1 (VRAM address) and D2 (column)
FF49F4  61 00 03 7a              bsr.w Print_UploadPair             ; copy the bitmap to VRAM and write the name-table entries (D3 = row)
FF49F8  56 42                    addq.w #3,d2                       ; column += 3 tiles
FF49FA  06 41 00 c0              addi.w #$C0,d1                     ; VRAM address += $C0 (6 tiles x 32 bytes)
FF49FE  52 47                    addq.w #1,d7                       ; pairs on this line += 1
FF4A00  0c 47 00 09              cmpi.w #$9,d7                      ; 9 pairs = 18 characters: line is full
FF4A04  67 04                    beq.s .LFF4A0A                     ;   full: wrap
FF4A06  4a 46                    tst.w d6                           ; last pair of an explicit line?
FF4A08  67 aa                    beq.s .LFF49B4                     ;   no: continue the same line
.LFF4A0A:
FF4A0A  7e 00                    moveq #0,d7                        ; wrap: pairs = 0
FF4A0C  34 38 f9 88              move.w $F988.w,d2                  ; column = start column
FF4A10  54 43                    addq.w #2,d3                       ; row += 2
FF4A12  60 a0                    bra.s .LFF49B4                     ; continue with the next pair
.LFF4A14:
FF4A14  4c df 00 06              movem.l (a7)+,d1-d2                ; end of string: discard the saved D1/D2
FF4A18  4c df 7e fc              movem.l (a7)+,d2-d7/a1-a6          ; restore registers
FF4A1C  4e 75                    rts                                ; return

; ============================================================================================
; 2.4  Print_Delay : TYPEWRITER PACING (called after every pair by Print_UploadPair)
; If $F732 is zero (instant print) nothing happens. Otherwise the code waits 5 vertical blanks per pair, or only 2 when
; the fast flag $F734 is set (for example while a button is held).
; ============================================================================================

Print_Delay:
FF4A1E  4a 38 f7 32              tst.b $F732.w                      ; typewriter mode?
FF4A22  67 1a                    beq.s .LFF4A3E                     ; no: return immediately
FF4A24  4a 38 f7 34              tst.b $F734.w                      ; fast flag set?
FF4A28  66 0c                    bne.s .LFF4A36                     ; yes: only 2 waits
FF4A2A  61 00 17 c6              bsr.w Wait_VBlank                  ; wait 1 frame
FF4A2E  61 00 17 c2              bsr.w Wait_VBlank                  ; wait 1 frame
FF4A32  61 00 17 be              bsr.w Wait_VBlank                  ; wait 1 frame (3 frames in slow mode so far)
.LFF4A36:
FF4A36  61 00 17 ba              bsr.w Wait_VBlank                  ; wait 1 frame
FF4A3A  61 00 17 b6              bsr.w Wait_VBlank                  ; wait 1 frame
.LFF4A3E:
FF4A3E  4e 75                    rts                                ; return

; ============================================================================================
; 2.5  Print_ExpandCodes : COPY THE MESSAGE TO THE WORK BUFFER AND EXPAND FORMAT CODES
; In : A0 = message.  Out: A0 = $FFEE82 (work buffer, words, ends with two zero words).
; Format codes are single 16-bit words made of two ASCII characters:
;     $2553 "%S"  insert a name string: next long of the argument array $FF90D6 is an index into the table $0020E000 (words),
;                 which gives an offset into the string pool $0020E400. The pool string is copied BYTE by BYTE (Shift-JIS bytes in order).
;     $2544 "%D"  insert a number (argument 0, then advance)      $2545 "%E"  number from argument 1      $2546 "%F"  number from argument 2
;                 numbers become full-width digits (see Format_Number). Everything else is copied unchanged.
; ============================================================================================

Print_ExpandCodes:
FF4A40  48 e7 ff fe              movem.l a6/a5/a4/a3/a2/a1/a0/d7/d6/d5/d4/d3/d2/d1/d0,-(a7) ; save registers
FF4A44  43 f8 ee 82              lea $EE82.w,a1                     ; A1 = work buffer
FF4A48  45 f8 90 d6              lea $90D6.w,a2                     ; A2 = argument array (longs)
.LFF4A4C:
FF4A4C  30 18                    move.w (a0)+,d0                    ; D0 = next message word
FF4A4E  67 00 00 60              beq.w .LFF4AB0                     ; zero = end
FF4A52  0c 40 25 53              cmpi.w #$2553,d0                   ; "%S" ?
FF4A56  67 1c                    beq.s .LFF4A74
FF4A58  0c 40 25 44              cmpi.w #$2544,d0                   ; "%D" ?
FF4A5C  67 00 00 36              beq.w .LFF4A94
FF4A60  0c 40 25 45              cmpi.w #$2545,d0                   ; "%E" ?
FF4A64  67 00 00 36              beq.w .LFF4A9C
FF4A68  0c 40 25 46              cmpi.w #$2546,d0                   ; "%F" ?
FF4A6C  67 00 00 38              beq.w .LFF4AA6
FF4A70  32 c0                    move.w d0,(a1)+                    ; ordinary character: copy it
FF4A72  60 d8                    bra.s .LFF4A4C                     ; next word
.LFF4A74:
FF4A74  20 1a                    move.l (a2)+,d0                    ; %S: D0 = pool index (next argument)
FF4A76  d0 40                    add.w d0,d0                        ; x2: table of words
FF4A78  47 f9 00 20 e0 00        lea $0020E000.l,a3                 ; A3 = pool index table
FF4A7E  30 33 00 00              move.w $0(a3,d0.w),d0              ; D0 = offset of the string in the pool
FF4A82  47 f9 00 20 e4 00        lea $0020E400.l,a3                 ; A3 = string pool
FF4A88  47 f3 00 00              lea $0(a3,d0.w),a3                 ; A3 -> the string
.LFF4A8C:
FF4A8C  10 1b                    move.b (a3)+,d0                    ; next byte of the pool string
FF4A8E  67 bc                    beq.s .LFF4A4C                     ; zero byte: string finished
FF4A90  12 c0                    move.b d0,(a1)+                    ; copy the byte to the work buffer
FF4A92  60 f8                    bra.s .LFF4A8C
.LFF4A94:
FF4A94  20 1a                    move.l (a2)+,d0                    ; %D: D0 = argument (long)
FF4A96  61 00 f0 20              bsr.w Format_Number                ; convert to full-width digits at (A1)
FF4A9A  60 b0                    bra.s .LFF4A4C
.LFF4A9C:
FF4A9C  20 2a 00 04              move.l $4(a2),d0                   ; %E: argument at 4(A2)
FF4AA0  61 00 f0 16              bsr.w Format_Number
FF4AA4  60 a6                    bra.s .LFF4A4C
.LFF4AA6:
FF4AA6  20 2a 00 08              move.l $8(a2),d0                   ; %F: argument at 8(A2)
FF4AAA  61 00 f0 0c              bsr.w Format_Number
FF4AAE  60 9c                    bra.s .LFF4A4C
.LFF4AB0:
FF4AB0  42 59                    clr.w (a1)+                        ; terminate the work buffer with two zero words
FF4AB2  42 51                    clr.w (a1)
FF4AB4  4c df 7f ff              movem.l (a7)+,d0-d7/a0-a6          ; restore registers
FF4AB8  41 f8 ee 82              lea $EE82.w,a0                     ; return A0 = work buffer
FF4ABC  4e 75                    rts

; ============================================================================================
; 2.5b  Format_Number : D0 -> FULL-WIDTH DIGITS AT (A1)+     (used for %D %E %F)
; In : D0.l = number, A1 = output pointer (advanced past the digits).  Negative numbers are made positive; values above 999,999 are
; clamped to 999,999. Leading zeros are suppressed, the units digit is always written. Each digit is ONE WORD = $824F + digit
; ($824F = full-width "0" in Shift-JIS), so numbers look like normal full-width text. D7 = "a digit has been written" flag.
; The routine at $FF3B6A is the digit emitter; the helpers at $FF3B7C/$FF3B8C/$FF3B9C (not listed) extract the 10000s and 100000s digits.
; ============================================================================================

Format_Number:
FF3AB8  2f 00                    move.l d0,-(a7)                    ; save D0
FF3ABA  4a 80                    tst.l d0                           ; negative?
FF3ABC  6a 00 00 04              bpl.w .LFF3AC2                     ; no
FF3AC0  44 80                    neg.l d0                           ; yes: make it positive
.LFF3AC2:
FF3AC2  7e 00                    moveq #0,d7                        ; D7 = 0: no digit written yet
FF3AC4  0c 80 00 0f 42 3f        cmpi.l #$F423F,d0                  ; above 999,999 ($F423F)?
FF3ACA  64 00 00 06              bcc.w .LFF3AD2                     ; yes: clamp
FF3ACE  60 00 00 30              bra.w .LFF3B00                     ; no: extract digits
.LFF3AD2:
FF3AD2  20 3c 00 0f 42 3f        move.l #$F423F,d0                  ; clamp the value to 999,999
FF3AD8  60 00 00 26              bra.w .LFF3B00                     ; extract digits

; Separate entry point (not used by the message printer): for values below 1000 it moves A1 forward by 2 or 1 character cells
; (A1 += 4 / A1 += 2) before joining the digit loop at $FF3B3E, i.e. a right-aligned 3-digit number.
FF3ADC  0c 80 00 00 00 0a        cmpi.l #$A,d0
FF3AE2  65 00 00 10              bcs.w .LFF3AF4
FF3AE6  0c 80 00 00 00 64        cmpi.l #$64,d0
FF3AEC  65 00 00 0c              bcs.w .LFF3AFA
FF3AF0  60 00 00 4c              bra.w .LFF3B3E
.LFF3AF4:
FF3AF4  58 89                    addq.l #4,a1
FF3AF6  60 00 00 46              bra.w .LFF3B3E
.LFF3AFA:
FF3AFA  54 89                    addq.l #2,a1
FF3AFC  60 00 00 40              bra.w .LFF3B3E
.LFF3B00:
FF3B00  0c 80 00 01 86 a0        cmpi.l #$186A0,d0                  ; >= 100,000 ?
FF3B06  65 08                    bcs.s .LFF3B10                     ; no
FF3B08  61 00 00 82              bsr.w $FF3B8C                      ; 100,000s digit
FF3B0C  61 00 00 5c              bsr.w .LFF3B6A                     ; emit the digit
.LFF3B10:
FF3B10  4a 47                    tst.w d7                           ; digits already started?
FF3B12  66 00 00 0a              bne.w .LFF3B1E                     ; yes: print this place even if zero
FF3B16  0c 80 00 00 27 10        cmpi.l #$2710,d0                   ; >= 10,000 ?
FF3B1C  65 08                    bcs.s .LFF3B26                     ; no: skip
.LFF3B1E:
FF3B1E  61 00 00 5c              bsr.w $FF3B7C                      ; 10,000s digit
FF3B22  61 00 00 46              bsr.w .LFF3B6A                     ; emit
.LFF3B26:
FF3B26  4a 47                    tst.w d7                           ; digits started?
FF3B28  66 08                    bne.s .LFF3B32                     ; yes
FF3B2A  0c 80 00 00 03 e8        cmpi.l #$3E8,d0                    ; >= 1,000 ?
FF3B30  65 08                    bcs.s .LFF3B3A                     ; no: skip
.LFF3B32:
FF3B32  80 fc 03 e8              divu.w #$3E8,d0                    ; D0.w = value / 1000 (quotient = digit, remainder in the high word)
FF3B36  61 00 00 32              bsr.w .LFF3B6A                     ; emit the digit
.LFF3B3A:
FF3B3A  4a 47                    tst.w d7                           ; digits started?
FF3B3C  66 08                    bne.s .LFF3B46                     ; yes
.LFF3B3E:
FF3B3E  0c 80 00 00 00 64        cmpi.l #$64,d0                     ; >= 100 ?
FF3B44  65 08                    bcs.s .LFF3B4E                     ; no: skip
.LFF3B46:
FF3B46  80 fc 00 64              divu.w #$64,d0                     ; hundreds digit: divide by 100
FF3B4A  61 00 00 1e              bsr.w .LFF3B6A                     ; emit
.LFF3B4E:
FF3B4E  4a 47                    tst.w d7                           ; digits started?
FF3B50  66 08                    bne.s .LFF3B5A                     ; yes
FF3B52  0c 80 00 00 00 0a        cmpi.l #$A,d0                      ; >= 10 ?
FF3B58  65 08                    bcs.s .LFF3B62                     ; no: skip
.LFF3B5A:
FF3B5A  80 fc 00 0a              divu.w #$A,d0                      ; tens digit: divide by 10
FF3B5E  61 00 00 0a              bsr.w .LFF3B6A                     ; emit
.LFF3B62:
FF3B62  61 00 00 06              bsr.w .LFF3B6A                     ; units digit (always written)
FF3B66  20 1f                    move.l (a7)+,d0                    ; restore D0
FF3B68  4e 75                    rts                                ; return
.LFF3B6A:
FF3B6A  42 51                    clr.w (a1)                         ; Digit emitter: clear the output word...
FF3B6C  13 40 00 01              move.b d0,$1(a1)                   ; put the digit (0-9) in the low byte
FF3B70  06 59 82 4f              addi.w #$824F,(a1)+                ; add $824F -> full-width digit, A1 += 2
FF3B74  42 40                    clr.w d0                           ; D0.w = 0 ...
FF3B76  48 40                    swap d0                            ; ... swap: the remainder (high word) becomes the new D0.w
FF3B78  7e 01                    moveq #1,d7                        ; D7 = 1: digits have started
FF3B7A  4e 75                    rts                                ; return

; ============================================================================================
; 2.6  MAIN <-> SEGA CD COMMAND HANDSHAKE
; Gate-array flags (Main CPU addresses): bit 0 of $A1200E is the "command request" bit written by the Main CPU, bit 0 of $A1200F is
; the "busy" bit written by the Sega CD. The command byte and its parameters are already in the comm command registers
; $A12010..$A1201F when Comm_RequestAndWaitAck is called.
; ============================================================================================

Comm_RequestAndWaitAck:
FF492A  08 f9 00 00 00 a1 20 0e  bset #0,$00A1200E.l                ; raise the command-request bit
.LFF4932:
FF4932  08 39 00 00 00 a1 20 0f  btst #0,$00A1200F.l                ; wait until the Sega CD has seen the command (it sets its busy bit)
FF493A  67 f6                    beq.s .LFF4932                     ;   not yet: poll again
FF493C  08 b9 00 00 00 a1 20 0e  bclr #0,$00A1200E.l                ; drop the request bit
FF4944  4e 75                    rts                                ; return (command accepted, still running)

Comm_WaitDone:
FF4946  08 39 00 00 00 a1 20 0f  btst #0,$00A1200F.l                ; wait until the Sega CD clears its busy bit = command finished
FF494E  66 f6                    bne.s Comm_WaitDone                ;   still busy: poll again
FF4950  4e 75                    rts                                ; return

; ============================================================================================
; 2.7  Print_SendPair : ASK THE SEGA CD TO RENDER TWO CHARACTERS (command 6)
; In : D0 = first character code, D1 = second character code, D2 = font colour word.
; Comm registers: $A12010 = command byte (6), $A12012 = char 1, $A12014 = char 2, $A12016 = colour.
; The result (192 bytes, 24x16 pixels, 4 bits per pixel) appears at $200000 (Word RAM) when the command has finished.
; ============================================================================================

Print_SendPair:
FF4D4A  2f 08                    move.l a0,-(a7)                    ; save A0
FF4D4C  41 f9 00 a1 20 00        lea $00A12000.l,a0                 ; A0 = gate array base $A12000
FF4D52  31 40 00 12              move.w d0,$12(a0)                  ; char 1 -> $A12012
FF4D56  31 41 00 14              move.w d1,$14(a0)                  ; char 2 -> $A12014
FF4D5A  31 42 00 16              move.w d2,$16(a0)                  ; colour -> $A12016
FF4D5E  11 7c 00 06 00 10        move.b #$6,$10(a0)                 ; command 6 = draw character pair -> $A12010
FF4D64  61 00 fb c4              bsr.w Comm_RequestAndWaitAck       ; request and wait for acknowledge
FF4D68  61 00 fb dc              bsr.w Comm_WaitDone                ; wait for completion
FF4D6C  20 5f                    movea.l (a7)+,a0                   ; restore A0
FF4D6E  4e 75                    rts                                ; return

; ============================================================================================
; 2.8  Print_UploadPair : COPY THE 24x16 BITMAP INTO VRAM AND WRITE THE NAME TABLE
; In : D1 = VRAM byte address of the first of 6 tiles, D2 = column, D3 = row.   Source: Word RAM $200000, 192 bytes.
; Layout written by the Sega CD (rows of 16 pixels = 8 bytes, then rows of 8 pixels = 4 bytes):
;      bytes   0..127 : for rows 0..15  [pixels 0-7 (4 bytes), pixels 8-15 (4 bytes)]
;      bytes 128..191 : for rows 0..15  [pixels 16-23 (4 bytes)]
; A VDP tile is 8 rows x 4 bytes, so the data has to be re-ordered. The code does it with four small staging buffers in Main RAM:
;      tile A (px 0-7,  rows 0-7)  -> straight to the VDP        tile B (px 8-15,  rows 0-7)  -> $EBE4
;      tile C (px 16-23, rows 0-7) -> $EC04                      tile D (px 0-7,  rows 8-15) -> $EC24
;      tile E (px 8-15,  rows 8-15) -> $EC44                      tile F (px 16-23, rows 8-15) -> straight to the VDP (last 32 bytes)
; VRAM receives A, B, C, D, E, F in that order (3 tiles wide, 2 tiles tall). The name table is at VRAM $0000, 64 cells per row.
; ============================================================================================

Print_UploadPair:
FF4D70  48 e7 f8 fe              movem.l a6/a5/a4/a3/a2/a1/a0/d4/d3/d2/d1/d0,-(a7) ; save registers
FF4D74  48 e7 c0 00              movem.l d1/d0,-(a7)                ; save VRAM address
FF4D78  30 01                    move.w d1,d0                       ; D0 = VRAM address
FF4D7A  02 41 7f ff              andi.w #$7FFF,d1                   ; D1 = address bits 13..0
FF4D7E  00 41 40 00              ori.w #$4000,d1                    ; + VRAM-write command bits
FF4D82  48 41                    swap d1                            ; command word to the high half
FF4D84  e5 58                    rol.w #2,d0                        ; rotate address bits 15,14 to the bottom...
FF4D86  02 40 00 03              andi.w #$3,d0                      ; ...D0 = A15:A14
FF4D8A  32 00                    move.w d0,d1                       ; second command word
FF4D8C  23 c1 00 c0 00 04        move.l d1,$00C00004.l              ; VDP control port: start a VRAM write at the tile address
FF4D92  4c df 00 03              movem.l (a7)+,d0-d1                ; restore D0/D1
FF4D96  41 f9 00 20 00 00        lea $00200000.l,a0                 ; A0 = Word RAM $200000: the 192-byte bitmap
FF4D9C  45 f8 eb e4              lea $EBE4.w,a2                     ; A2 = staging buffer B
FF4DA0  47 f8 ec 04              lea $EC04.w,a3                     ; A3 = staging buffer C
FF4DA4  49 f8 ec 24              lea $EC24.w,a4                     ; A4 = staging buffer D
FF4DA8  4b f8 ec 44              lea $EC44.w,a5                     ; A5 = staging buffer E
FF4DAC  43 f9 00 c0 00 00        lea $00C00000.l,a1                 ; A1 = VDP data port
FF4DB2  22 98                    move.l (a0)+,(a1)                  ; rows 0..7: first long (pixels 0-7) -> VDP = tile A ...
FF4DB4  24 d8                    move.l (a0)+,(a2)+                 ; ... second long (pixels 8-15) -> buffer B
FF4DB6  22 98                    move.l (a0)+,(a1)
FF4DB8  24 d8                    move.l (a0)+,(a2)+
FF4DBA  22 98                    move.l (a0)+,(a1)
FF4DBC  24 d8                    move.l (a0)+,(a2)+
FF4DBE  22 98                    move.l (a0)+,(a1)
FF4DC0  24 d8                    move.l (a0)+,(a2)+
FF4DC2  22 98                    move.l (a0)+,(a1)
FF4DC4  24 d8                    move.l (a0)+,(a2)+
FF4DC6  22 98                    move.l (a0)+,(a1)
FF4DC8  24 d8                    move.l (a0)+,(a2)+
FF4DCA  22 98                    move.l (a0)+,(a1)
FF4DCC  24 d8                    move.l (a0)+,(a2)+
FF4DCE  22 98                    move.l (a0)+,(a1)
FF4DD0  24 d8                    move.l (a0)+,(a2)+
FF4DD2  28 d8                    move.l (a0)+,(a4)+                 ; rows 8..15: pixels 0-7 -> buffer D ...
FF4DD4  2a d8                    move.l (a0)+,(a5)+                 ; ... pixels 8-15 -> buffer E
FF4DD6  28 d8                    move.l (a0)+,(a4)+
FF4DD8  2a d8                    move.l (a0)+,(a5)+
FF4DDA  28 d8                    move.l (a0)+,(a4)+
FF4DDC  2a d8                    move.l (a0)+,(a5)+
FF4DDE  28 d8                    move.l (a0)+,(a4)+
FF4DE0  2a d8                    move.l (a0)+,(a5)+
FF4DE2  28 d8                    move.l (a0)+,(a4)+
FF4DE4  2a d8                    move.l (a0)+,(a5)+
FF4DE6  28 d8                    move.l (a0)+,(a4)+
FF4DE8  2a d8                    move.l (a0)+,(a5)+
FF4DEA  28 d8                    move.l (a0)+,(a4)+
FF4DEC  2a d8                    move.l (a0)+,(a5)+
FF4DEE  28 d8                    move.l (a0)+,(a4)+
FF4DF0  2a d8                    move.l (a0)+,(a5)+
FF4DF2  26 d8                    move.l (a0)+,(a3)+                 ; rows 0..7 of pixels 16-23 -> buffer C (8 longs)
FF4DF4  26 d8                    move.l (a0)+,(a3)+
FF4DF6  26 d8                    move.l (a0)+,(a3)+
FF4DF8  26 d8                    move.l (a0)+,(a3)+
FF4DFA  26 d8                    move.l (a0)+,(a3)+
FF4DFC  26 d8                    move.l (a0)+,(a3)+
FF4DFE  26 d8                    move.l (a0)+,(a3)+
FF4E00  26 d8                    move.l (a0)+,(a3)+
FF4E02  45 f8 eb e4              lea $EBE4.w,a2                     ; A2 = start of the staging buffers (B,C,D,E are contiguous: $EBE4..$EC63)
FF4E06  22 9a                    move.l (a2)+,(a1)                  ; 32 longs = 128 bytes = tiles B, C, D, E streamed to the VDP (all 32 instructions $FF4E06..$FF4E44)
FF4E08  22 9a                    move.l (a2)+,(a1)
FF4E0A  22 9a                    move.l (a2)+,(a1)
FF4E0C  22 9a                    move.l (a2)+,(a1)
FF4E0E  22 9a                    move.l (a2)+,(a1)
FF4E10  22 9a                    move.l (a2)+,(a1)
FF4E12  22 9a                    move.l (a2)+,(a1)
FF4E14  22 9a                    move.l (a2)+,(a1)
FF4E16  22 9a                    move.l (a2)+,(a1)
FF4E18  22 9a                    move.l (a2)+,(a1)
FF4E1A  22 9a                    move.l (a2)+,(a1)
FF4E1C  22 9a                    move.l (a2)+,(a1)
FF4E1E  22 9a                    move.l (a2)+,(a1)
FF4E20  22 9a                    move.l (a2)+,(a1)
FF4E22  22 9a                    move.l (a2)+,(a1)
FF4E24  22 9a                    move.l (a2)+,(a1)
FF4E26  22 9a                    move.l (a2)+,(a1)
FF4E28  22 9a                    move.l (a2)+,(a1)
FF4E2A  22 9a                    move.l (a2)+,(a1)
FF4E2C  22 9a                    move.l (a2)+,(a1)
FF4E2E  22 9a                    move.l (a2)+,(a1)
FF4E30  22 9a                    move.l (a2)+,(a1)
FF4E32  22 9a                    move.l (a2)+,(a1)
FF4E34  22 9a                    move.l (a2)+,(a1)
FF4E36  22 9a                    move.l (a2)+,(a1)
FF4E38  22 9a                    move.l (a2)+,(a1)
FF4E3A  22 9a                    move.l (a2)+,(a1)
FF4E3C  22 9a                    move.l (a2)+,(a1)
FF4E3E  22 9a                    move.l (a2)+,(a1)
FF4E40  22 9a                    move.l (a2)+,(a1)
FF4E42  22 9a                    move.l (a2)+,(a1)
FF4E44  22 9a                    move.l (a2)+,(a1)
FF4E46  22 98                    move.l (a0)+,(a1)                  ; finally tile F: rows 8..15 of pixels 16-23 straight from Word RAM
FF4E48  22 98                    move.l (a0)+,(a1)
FF4E4A  22 98                    move.l (a0)+,(a1)
FF4E4C  22 98                    move.l (a0)+,(a1)
FF4E4E  22 98                    move.l (a0)+,(a1)
FF4E50  22 98                    move.l (a0)+,(a1)
FF4E52  22 98                    move.l (a0)+,(a1)
FF4E54  22 98                    move.l (a0)+,(a1)
FF4E56  ef 4b                    lsl.w #7,d3                        ; name table address = column*2 + row*128 (64 cells per row, 2 bytes each)
FF4E58  d4 42                    add.w d2,d2                        ; D2 = column*2
FF4E5A  d4 43                    add.w d3,d2                        ; D2 = column*2 + row*128
FF4E5C  3f 01                    move.w d1,-(a7)                    ; save the tile VRAM address
FF4E5E  32 02                    move.w d2,d1                       ; D1 = name-table address
FF4E60  02 41 7f ff              andi.w #$7FFF,d1                   ; address bits 13..0
FF4E64  00 41 40 00              ori.w #$4000,d1                    ; + VRAM-write command
FF4E68  48 41                    swap d1                            ; command to high half
FF4E6A  42 41                    clr.w d1                           ; low half = 0 (A15:A14 = 0, so the name table lives in the first 16 KB)
FF4E6C  23 c1 00 c0 00 04        move.l d1,$00C00004.l              ; VDP control port: write to the name table (top row of the pair)
FF4E72  32 1f                    move.w (a7)+,d1                    ; restore the tile VRAM address
FF4E74  ea 49                    lsr.w #5,d1                        ; tile number = byte address / 32
FF4E76  00 41 e0 00              ori.w #$E000,d1                    ; name table attributes: priority 1, palette 3, no flip
FF4E7A  32 81                    move.w d1,(a1)                     ; cell 1 of the top row: tile A
FF4E7C  52 41                    addq.w #1,d1
FF4E7E  32 81                    move.w d1,(a1)                     ; cell 2: tile B
FF4E80  52 41                    addq.w #1,d1
FF4E82  32 81                    move.w d1,(a1)                     ; cell 3: tile C
FF4E84  52 41                    addq.w #1,d1
FF4E86  06 42 00 80              addi.w #$80,d2                     ; next name-table row (+128 bytes)
FF4E8A  3f 01                    move.w d1,-(a7)                    ; save tile number
FF4E8C  32 02                    move.w d2,d1                       ; D1 = address of the bottom row
FF4E8E  02 41 7f ff              andi.w #$7FFF,d1
FF4E92  00 41 40 00              ori.w #$4000,d1
FF4E96  48 41                    swap d1
FF4E98  42 41                    clr.w d1
FF4E9A  23 c1 00 c0 00 04        move.l d1,$00C00004.l              ; VDP control port: bottom row of the pair
FF4EA0  32 1f                    move.w (a7)+,d1                    ; restore tile number (now pointing at tile D)
FF4EA2  32 81                    move.w d1,(a1)                     ; cell 1 of the bottom row: tile D
FF4EA4  52 41                    addq.w #1,d1
FF4EA6  32 81                    move.w d1,(a1)                     ; cell 2: tile E
FF4EA8  52 41                    addq.w #1,d1
FF4EAA  32 81                    move.w d1,(a1)                     ; cell 3: tile F
FF4EAC  61 00 fb 70              bsr.w Print_Delay                  ; typewriter pacing (see Print_Delay)
FF4EB0  4c df 7f 1f              movem.l (a7)+,d0-d4/a0-a6          ; restore registers
FF4EB4  4e 75                    rts                                ; return

; ============================================================================================
; 2.9  Wait_VBlank : WAIT FOR ONE VERTICAL BLANK
; $FF800C is set here and cleared by the V-blank interrupt handler (vector $78 -> JMP $FF3D3E); the loop spins until that happens.
; ============================================================================================

Wait_VBlank:
FF61F2  50 f8 80 0c              st $800C.w                         ; set the "waiting for V-blank" flag
.LFF61F6:
FF61F6  4a 38 80 0c              tst.b $800C.w                      ; wait until the interrupt handler clears it
FF61FA  66 fa                    bne.s .LFF61F6                     ;   still set: keep waiting
FF61FC  4e 75                    rts                                ; return

; ============================================================================================
; 3.1  SEGA CD SUB-CPU: START-UP AND COMMAND LOOP           (sub-CPU program, PRG-RAM $10000)
; The sub-CPU program loads the 12x16 font file "1216.FNT" into PRG-RAM at $15000, then loops forever waiting for the Main CPU.
; Handshake bits (sub-CPU addresses): $FF800E bit 0 = request from the Main CPU, $FF800F bit 0 = busy flag from this CPU.
; Command byte in $FF8010; parameters in $FF8011..$FF801F (the same registers the Main CPU sees at $A12010..$A1201F).
; ============================================================================================
010000  46 fc 20 00              move #$2000,sr                     ; supervisor mode, all interrupts enabled
010004  41 f9 00 01 01 0a        lea $0001010A.l,a0                 ; A0 -> BIOS parameter block
01000A  30 3c 00 10              move.w #$10,d0                     ; function $10
01000E  4e b8 5f 22              jsr $5F22.w                        ; Sega CD BIOS call (jump through $5F22)
010012  61 00 1a 3e              bsr.w $11A52                       ; game start-up (not part of text printing)
010016  61 00 18 da              bsr.w $118F2                       ; game start-up (not part of text printing)
01001A  41 f9 00 01 01 0c        lea $0001010C.l,a0                 ; A0 -> file name string "1216.FNT" (at $1010C)
010020  22 7c 00 01 50 00        movea.l #$15000,a1                 ; A1 = destination $00015000
010026  70 03                    moveq #3,d0                        ; BIOS file-load call: reads the font file into memory at A1
010028  72 00                    moveq #0,d1
01002A  4e b8 5f 3a              jsr $5F3A.w                        ; (the font is now at $15000: 3190 glyphs x 24 bytes)
01002E  08 f9 00 01 00 ff 80 0f  bset #1,$00FF800F.l                ; tell the Main CPU we are up (bit 1 of $FF800F)

Sub_WaitCommand:
010036  08 39 00 00 00 ff 80 0e  btst #0,$00FF800E.l                ; Sub_WaitCommand: has the Main CPU raised its request bit?
01003E  66 00 00 0c              bne.w .L01004C                     ; yes: handle the command
010042  08 b9 00 00 00 ff 80 0f  bclr #0,$00FF800F.l                ; no: keep our busy bit clear
01004A  60 ea                    bra.s Sub_WaitCommand              ; poll again
.L01004C:
01004C  08 f9 00 00 00 ff 80 0f  bset #0,$00FF800F.l                ; set our busy bit = command accepted
010054  42 80                    clr.l d0                           ; D0 = 0
010056  10 39 00 ff 80 10        move.b $00FF8010.l,d0              ; D0.b = command byte from the comm register $FF8010
01005C  0c 00 00 ff              cmpi.b #$FF,d0                     ; $FF = special exit command
010060  67 00 00 b4              beq.w $10116                       ;   handled at $10116
010064  53 00                    subq.b #1,d0                       ; command numbers start at 1
010066  d0 40                    add.w d0,d0                        ; D0 *= 2 ...
010068  d0 40                    add.w d0,d0                        ; ... D0 *= 4 (one BRA.W per command)
01006A  4e fb 00 02              jmp $2(pc,d0.w)                    ; jump into the command table at $1006E

; Command table: byte value n uses the entry (n-1). Entries shown here: 1,2,3 file/CD commands; 4 = flip Word RAM bank;
; 5 = copy memory block; 6 = DRAW CHARACTER PAIR (the text command); 7,8,9 file/CD commands. Others are not used by text.

Sub_Cmd_Table:
01006E  60 00 06 04              bra.w $10674

; ============================================================================================
; 3.2  SEGA CD SUB-CPU: COMMAND TABLE (first entries)
; ============================================================================================
01006E  60 00 06 04              bra.w $10674                       ; command 1 (not text)
010072  60 00 06 4e              bra.w $106C2                       ; command 2 (not text)
010076  60 00 06 de              bra.w $10756                       ; command 3 (not text)
01007A  60 00 0f 0c              bra.w $10F88                       ; command 4: give the Word RAM bank to the Main CPU
01007E  60 00 0f 10              bra.w $10F90                       ; command 5: copy a memory block (source $FF8012, destination $FF8016, length $FF801A)
010082  60 00 0f 3a              bra.w Sub_Cmd06_DrawPair           ; COMMAND 6: draw a pair of characters = Sub_Cmd06_DrawPair  (sent by Print_SendPair)
010086  60 00 11 56              bra.w $111DE                       ; command 7 (not text)
01008A  60 00 11 b8              bra.w $11244                       ; command 8 (not text)
01008E  60 00 0e ba              bra.w $10F4A                       ; command 9 (not text)

; ============================================================================================
; 3.3  SEGA CD SUB-CPU: COMMAND FINISHED
; ============================================================================================

Sub_CommandDone:
010668  08 b9 00 00 00 ff 80 0f  bclr #0,$00FF800F.l                ; clear our busy bit: this is what the Main CPU waits for in Comm_WaitDone
010670  60 00 f9 c4              bra.w Sub_WaitCommand              ; back to waiting for the next command

; ============================================================================================
; 3.4  SEGA CD SUB-CPU: ABORT PATH USED WHEN THE WORD RAM CHECK FAILS
; ============================================================================================

Sub_Cmd06_Abort:
010FBA  60 00 f6 ac              bra.w Sub_CommandDone              ; finish the command without drawing

; ============================================================================================
; 3.5  Sub_Cmd06_DrawPair : RENDER TWO 12x16 GLYPHS INTO A 24x16, 4-BIT BITMAP        (command byte 6)
; Parameters (comm registers): $FF8012 = character code 1, $FF8014 = character code 2, $FF8016 = font colour word (low byte: high nibble =
; colour of set pixels, low nibble = colour of clear pixels; e.g. $8B). Result: 192 bytes at Word RAM $0C0000 (this CPU) = $200000 (Main CPU).
;
; Font data: glyph n starts at $15000 + n*24. A glyph is 16 rows of 12 bits, rows packed one after the other, MSB first, so 4 rows = 3 words.
; The 4-bit conversion is done by the Sega CD graphics chip's FONT GENERATOR: writing 16 bits to $FF804E gives 16 pixels (8 bytes) at
; $FF8050..$FF8057, a set bit becoming the high colour nibble of $FF804C and a clear bit the low nibble.
;
; Pass 1 (loop at $1100C, 4 iterations x 4 rows): for each row the 16-bit generator input is  glyph1 row (12 bits) + first 4 bits of the
; glyph2 row, which gives pixels 0..15 of the 24-pixel-wide row (8 bytes). 16 rows -> 128 bytes.
; Pass 2 (loop at $1109A, 4 iterations x 4 rows): the remaining 8 bits of every glyph2 row give pixels 16..23 (only the first 4 bytes of the
; generator output are used). 16 rows -> 64 bytes.   Total 192 bytes.
; ============================================================================================

Sub_Cmd06_DrawPair:
010FBE  61 00 07 52              bsr.w Sub_EnsureWordRam            ; make sure this CPU owns the Word RAM bank (in 1M mode this flips the bank)
010FC2  4a 39 00 ff 80 20        tst.b $00FF8020.l                  ; status byte $FF8020 = error?
010FC8  66 f0                    bne.s Sub_Cmd06_Abort              ;   yes: abort
010FCA  70 00                    moveq #0,d0                        ; D0 = 0
010FCC  20 39 00 ff 80 12        move.l $00FF8012.l,d0              ; D0 = both characters: high word = $FF8012, low word = $FF8014
010FD2  32 00                    move.w d0,d1                       ; D1 = character 2
010FD4  48 40                    swap d0                            ; D0.w = character 1
010FD6  61 00 07 8a              bsr.w Sub_GlyphIndex               ; D0 = glyph index of character 1 (table lookup)
010FDA  41 f9 00 01 50 00        lea $00015000.l,a0                 ; A0 = font base $15000
010FE0  c0 fc 00 18              mulu.w #$18,d0                     ; D0 = index * 24 (bytes per glyph)
010FE4  d1 c0                    adda.l d0,a0                       ; A0 -> glyph 1
010FE6  30 01                    move.w d1,d0                       ; D0 = character 2
010FE8  61 00 07 78              bsr.w Sub_GlyphIndex               ; D0 = glyph index of character 2
010FEC  43 f9 00 01 50 00        lea $00015000.l,a1                 ; A1 = font base
010FF2  c0 fc 00 18              mulu.w #$18,d0                     ; D0 = index * 24
010FF6  d3 c0                    adda.l d0,a1                       ; A1 -> glyph 2
010FF8  2f 09                    move.l a1,-(a7)                    ; keep A1 (glyph 2) for pass 2
010FFA  45 f9 00 0c 00 00        lea $000C0000.l,a2                 ; A2 = output bitmap in Word RAM
011000  33 f9 00 ff 80 16 00..   move.w $00FF8016.l,$00FF804C.l     ; copy the colour word into the font-generator colour register $FF804C
01100A  7e 03                    moveq #3,d7                        ; 4 iterations: each handles 4 pixel rows (3 words) of each glyph
.L01100C:
01100C  30 18                    move.w (a0)+,d0                    ; D0,D1,D2 = rows 0-3 of glyph 1 (48 bits = 4 rows x 12 bits)
01100E  32 18                    move.w (a0)+,d1
011010  34 18                    move.w (a0)+,d2
011012  36 19                    move.w (a1)+,d3                    ; D3,D4,D5 = rows 0-3 of glyph 2
011014  38 19                    move.w (a1)+,d4
011016  3a 19                    move.w (a1)+,d5
011018  3c 00                    move.w d0,d6                       ; --- row 0: glyph 1 row 0 (12 bits, top of D0) ...
01101A  02 46 ff f0              andi.w #$FFF0,d6                   ; keep the top 12 bits of D0
01101E  3f 06                    move.w d6,-(a7)                    ; save
011020  3c 03                    move.w d3,d6                       ; ... plus the first 4 bits of glyph 2 row 0 ...
011022  e9 5e                    rol.w #4,d6                        ; (top nibble of D3 -> bottom)
011024  02 46 00 0f              andi.w #$F,d6                      ; isolate
011028  8c 5f                    or.w (a7)+,d6                      ; combine = pixels 0..15 of row 0
01102A  31 c6 80 4e              move.w d6,$804E.w                  ; write the 16 bits to the font generator
01102E  24 f8 80 50              move.l $8050.w,(a2)+               ; read 4 bytes = pixels 0..7 as 4-bit pixels, store
011032  24 f8 80 54              move.l $8054.w,(a2)+               ; read 4 bytes = pixels 8..15, store
011036  e8 58                    ror.w #4,d0                        ; --- row 1: low 4 bits of D0 (row 1 starts there) ...
011038  02 40 f0 00              andi.w #$F000,d0                   ; move them to the top nibble
01103C  3c 01                    move.w d1,d6                       ; ... plus the next 8 bits from D1 ...
01103E  e8 4e                    lsr.w #4,d6                        ; shift
011040  02 46 0f f0              andi.w #$FF0,d6                    ; mask
011044  80 46                    or.w d6,d0                         ; combine
011046  02 43 00 0f              andi.w #$F,d3                      ; ... plus the first 4 bits of glyph 2 row 1 (low nibble of D3)
01104A  86 40                    or.w d0,d3                         ; combine
01104C  31 c3 80 4e              move.w d3,$804E.w                  ; font generator
011050  24 f8 80 50              move.l $8050.w,(a2)+               ; store pixels 0..7
011054  24 f8 80 54              move.l $8054.w,(a2)+               ; store pixels 8..15
011058  e0 59                    ror.w #8,d1                        ; --- row 2: D1 low byte = row 2 bits 11..4 ...
01105A  02 41 ff 00              andi.w #$FF00,d1                   ; mask
01105E  3c 02                    move.w d2,d6                       ; ... plus the top nibble of D2 (row 2 bits 3..0)
011060  e0 4e                    lsr.w #8,d6
011062  02 46 00 f0              andi.w #$F0,d6                     ; shift
011066  82 46                    or.w d6,d1                         ; combine
011068  e8 4c                    lsr.w #4,d4                        ; ... plus the first 4 bits of glyph 2 row 2
01106A  02 44 00 0f              andi.w #$F,d4                      ; isolate
01106E  88 41                    or.w d1,d4                         ; combine
011070  31 c4 80 4e              move.w d4,$804E.w                  ; font generator
011074  24 f8 80 50              move.l $8050.w,(a2)+               ; store pixels 0..7
011078  24 f8 80 54              move.l $8054.w,(a2)+               ; store pixels 8..15
01107C  e9 4a                    lsl.w #4,d2                        ; --- row 3: D2 << 4 = row 3 (12 bits at the top) ...
01107E  e0 4d                    lsr.w #8,d5                        ; ... plus the first 4 bits of glyph 2 row 3
011080  02 45 00 0f              andi.w #$F,d5
011084  8a 42                    or.w d2,d5                         ; combine
011086  31 c5 80 4e              move.w d5,$804E.w                  ; font generator
01108A  24 f8 80 50              move.l $8050.w,(a2)+               ; store pixels 0..7
01108E  24 f8 80 54              move.l $8054.w,(a2)+               ; store pixels 8..15
011092  51 cf ff 78              dbf d7,.L01100C                    ; next group of 4 rows
011096  22 5f                    movea.l (a7)+,a1                   ; pass 2: A1 = glyph 2 again
011098  7e 03                    moveq #3,d7                        ; 4 iterations of 4 rows
.L01109A:
01109A  30 19                    move.w (a1)+,d0                    ; D0,D1,D2 = rows 0-3 of glyph 2
01109C  32 19                    move.w (a1)+,d1
01109E  34 19                    move.w (a1)+,d2
0110A0  e9 48                    lsl.w #4,d0                        ; row 0: bits 7..0 of the row (12-bit row, low 8 bits) ...
0110A2  02 40 ff 00              andi.w #$FF00,d0                   ; ... moved to the top byte
0110A6  31 c0 80 4e              move.w d0,$804E.w                  ; font generator
0110AA  24 f8 80 50              move.l $8050.w,(a2)+               ; store pixels 16..23 (4 bytes)
0110AE  3c 01                    move.w d1,d6                       ; row 1: D1 top byte
0110B0  02 46 ff 00              andi.w #$FF00,d6
0110B4  31 c6 80 4e              move.w d6,$804E.w                  ; font generator
0110B8  24 f8 80 50              move.l $8050.w,(a2)+               ; store 4 bytes
0110BC  e8 59                    ror.w #4,d1                        ; row 2: low nibble of D1 (high part) ...
0110BE  02 41 f0 00              andi.w #$F000,d1
0110C2  3c 02                    move.w d2,d6                       ; ... plus top nibble of D2
0110C4  e8 4e                    lsr.w #4,d6
0110C6  02 46 0f 00              andi.w #$F00,d6
0110CA  8c 41                    or.w d1,d6                         ; combine
0110CC  31 c6 80 4e              move.w d6,$804E.w                  ; font generator
0110D0  24 f8 80 50              move.l $8050.w,(a2)+               ; store 4 bytes
0110D4  e1 4a                    lsl.w #8,d2                        ; row 3: low byte of D2 moved to the top
0110D6  31 c2 80 4e              move.w d2,$804E.w                  ; font generator
0110DA  24 f8 80 50              move.l $8050.w,(a2)+               ; store 4 bytes
0110DE  51 cf ff ba              dbf d7,.L01109A                    ; next group of 4 rows
0110E2  61 00 05 d4              bsr.w Sub_FlipWordRam              ; hand the Word RAM bank (now holding the bitmap) to the Main CPU
0110E6  60 00 f5 80              bra.w Sub_CommandDone              ; command finished

; ============================================================================================
; 3.6  Sub_GlyphIndex : CHARACTER CODE -> GLYPH NUMBER
; In : D0.w = character code (Shift-JIS). Out: D0 = glyph number (0..3191).
; The table at $000132A2 is a list of 3192 character codes, one word each, ending with a zero word. The glyph number is simply the
; POSITION of the code in the table (linear search). Codes that are not in the table, for example half-width ASCII pairs such as $4861,
; return the default glyph $D9, which is the katakana "RE" (code $838C), so unsupported text appears as a row of "RE" characters.
; ============================================================================================

Sub_GlyphIndex:
011762  48 e7 60 80              movem.l a0/d2/d1,-(a7)             ; save registers
011766  41 f9 00 01 32 a2        lea $000132A2.l,a0                 ; A0 = code table
01176C  72 00                    moveq #0,d1                        ; D1 = glyph number = 0
.L01176E:
01176E  34 18                    move.w (a0)+,d2                    ; D2 = next code in the table
011770  67 00 00 14              beq.w .L011786                     ; zero = end of table: not found
011774  b4 40                    cmp.w d0,d2                        ; is it the code we want?
011776  67 00 00 06              beq.w .L01177E                     ; yes
01177A  52 41                    addq.w #1,d1                       ; no: next glyph number
01177C  60 f0                    bra.s .L01176E                     ; loop
.L01177E:
01177E  30 01                    move.w d1,d0                       ; found: D0 = glyph number
011780  4c df 01 06              movem.l (a7)+,d1-d2/a0             ; restore registers
011784  4e 75                    rts                                ; return
.L011786:
011786  20 3c 00 00 00 d9        move.l #$D9,d0                     ; not found: use the default glyph $D9 (code $838C, katakana "RE")
01178C  4c df 01 06              movem.l (a7)+,d1-d2/a0             ; restore registers
011790  4e 75                    rts                                ; return

; ============================================================================================
; 3.7  Sub_FlipWordRam : HAND THE WORD RAM BANK TO THE OTHER CPU
; Gate array register $FF8003 (sub-CPU side): bit 2 = memory mode (1 = 1M mode, 0 = 2M mode), bit 0 = bank / return bit.
; The dumps show bit 2 set, so the game runs in 1M MODE: Word RAM is two 128 KB banks, one for each CPU, and toggling bit 0 swaps them.
; Here the Sega CD renders into ITS bank ($0C0000); after the swap the Main CPU sees that bank at $200000.
; ============================================================================================

Sub_FlipWordRam:
0116B8  08 39 00 02 00 ff 80 03  btst #2,$00FF8003.l                ; 1M mode?
0116C0  67 00 00 36              beq.w .L0116F8                     ; no (2M mode): use the 2M routine at $116F8
0116C4  08 39 00 00 00 ff 80 03  btst #0,$00FF8003.l                ; 1M mode: which bank do we have now?
0116CC  66 00 00 16              bne.w .L0116E4                     ; bit set: clear it
.L0116D0:
0116D0  08 f9 00 00 00 ff 80 03  bset #0,$00FF8003.l                ; bit clear: set it (swap banks) ...
0116D8  08 39 00 00 00 ff 80 03  btst #0,$00FF8003.l                ; ... and wait until the hardware shows the change
0116E0  67 ee                    beq.s .L0116D0                     ;   not yet
0116E2  4e 75                    rts                                ; done
.L0116E4:
0116E4  08 b9 00 00 00 ff 80 03  bclr #0,$00FF8003.l                ; clear the bit (swap banks) ...
0116EC  08 39 00 00 00 ff 80 03  btst #0,$00FF8003.l                ; ... and wait until it reads back as 0
0116F4  66 ee                    bne.s .L0116E4                     ;   not yet
0116F6  4e 75                    rts                                ; done
.L0116F8:
0116F8  08 f9 00 00 00 ff 80 03  bset #0,$00FF8003.l                ; 2M mode: set RET = hand the whole Word RAM back to the Main CPU
011700  1e 39 00 ff 80 03        move.b $00FF8003.l,d7              ; read the register
011706  02 07 00 03              andi.b #$3,d7                      ; keep DMNA/RET
01170A  0c 07 00 01              cmpi.b #$1,d7                      ; RET = 1, DMNA = 0 ?
01170E  66 e8                    bne.s .L0116F8                     ; not yet: set again
011710  4e 75                    rts                                ; done

; ============================================================================================
; 3.8  Sub_EnsureWordRam : MAKE SURE THIS CPU CAN USE THE WORD RAM          (called at the start of command 6)
; Sets the status byte $FF8020 = 0 if all is well, 1 if this CPU does not own the Word RAM (2M mode only).
; In 1M mode it swaps the banks so that the sub-CPU works in the bank the Main CPU was using (the one that also holds the loaded .X file
; at offset $1000; the glyph bitmap goes to offset 0, which the .X does not use).
; ============================================================================================

Sub_EnsureWordRam:
011712  08 39 00 02 00 ff 80 03  btst #2,$00FF8003.l                ; 1M mode?
01171A  66 00 00 1e              bne.w .L01173A                     ; yes: swap banks
01171E  1e 39 00 ff 80 03        move.b $00FF8003.l,d7              ; 2M mode: read the register
011724  02 07 00 03              andi.b #$3,d7                      ; DMNA/RET bits
011728  0c 07 00 02              cmpi.b #$2,d7                      ; DMNA = 1, RET = 0: this CPU owns the Word RAM
01172C  67 00 00 1a              beq.w .L011748                     ;   fine
011730  13 fc 00 01 00 ff 80 20  move.b #$1,$00FF8020.l             ; not ours: status = 1 (error)
011738  4e 75                    rts                                ; return
.L01173A:
01173A  61 00 ff 7c              bsr.w Sub_FlipWordRam              ; (1M) swap the banks
01173E  13 fc 00 00 00 ff 80 20  move.b #$0,$00FF8020.l             ; status = 0 (ok)
011746  4e 75                    rts                                ; return
.L011748:
011748  13 fc 00 00 00 ff 80 20  move.b #$0,$00FF8020.l             ; (2M, owned) status = 0
011750  4e 75                    rts                                ; return

; ============================================================================================
; 3.9  Sub_Cmd11_DrawString : ALTERNATE STRING RENDERER (command byte $11, NOT used by the dialogue path)
; Takes up to 63 character codes from Word RAM $0C0000 and draws 8x16 glyphs with 16 bytes per glyph. The font file in use has 24-byte
; 12x16 glyphs, so this appears to be left over from an earlier font. The Main CPU code in the dump never sends command $11.
; ============================================================================================

Sub_Cmd11_DrawString:
0110EA  61 00 06 26              bsr.w Sub_EnsureWordRam            ; check Word RAM ownership
0110EE  4a 39 00 ff 80 20        tst.b $00FF8020.l                  ; status byte
0110F4  66 00 fe c4              bne.w Sub_Cmd06_Abort              ; error: abort
0110F8  41 f9 00 0c 00 00        lea $000C0000.l,a0                 ; A0 = string in Word RAM (input)
0110FE  43 fa 00 5e              lea $5E(pc)                        ; A1 = local buffer ($1115E)
011102  70 3e                    moveq #62,d0                       ; copy at most 63 words
.L011104:
011104  32 d8                    move.w (a0)+,(a1)+                 ; copy a code
011106  67 00 00 06              beq.w .L01110E                     ; stop at the zero word
01110A  51 c8 ff f8              dbf d0,.L011104                    ; next
.L01110E:
01110E  42 51                    clr.w (a1)                         ; terminate
011110  41 fa 00 4c              lea $4C(pc)                        ; A0 = local copy
011114  43 f9 00 0c 00 00        lea $000C0000.l,a1                 ; A1 = output area in Word RAM
01111A  47 f9 00 ff 80 4e        lea $00FF804E.l,a3                 ; A3 = font generator input $FF804E
011120  49 eb 00 02              lea $2(a3),a4                      ; A4 = output $FF8050
011124  4b ec 00 04              lea $4(a4),a5                      ; A5 = output $FF8054
011128  33 f9 00 ff 80 14 00..   move.w $00FF8014.l,$00FF804C.l     ; colour word from comm register $FF8014 -> $FF804C
.L011132:
011132  70 00                    moveq #0,d0                        ; D0 = 0
011134  30 18                    move.w (a0)+,d0                    ; D0 = next character code
011136  67 00 00 1e              beq.w .L011156                     ; zero: finished
01113A  61 00 06 26              bsr.w Sub_GlyphIndex               ; glyph number
01113E  45 f9 00 01 50 00        lea $00015000.l,a2                 ; A2 = font base
011144  e9 48                    lsl.w #4,d0                        ; D0 *= 16 bytes per glyph (8x16 format)
011146  d4 c0                    adda.w d0,a2                       ; A2 -> glyph
011148  70 07                    moveq #7,d0                        ; 8 words = 16 rows of 8 pixels
.L01114A:
01114A  36 9a                    move.w (a2)+,(a3)                  ; 2 rows (16 bits) to the font generator
01114C  22 d4                    move.l (a4),(a1)+                  ; 8 pixels of row 1 as 4 bytes
01114E  22 d5                    move.l (a5),(a1)+                  ; 8 pixels of row 2 as 4 bytes
011150  51 c8 ff f8              dbf d0,.L01114A                    ; next 2 rows
011154  60 dc                    bra.s .L011132                     ; next character
.L011156:
011156  61 00 05 60              bsr.w Sub_FlipWordRam              ; hand the bank to the Main CPU
01115A  60 00 f5 0c              bra.w Sub_CommandDone              ; command finished

; ============================================================================================
; 4.1  TRAP #15 FUNCTION $16 : OPEN A WINDOW  (save the screen under it, then draw the frame)
; In : D1 = x, D2 = y, D3 = w, D4 = h (see 4.4 for the exact meaning). The rectangle values come from $FF90B6..$FF90C5, which the script fills
; with its "011D ... 0E80/0E84/0E88/0E8C" assignments. The routine moves them into D0..D3 for the helpers.
; ============================================================================================

Trap16_WindowOpen:
FF2054  61 00 41 7a              bsr.w Wait_8Frames                 ; wait 8 frames (Wait_8Frames) before opening the window
FF2058  4e 4c                    trap #12                           ; TRAP #12: lock out the V-blank VDP update
FF205A  30 01                    move.w d1,d0                       ; D0 = x
FF205C  32 02                    move.w d2,d1                       ; D1 = y
FF205E  34 03                    move.w d3,d2                       ; D2 = w
FF2060  36 04                    move.w d4,d3                       ; D3 = h
FF2062  61 00 49 b4              bsr.w Win_SaveBackground           ; save the name-table cells that the window will cover (Win_SaveBackground)
FF2066  61 00 4a e0              bsr.w Win_DrawFrameA               ; draw the frame, style A (Win_DrawFrameA)
FF206A  4e 4d                    trap #13                           ; TRAP #13: unlock
FF206C  4e 75                    rts                                ; return

; ============================================================================================
; 4.2  TRAP #15 FUNCTION $30 : DRAW A STYLE-B FRAME (no background save).  Script call $38 -> $201D3C loads $FF90B6.. and calls it
; ============================================================================================

Trap30_FrameB:
FF206E  61 00 41 60              bsr.w Wait_8Frames                 ; wait 8 frames
FF2072  4e 4c                    trap #12                           ; TRAP #12
FF2074  30 01                    move.w d1,d0                       ; D0 = x
FF2076  32 02                    move.w d2,d1                       ; D1 = y
FF2078  34 03                    move.w d3,d2                       ; D2 = w
FF207A  36 04                    move.w d4,d3                       ; D3 = h
FF207C  61 00 4b 32              bsr.w Win_DrawFrameB               ; draw the frame with the other tile set (Win_DrawFrameB)
FF2080  4e 4d                    trap #13                           ; TRAP #13
FF2082  4e 75                    rts                                ; return

; ============================================================================================
; 4.3  TRAP #15 FUNCTION $18 : CLOSE A WINDOW  (restore the saved name-table cells)
; Same four values as for open. Because there is ONE save buffer ($FFF026) only the most recently opened window can be restored.
; ============================================================================================

Trap18_WindowClose:
FF2030  4e 4c                    trap #12                           ; TRAP #12
FF2032  30 01                    move.w d1,d0                       ; D0 = x
FF2034  32 02                    move.w d2,d1                       ; D1 = y
FF2036  34 03                    move.w d3,d2                       ; D2 = w
FF2038  36 04                    move.w d4,d3                       ; D3 = h
FF203A  61 00 4a 1a              bsr.w Win_RestoreBackground        ; write the saved cells back (Win_RestoreBackground)
FF203E  4e 4d                    trap #13                           ; TRAP #13
FF2040  4e 75                    rts                                ; return

; ============================================================================================
; 4.4  Win_SaveBackground : COPY THE NAME-TABLE CELLS UNDER THE WINDOW INTO $FFF026
; In : D0 = x, D1 = y, D2 = w, D3 = h.  THE RECTANGLE:  x, y = column and row of the frame's top-left corner (in 8x8 cells);
; w = width of the INTERIOR in tiles (the frame adds one cell on each side, so the window is w+2 cells wide);
; h = number of TEXT LINES (a text line is 16 pixels = 2 tile rows; the frame adds one row above and below, so the window is 2h+2 rows high).
; Example from the dump: x=8, y=21, w=21, h=2 -> a 23 x 6 cell window, text starting at column 9, row 22 = ($FF90B8)+1, ($FF90BC)+1.
; Text inside a window of width w holds floor(w/3) character pairs, i.e. 2*floor(w/3) characters per line (w=21: 14, w=28: 18).
; ============================================================================================

Win_SaveBackground:
FF6A18  4e 4c                    trap #12                           ; TRAP #12 (lock)
FF6A1A  48 e7 f0 60              movem.l a2/a1/d3/d2/d1/d0,-(a7)    ; save registers
FF6A1E  d0 40                    add.w d0,d0                        ; x * 2 (each name-table cell is 2 bytes)
FF6A20  ef 49                    lsl.w #7,d1                        ; y * 128 (a row of the 64-cell wide plane is 128 bytes)
FF6A22  d2 40                    add.w d0,d1                        ; D1 = name-table address of the top-left cell
FF6A24  43 f8 f0 26              lea $F026.w,a1                     ; A1 = save buffer
FF6A28  45 f9 00 c0 00 00        lea $00C00000.l,a2                 ; A2 = VDP data port
FF6A2E  52 42                    addq.w #1,d2                       ; D2 = w+1: the DBF loop will run w+2 times (frame + interior)
FF6A30  d6 43                    add.w d3,d3                        ; D3 = 2h
FF6A32  52 43                    addq.w #1,d3                       ; D3 = 2h+1: the DBF loop will run 2h+2 rows
.LFF6A34:
FF6A34  3f 01                    move.w d1,-(a7)                    ; push the row address
FF6A36  61 00 00 cc              bsr.w Win_SetVramRead              ; set the VDP to READ the name table at this row (Win_SetVramRead)
FF6A3A  54 8f                    addq.l #2,a7                       ; drop the argument
FF6A3C  3f 02                    move.w d2,-(a7)                    ; save the column counter
.LFF6A3E:
FF6A3E  32 d2                    move.w (a2),(a1)+                  ; read one cell from the VDP into the buffer...
FF6A40  51 ca ff fc              dbf d2,.LFF6A3E                    ; ...for the whole row
FF6A44  34 1f                    move.w (a7)+,d2                    ; restore the column counter
FF6A46  06 41 00 80              addi.w #$80,d1                     ; next row (+128 bytes)
FF6A4A  51 cb ff e8              dbf d3,.LFF6A34                    ; repeat for all rows
FF6A4E  4c df 06 0f              movem.l (a7)+,d0-d3/a1-a2          ; restore registers
FF6A52  4e 4d                    trap #13                           ; TRAP #13
FF6A54  4e 75                    rts                                ; return

; ============================================================================================
; 4.5  Win_RestoreBackground : WRITE THE SAVED CELLS BACK TO THE NAME TABLE
; Mirror image of Win_SaveBackground: same rectangle arithmetic, but the VDP is set to WRITE and the buffer is the source.
; ============================================================================================

Win_RestoreBackground:
FF6A56  4e 4c                    trap #12                           ; TRAP #12
FF6A58  48 e7 f0 60              movem.l a2/a1/d3/d2/d1/d0,-(a7)
FF6A5C  d0 40                    add.w d0,d0                        ; x * 2
FF6A5E  ef 49                    lsl.w #7,d1                        ; y * 128
FF6A60  d2 40                    add.w d0,d1                        ; D1 = top-left cell address
FF6A62  43 f8 f0 26              lea $F026.w,a1                     ; A1 = save buffer
FF6A66  45 f9 00 c0 00 00        lea $00C00000.l,a2                 ; A2 = VDP data port
FF6A6C  52 42                    addq.w #1,d2                       ; D2 = w+1 (w+2 cells per row)
FF6A6E  d6 43                    add.w d3,d3                        ; D3 = 2h
FF6A70  52 43                    addq.w #1,d3                       ; D3 = 2h+1 (2h+2 rows)
.LFF6A72:
FF6A72  3f 01                    move.w d1,-(a7)                    ; push the row address
FF6A74  61 00 00 62              bsr.w Win_SetVramWrite             ; set the VDP to WRITE the name table at this row (Win_SetVramWrite)
FF6A78  54 8f                    addq.l #2,a7                       ; drop the argument
FF6A7A  3f 02                    move.w d2,-(a7)                    ; save the column counter
.LFF6A7C:
FF6A7C  34 99                    move.w (a1)+,(a2)                  ; write one saved cell back...
FF6A7E  51 ca ff fc              dbf d2,.LFF6A7C                    ; ...for the whole row
FF6A82  34 1f                    move.w (a7)+,d2                    ; restore the column counter
FF6A84  06 41 00 80              addi.w #$80,d1                     ; next row
FF6A88  51 cb ff e8              dbf d3,.LFF6A72                    ; repeat
FF6A8C  4c df 06 0f              movem.l (a7)+,d0-d3/a1-a2          ; restore registers
FF6A90  4e 4d                    trap #13                           ; TRAP #13
FF6A92  4e 75                    rts                                ; return

; ============================================================================================
; 4.6  Win_SetVramWrite / Win_SetVramRead : POINT THE VDP AT A VRAM ADDRESS
; The address is passed on the stack as a word (at 12(SP) after the register save). The 32-bit VDP command is built as:
;     WRITE: bit 30 set, bit 31 clear  ->  $4000xxxx    READ: bits 31 and 30 clear  ->  $0000xxxx   with address bits 15,14 moved to the low word.
; ============================================================================================

Win_SetVramWrite:
FF6AD8  48 e7 81 00              movem.l d7/d0,-(a7)                ; save registers
FF6ADC  3e 2f 00 0c              move.w $C(a7),d7                   ; D7.w = VRAM address argument
FF6AE0  30 07                    move.w d7,d0                       ; D0 = address
FF6AE2  48 47                    swap d7                            ; address bits 13..0 go to the high word
FF6AE4  08 87 00 1f              bclr #31,d7                        ; clear bit 31
FF6AE8  08 c7 00 1e              bset #30,d7                        ; set bit 30 = VRAM write
FF6AEC  e5 58                    rol.w #2,d0                        ; rotate address bits 15,14 to bits 1,0
FF6AEE  02 40 00 03              andi.w #$3,d0                      ; keep them
FF6AF2  3e 00                    move.w d0,d7                       ; low word = A15:A14
FF6AF4  4e 4c                    trap #12                           ; lock
FF6AF6  23 c7 00 c0 00 04        move.l d7,$00C00004.l              ; VDP control port <- command
FF6AFC  4e 4d                    trap #13                           ; unlock
FF6AFE  4c df 00 81              movem.l (a7)+,d0/d7                ; restore registers
FF6B02  4e 75                    rts                                ; return

Win_SetVramRead:
FF6B04  48 e7 81 00              movem.l d7/d0,-(a7)                ; (Win_SetVramRead) save registers
FF6B08  3e 2f 00 0c              move.w $C(a7),d7                   ; D7.w = VRAM address argument
FF6B0C  30 07                    move.w d7,d0                       ; D0 = address
FF6B0E  48 47                    swap d7                            ; address bits 13..0 to the high word
FF6B10  08 87 00 1f              bclr #31,d7                        ; clear bit 31
FF6B14  08 87 00 1e              bclr #30,d7                        ; clear bit 30 = VRAM read
FF6B18  e5 58                    rol.w #2,d0                        ; rotate A15,A14 down
FF6B1A  02 40 00 03              andi.w #$3,d0                      ; keep them
FF6B1E  3e 00                    move.w d0,d7                       ; low word = A15:A14
FF6B20  4e 4c                    trap #12                           ; lock
FF6B22  23 c7 00 c0 00 04        move.l d7,$00C00004.l              ; VDP control port <- command
FF6B28  4e 4d                    trap #13                           ; unlock
FF6B2A  4c df 00 81              movem.l (a7)+,d0/d7                ; restore registers
FF6B2E  4e 75                    rts                                ; return

; ============================================================================================
; 4.7  Win_DrawFrameA : DRAW THE WINDOW FRAME (style A) INTO THE NAME TABLE
; The frame is built from the system UI tiles (file SYSPCG.ARC, 16 tiles). Cell values = tile number + $E000 (palette 3, priority 1):
;     $94 = corner   $95 = horizontal edge   $96 = vertical edge   $9B = interior fill   (flip bits: $0800 horizontal, $1000 vertical)
; so tile $90 is SYSPCG tile 0 and $94..$9B are SYSPCG tiles 4..11. The four corners are one tile drawn with the flip bits:
;     top-left $E094   top-right $E894 (H flip)   bottom-left $F094 (V flip)   bottom-right $F894 (H+V flip)
; Total size: (w+2) cells wide, (2h+2) rows high: 1 top row, 2h interior rows, 1 bottom row.
; ============================================================================================

Win_DrawFrameA:
FF6B48  48 e7 ff fe              movem.l a6/a5/a4/a3/a2/a1/a0/d7/d6/d5/d4/d3/d2/d1/d0,-(a7) ; save all registers
FF6B4C  61 00 00 ca              bsr.w Win_FramePrep                ; prepare: D2 = w-1, D3 = 2h-1, D1 = top-left address, VDP write address set (see 4.8)
FF6B50  4e 4c                    trap #12                           ; TRAP #12 (lock)
FF6B52  43 f9 00 c0 00 00        lea $00C00000.l,a1                 ; A1 = VDP data port
FF6B58  32 bc e0 94              move.w #$E094,(a1)                 ; top-left corner
FF6B5C  3f 02                    move.w d2,-(a7)                    ; save the width counter
.LFF6B5E:
FF6B5E  32 bc e0 95              move.w #$E095,(a1)                 ; top edge cell...
FF6B62  51 ca ff fa              dbf d2,.LFF6B5E                    ; ...repeated w times
FF6B66  34 1f                    move.w (a7)+,d2                    ; restore the counter
FF6B68  32 bc e8 94              move.w #$E894,(a1)                 ; top-right corner (horizontal flip)
FF6B6C  06 41 00 80              addi.w #$80,d1                     ; next row
.LFF6B70:
FF6B70  61 00 d0 f8              bsr.w Vdp_SetWriteAddr             ; set the VDP write address for this row
FF6B74  3f 02                    move.w d2,-(a7)                    ; save the width counter
FF6B76  32 bc e0 96              move.w #$E096,(a1)                 ; left edge
.LFF6B7A:
FF6B7A  32 bc e0 9b              move.w #$E09B,(a1)                 ; interior fill cell...
FF6B7E  51 ca ff fa              dbf d2,.LFF6B7A                    ; ...repeated w times
FF6B82  34 1f                    move.w (a7)+,d2                    ; restore the counter
FF6B84  32 bc e8 96              move.w #$E896,(a1)                 ; right edge (horizontal flip)
FF6B88  06 41 00 80              addi.w #$80,d1                     ; next row
FF6B8C  51 cb ff e2              dbf d3,.LFF6B70                    ; repeat for 2h interior rows
FF6B90  61 00 d0 d8              bsr.w Vdp_SetWriteAddr             ; set the write address of the bottom row
FF6B94  32 bc f0 94              move.w #$F094,(a1)                 ; bottom-left corner (vertical flip)
FF6B98  3f 02                    move.w d2,-(a7)                    ; save the counter
.LFF6B9A:
FF6B9A  32 bc f0 95              move.w #$F095,(a1)                 ; bottom edge (vertical flip)...
FF6B9E  51 ca ff fa              dbf d2,.LFF6B9A                    ; ...w times
FF6BA2  34 1f                    move.w (a7)+,d2                    ; restore the counter
FF6BA4  32 bc f8 94              move.w #$F894,(a1)                 ; bottom-right corner (both flips)
FF6BA8  4e 4d                    trap #13                           ; TRAP #13
FF6BAA  4c df 7f ff              movem.l (a7)+,d0-d7/a0-a6          ; restore registers
FF6BAE  4e 75                    rts                                ; return

; ============================================================================================
; 4.8  FRAME PREPARATION: D0=x D1=y D2=w D3=h  ->  D2 = w-1, D3 = 2h-1 (0 if h = 0), D1 = name-table address, VDP write address set
; Alternate entries not listed in full: $FF6C30 (D3 is a row count, not doubled), $FF6C48 (draws on the name table at VRAM +$2000).
; ============================================================================================

Win_FramePrep:
FF6C18  53 42                    subq.w #1,d2                       ; D2 = w-1 (the top-edge loop writes w cells)
FF6C1A  d6 43                    add.w d3,d3                        ; D3 = 2h
FF6C1C  67 02                    beq.s .LFF6C20                     ; h = 0: leave D3 = 0
FF6C1E  53 43                    subq.w #1,d3                       ; D3 = 2h-1 (the interior loop runs 2h times)
.LFF6C20:
FF6C20  ef 49                    lsl.w #7,d1                        ; D1 = y * 128
FF6C22  d0 40                    add.w d0,d0                        ; D0 = x * 2
FF6C24  d2 40                    add.w d0,d1                        ; D1 = name-table address of the top-left cell
FF6C26  4e 4c                    trap #12                           ; lock
FF6C28  61 00 d0 40              bsr.w Vdp_SetWriteAddr             ; point the VDP at it (write)
FF6C2C  4e 4d                    trap #13                           ; unlock
FF6C2E  4e 75                    rts                                ; return

; ============================================================================================
; 4.9  Vdp_SetWriteAddr : POINT THE VDP AT A VRAM ADDRESS FOR WRITING (D1 = VRAM address)  -  used by the frame code
; Builds the VDP command long $4000xxxx (bits 13..0 of the address) with address bits 15,14 in the low word.
; ============================================================================================

Vdp_SetWriteAddr:
FF3C6A  3f 01                    move.w d1,-(a7)                    ; save D1
FF3C6C  30 01                    move.w d1,d0                       ; D0 = address
FF3C6E  02 41 7f ff              andi.w #$7FFF,d1                   ; address bits 13..0
FF3C72  00 41 40 00              ori.w #$4000,d1                    ; + VRAM write command bits
FF3C76  48 41                    swap d1                            ; command to the high half
FF3C78  e5 58                    rol.w #2,d0                        ; rotate address bits 15,14 down...
FF3C7A  02 40 00 03              andi.w #$3,d0                      ; ...D0 = A15:A14
FF3C7E  32 00                    move.w d0,d1                       ; low half of the command
FF3C80  23 c1 00 c0 00 04        move.l d1,$00C00004.l              ; VDP control port <- command
FF3C86  32 1f                    move.w (a7)+,d1                    ; restore D1
FF3C88  4e 75                    rts                                ; return

; ============================================================================================
; 4.10  TRAP #12 / TRAP #13 : LOCK AND UNLOCK VDP ACCESS    (vectors $B0 / $B4 -> jump table $FFFD60 / $FFFD66)
; The V-blank handler ($FF3D3E) skips its VDP update routine while the high byte of $FF800E is non-zero. TRAP #12 saves the word
; at $FF800E into $FFFA34 and sets that byte to $FF; TRAP #13 restores it. There is ONE save slot, so the pair cannot be nested;
; callers that nest it (like Call13_ShowMessage) save and restore $FF800E on the stack themselves.
; ============================================================================================

Trap12_VdpLock:
FF78BC  31 f8 80 0e fa 34        move.w $800E.w,$FA34.w             ; save the flag word
FF78C2  50 f8 80 0e              st $800E.w                         ; set the high byte to $FF: VDP busy
FF78C6  4e 73                    rte                                ; return from exception

Trap13_VdpUnlock:
FF78C8  31 f8 fa 34 80 0e        move.w $FA34.w,$800E.w             ; restore the flag word
FF78CE  4e 73                    rte                                ; return from exception

; ============================================================================================
; 4.11  Wait_8Frames : EIGHT CALLS TO Wait_VBlank
; Window opening therefore pauses for 8 frames (about 0.13 s at 60 Hz).
; ============================================================================================

Wait_8Frames:
FF61D0  61 00 00 20              bsr.w Wait_VBlank                  ; wait one vertical blank, eight times in a row
FF61D4  61 00 00 1c              bsr.w Wait_VBlank
FF61D8  61 00 00 18              bsr.w Wait_VBlank
FF61DC  61 00 00 14              bsr.w Wait_VBlank
FF61E0  61 00 00 10              bsr.w Wait_VBlank
FF61E4  61 00 00 0c              bsr.w Wait_VBlank
FF61E8  61 00 00 08              bsr.w Wait_VBlank
FF61EC  61 00 00 04              bsr.w Wait_VBlank
FF61F0  4e 75                    rts                                ; return

; ============================================================================================
; 4.12  TRAP #15 FUNCTION $1E : CLEAR A WINDOW AREA  (fill the rectangle with a blank cell, no frame)
; Same four values as open/close. Used by two engine routines ($202684, $202C42) and by resident system code.
; ============================================================================================

Trap1E_WindowClear:
FF2042  4e 4c                    trap #12                           ; TRAP #12
FF2044  30 01                    move.w d1,d0                       ; D0 = x
FF2046  32 02                    move.w d2,d1                       ; D1 = y
FF2048  34 03                    move.w d3,d2                       ; D2 = w
FF204A  36 04                    move.w d4,d3                       ; D3 = h
FF204C  61 00 47 98              bsr.w Win_ClearArea                ; fill the area (Win_ClearArea)
FF2050  4e 4d                    trap #13                           ; TRAP #13
FF2052  4e 75                    rts                                ; return

; ============================================================================================
; 4.13  Win_ClearArea : WRITE A BLANK NAME-TABLE CELL OVER THE WHOLE (w+2) x (2h+2) RECTANGLE
; The blank cell is $8180: priority 1, palette 0, tile $180.
; ============================================================================================

Win_ClearArea:
FF67E6  4e 4c                    trap #12                           ; TRAP #12
FF67E8  52 42                    addq.w #1,d2                       ; D2 = w+1 (w+2 cells per row)
FF67EA  d6 43                    add.w d3,d3                        ; D3 = 2h
FF67EC  52 43                    addq.w #1,d3                       ; D3 = 2h+1 (2h+2 rows)
FF67EE  ef 49                    lsl.w #7,d1                        ; y * 128
FF67F0  d0 40                    add.w d0,d0                        ; x * 2
FF67F2  d2 40                    add.w d0,d1                        ; D1 = name-table address of the top-left cell
.LFF67F4:
FF67F4  61 00 d4 74              bsr.w Vdp_SetWriteAddr             ; point the VDP at the start of this row
FF67F8  3f 02                    move.w d2,-(a7)                    ; save the column counter
.LFF67FA:
FF67FA  33 fc 81 80 00 c0 00 00  move.w #$8180,$00C00000.l          ; write one blank cell...
FF6802  51 ca ff f6              dbf d2,.LFF67FA                    ; ...w+2 times
FF6806  06 41 00 80              addi.w #$80,d1                     ; next row
FF680A  34 1f                    move.w (a7)+,d2                    ; restore the column counter
FF680C  51 cb ff e6              dbf d3,.LFF67F4                    ; repeat for all rows
FF6810  4e 4d                    trap #13                           ; TRAP #13
FF6812  4e 75                    rts                                ; return

; ============================================================================================
; 4.14  Win_DrawFrameB : FRAME STYLE B   (identical structure to Win_DrawFrameA; tiles $98 corner, $99 top/bottom edge, $9A side edge, $9B fill)
; Reached by TRAP #15 function $30, i.e. script call $38 ($201D3C). No background is saved.
; ============================================================================================

Win_DrawFrameB:
FF6BB0  48 e7 ff fe              movem.l a6/a5/a4/a3/a2/a1/a0/d7/d6/d5/d4/d3/d2/d1/d0,-(a7) ; save all registers
FF6BB4  4e 4c                    trap #12                           ; TRAP #12
FF6BB6  61 00 00 60              bsr.w Win_FramePrep                ; prepare D2 = w-1, D3 = 2h-1, D1 = address (Win_FramePrep)
FF6BBA  43 f9 00 c0 00 00        lea $00C00000.l,a1                 ; A1 = VDP data port
FF6BC0  32 bc e0 98              move.w #$E098,(a1)                 ; top-left corner
FF6BC4  3f 02                    move.w d2,-(a7)                    ; save the width counter
.LFF6BC6:
FF6BC6  32 bc e0 99              move.w #$E099,(a1)                 ; top edge...
FF6BCA  51 ca ff fa              dbf d2,.LFF6BC6                    ; ...w cells
FF6BCE  34 1f                    move.w (a7)+,d2                    ; restore the counter
FF6BD0  32 bc e8 98              move.w #$E898,(a1)                 ; top-right corner (H flip)
FF6BD4  06 41 00 80              addi.w #$80,d1                     ; next row
.LFF6BD8:
FF6BD8  61 00 d0 90              bsr.w Vdp_SetWriteAddr             ; set the VDP write address for this row
FF6BDC  3f 02                    move.w d2,-(a7)                    ; save the counter
FF6BDE  32 bc e0 9a              move.w #$E09A,(a1)                 ; left edge
.LFF6BE2:
FF6BE2  32 bc e0 9b              move.w #$E09B,(a1)                 ; interior fill...
FF6BE6  51 ca ff fa              dbf d2,.LFF6BE2                    ; ...w cells
FF6BEA  34 1f                    move.w (a7)+,d2                    ; restore the counter
FF6BEC  32 bc e8 9a              move.w #$E89A,(a1)                 ; right edge (H flip)
FF6BF0  06 41 00 80              addi.w #$80,d1                     ; next row
FF6BF4  51 cb ff e2              dbf d3,.LFF6BD8                    ; repeat for 2h interior rows
FF6BF8  61 00 d0 70              bsr.w Vdp_SetWriteAddr             ; set the address of the bottom row
FF6BFC  32 bc f0 98              move.w #$F098,(a1)                 ; bottom-left corner (V flip)
FF6C00  3f 02                    move.w d2,-(a7)                    ; save the counter
.LFF6C02:
FF6C02  32 bc f0 99              move.w #$F099,(a1)                 ; bottom edge (V flip)...
FF6C06  51 ca ff fa              dbf d2,.LFF6C02                    ; ...w cells
FF6C0A  34 1f                    move.w (a7)+,d2                    ; restore the counter
FF6C0C  32 bc f8 98              move.w #$F898,(a1)                 ; bottom-right corner (H and V flip)
FF6C10  4e 4d                    trap #13                           ; TRAP #13
FF6C12  4c df 7f ff              movem.l (a7)+,d0-d7/a0-a6          ; restore registers
FF6C16  4e 75                    rts                                ; return

; ============================================================================================
; 4.15  Win_DrawFrameA ALTERNATE ENTRY POINTS
; $FF6B30 draws the frame on the name table at VRAM +$2000 (the second plane); no caller was found, so it appears unused.
; $FF6B3C draws it with h = number of INTERIOR ROWS (not text lines): the frame is then h+2 rows high. It is called from $FF0B98.
; ============================================================================================

Win_DrawFrameA_Plane2:
FF6B30  48 e7 ff fe              movem.l a6/a5/a4/a3/a2/a1/a0/d7/d6/d5/d4/d3/d2/d1/d0,-(a7) ; save all registers
FF6B34  61 00 01 12              bsr.w Win_FramePrep_Plane2         ; prepare with the address moved by +$2000 (Win_FramePrep_Plane2)
FF6B38  60 00 00 16              bra.w $FF6B50                      ; continue in Win_DrawFrameA after its own prepare step

Win_DrawFrameA_Rows:
FF6B3C  48 e7 ff fe              movem.l a6/a5/a4/a3/a2/a1/a0/d7/d6/d5/d4/d3/d2/d1/d0,-(a7) ; save all registers
FF6B40  61 00 00 ee              bsr.w Win_FramePrep_Rows           ; prepare with h as a row count (Win_FramePrep_Rows)
FF6B44  60 00 00 0a              bra.w $FF6B50                      ; continue in Win_DrawFrameA

; ============================================================================================
; 4.16  Win_FramePrep VARIANTS
; $FF6C30: like Win_FramePrep but D3 = h-1 (interior rows = h).   $FF6C48: like Win_FramePrep but the address gets +$2000 added.
; ============================================================================================

Win_FramePrep_Rows:
FF6C30  53 42                    subq.w #1,d2                       ; D2 = w-1
FF6C32  4a 43                    tst.w d3                           ; h = 0?
FF6C34  67 02                    beq.s .LFF6C38                     ;   yes: leave D3 = 0
FF6C36  53 43                    subq.w #1,d3                       ; D3 = h-1
.LFF6C38:
FF6C38  ef 49                    lsl.w #7,d1                        ; y * 128
FF6C3A  d0 40                    add.w d0,d0                        ; x * 2
FF6C3C  d2 40                    add.w d0,d1                        ; D1 = name-table address
FF6C3E  4e 4c                    trap #12                           ; lock
FF6C40  61 00 d0 28              bsr.w Vdp_SetWriteAddr             ; point the VDP at it
FF6C44  4e 4d                    trap #13                           ; unlock
FF6C46  4e 75                    rts                                ; return

Win_FramePrep_Plane2:
FF6C48  53 42                    subq.w #1,d2                       ; D2 = w-1
FF6C4A  d6 43                    add.w d3,d3                        ; D3 = 2h
FF6C4C  53 43                    subq.w #1,d3                       ; D3 = 2h-1
FF6C4E  ef 49                    lsl.w #7,d1                        ; y * 128
FF6C50  d0 40                    add.w d0,d0                        ; x * 2
FF6C52  d2 40                    add.w d0,d1                        ; D1 = name-table address
FF6C54  06 41 20 00              addi.w #$2000,d1                   ; +$2000: the second plane
FF6C58  4e 4c                    trap #12                           ; lock
FF6C5A  61 00 d0 0e              bsr.w Vdp_SetWriteAddr             ; point the VDP at it
FF6C5E  4e 4d                    trap #13                           ; unlock
FF6C60  4e 75                    rts                                ; return

; ============================================================================================
; 5.1  Print8x8_ByteString : THE SECOND TEXT PATH  -  menus and status text drawn with ready-made 8x8 tiles
; This is NOT the Sega CD pair printer. It writes one name-table cell per BYTE of a zero-terminated byte string (single-byte characters), so the
; text comes from 8x8 tiles that already sit in VRAM, no Sega CD call is made, and half-width ASCII and half-width katakana work.
; In : A0 = byte string, D1 = VRAM address of the first name-table cell (for example y*128 + x*2).   14 callers, e.g. the list menu at $FF0BBC.
; Cell value = tile number + $E000 (priority 1, palette 3):
;      byte  $01..$7F : tile $760 + byte      (so ASCII $20 is tile $780)
;      byte  $80..$FF : tile $71C + byte      (so half-width katakana $A1 is tile $7BD, directly after ASCII $5C = tile $7BC)
; This matches the layout of the decoded SYSFONT.ARC (124 tiles: ASCII $20-$5C, then the 63 half-width katakana $A1-$DF) loaded at
; tile $780. VRAM is not in the dumps, so that load address is inferred. There is no format-code expansion, no line wrapping and no bounds check.
; ============================================================================================

Print8x8_ByteString:
FF3C1C  48 e7 60 40              movem.l a1/d2/d1,-(a7)             ; save A1, D2, D1
FF3C20  43 f9 00 c0 00 00        lea $00C00000.l,a1                 ; A1 = VDP data port
FF3C26  48 e7 c0 00              movem.l d1/d0,-(a7)                ; save D1, D0
FF3C2A  30 01                    move.w d1,d0                       ; D0 = VRAM address of the first cell
FF3C2C  02 41 7f ff              andi.w #$7FFF,d1                   ; address bits 13..0
FF3C30  00 41 40 00              ori.w #$4000,d1                    ; + VRAM write command bits
FF3C34  48 41                    swap d1                            ; command to the high half
FF3C36  e5 58                    rol.w #2,d0                        ; rotate address bits 15,14 down...
FF3C38  02 40 00 03              andi.w #$3,d0                      ; ...D0 = A15:A14
FF3C3C  32 00                    move.w d0,d1                       ; low half of the command
FF3C3E  23 c1 00 c0 00 04        move.l d1,$00C00004.l              ; VDP control port <- command: writes now go to the name table
FF3C44  4c df 00 03              movem.l (a7)+,d0-d1                ; restore D0, D1
FF3C48  32 3c e7 60              move.w #$E760,d1                   ; D1 = cell base for ASCII: tile $760, palette 3, priority 1
FF3C4C  34 3c e7 1c              move.w #$E71C,d2                   ; D2 = cell base for bytes >= $80: tile $71C
.LFF3C50:
FF3C50  70 00                    moveq #0,d0                        ; D0 = 0
FF3C52  10 18                    move.b (a0)+,d0                    ; D0 = next character byte
FF3C54  67 08                    beq.s .LFF3C5E                     ; zero byte = end of string
FF3C56  6b 0c                    bmi.s .LFF3C64                     ; bit 7 set: half-width katakana range
FF3C58  d0 41                    add.w d1,d0                        ; ASCII: cell = byte + $E760
FF3C5A  32 80                    move.w d0,(a1)                     ; write the cell to the name table
FF3C5C  60 f2                    bra.s .LFF3C50                     ; next byte
.LFF3C5E:
FF3C5E  4c df 02 06              movem.l (a7)+,d1-d2/a1             ; restore registers
FF3C62  4e 75                    rts                                ; return
.LFF3C64:
FF3C64  d0 42                    add.w d2,d0                        ; katakana: cell = byte + $E71C
FF3C66  32 80                    move.w d0,(a1)                     ; write the cell
FF3C68  60 e6                    bra.s .LFF3C50                     ; next byte


; ##############################################################################################
;  PART 6   STATUS SCREEN, TRAP #15 FUNCTION $38, HUD, PARTY LIST, LIST MENU AND THE HELPERS THEY USE
;
;  Everything in this part prints through the SECOND text path (Print8x8_ByteString, section 5.1): one name-table
;  cell per byte, ASCII $20-$5C and half-width katakana $A1-$DF.  None of it touches the 12x16 dialogue font or the
;  Sega CD sub CPU.  Full-width Shift-JIS names are first squeezed into half-width bytes (6.9, 6.10).
;
;  CORRECTION to the earlier text of this listing: TRAP #15 function $38 (vector $FF1510 -> bra.w $FF5586) is NOT the
;  tail of the status-panel routine.  It is a separate small routine (6.7) that opens a 28-cell-wide, 2-row-high
;  frame and prints four byte-strings from $FF53C4.  The code at $FF5564-$FF5582 belongs to the status panel (6.6).
; ##############################################################################################

; ============================================================================================
; 6.1  TRAP #15 FUNCTION $26 : STATUS SCREEN  (locks the VDP, builds the text template, draws both pages)
; TRAP #15 table entry $FF1430+4*$26 branches here (see 2.1 for the dispatcher).  The routine only sequences three
; subroutines: $FF1AE0 (not a text routine: prepares the character data), Status_FillFields / Status_FillLists (6.2-6.4),
; which write ASCII + half-width katakana into the RAM template at $FF526A, and Status_DrawBothPages (6.6) which
; draws that template twice, once for each of the two name-table pages (+$20 cells apart).
; ============================================================================================

Trap26_StatusScreen:
FF4F04  4e 4c                    trap #12                           ; lock the VDP (TRAP #12) so the VBlank handler cannot interleave writes
FF4F06  61 00 cb d8              bsr.w $FF1AE0                      ; prepare the character (non-text work)
FF4F0A  61 00 00 0a              bsr.w Status_FillFields            ; 6.2: fill the template fields with numbers and names
FF4F0E  61 00 05 ba              bsr.w Status_DrawBothPages         ; 6.6: draw the template on both pages
FF4F12  4e 4d                    trap #13                           ; unlock the VDP (TRAP #13)
FF4F14  4e 75                    rts                                ; return to the TRAP dispatcher

; ============================================================================================
; 6.2  Status_FillFields : WRITE THE CHARACTER FIELDS INTO THE TEMPLATE
; Entry: none.  A1 = $FF8272 (character record base; the $FFFF8236 table base + $3C), fields are longs at fixed offsets.
; Each field is handled the same way:  A0 = address of the field in the template;  push the field width W;  Pad_Field (6.4a)
; fills W bytes at A0 with spaces;  Num_ToDecimal (6.8) then writes the decimal digits LEFT-aligned over it (leading
; zeros removed, NO terminator written - the pre-blanked spaces remain).  D0 holds the value.
; The first call is different: D0 = the character index ($90B6) and PoolName_ToBytes (6.9) copies the character name.
; Field map (record offset -> template address, width):
;   +$1C0 LEVEL $FF527C w2 | +$140 LP(cur) $FF5289 w3 | +$380 LP(max) $FF528D w3 | +$180 MP(cur) $FF529B w3 | +$3C0 MP(max) $FF529F w3
;   +$000 ATK $FF52AD | +$040 DEF $FF52B5 | +$080 SPD $FF52C3 | +$0C0 INT $FF52CB | +$2C0 MOV $FF52D9 | +$280 CRI $FF52E1
;   +$340 MIS $FF52EF | +$240 EXP $FF52F7 w6 | then 6.3 (equipment lists) | +$B80,+$B40,+$C00,+$C40,+$C80 : skill levels
;   (FF544F, FF5458, FF5460, FF546A, FF5473) | +$9C0 +$A80 +$A40 : ancient-language, sacred-magic, spirit-magic levels (FF548E, FF549B, FF54A7; labels read from the template).
; ============================================================================================

; Status_FillFields:  start of the first field block

Status_FillFields:
FF4F16  43 f8 82 72              lea $8272.w,a1                     ; A1 = character record base
FF4F1A  20 38 90 b6              move.l $90B6.w,d0                  ; D0 = character index
FF4F1E  41 f9 00 ff 52 70        lea $00FF5270.l,a0                 ; A0 -> name field in the template
FF4F24  3f 3c 00 06              move.w #$6,-(a7)                   ; field width 6
FF4F28  61 00 03 28              bsr.w Pad_Field                    ; blank the field
FF4F2C  54 8f                    addq.l #2,a7
FF4F2E  61 00 ea e4              bsr.w PoolName_ToBytes             ; copy the name, converted to half-width bytes (6.9)
FF4F32  20 29 01 c0              move.l $1C0(a1),d0                 ; D0 = LEVEL
FF4F36  41 f9 00 ff 52 7c        lea $00FF527C.l,a0
FF4F3C  3f 3c 00 02              move.w #$2,-(a7)
FF4F40  61 00 03 10              bsr.w Pad_Field
FF4F44  54 8f                    addq.l #2,a7
FF4F46  61 00 ea 22              bsr.w Num_ToDecimal                ; convert to decimal text
FF4F4A  20 29 01 40              move.l $140(a1),d0
FF4F4E  41 f9 00 ff 52 89        lea $00FF5289.l,a0
FF4F54  3f 3c 00 03              move.w #$3,-(a7)
FF4F58  61 00 02 f8              bsr.w Pad_Field
FF4F5C  54 8f                    addq.l #2,a7
FF4F5E  61 00 ea 0a              bsr.w Num_ToDecimal
FF4F62  20 29 03 80              move.l $380(a1),d0
FF4F66  41 f9 00 ff 52 8d        lea $00FF528D.l,a0
FF4F6C  3f 3c 00 03              move.w #$3,-(a7)
FF4F70  61 00 02 e0              bsr.w Pad_Field
FF4F74  54 8f                    addq.l #2,a7
FF4F76  61 00 e9 f2              bsr.w Num_ToDecimal
FF4F7A  20 29 01 80              move.l $180(a1),d0
FF4F7E  41 f9 00 ff 52 9b        lea $00FF529B.l,a0
FF4F84  3f 3c 00 03              move.w #$3,-(a7)
FF4F88  61 00 02 c8              bsr.w Pad_Field
FF4F8C  54 8f                    addq.l #2,a7
FF4F8E  61 00 e9 da              bsr.w Num_ToDecimal
FF4F92  20 29 03 c0              move.l $3C0(a1),d0
FF4F96  41 f9 00 ff 52 9f        lea $00FF529F.l,a0
FF4F9C  3f 3c 00 03              move.w #$3,-(a7)
FF4FA0  61 00 02 b0              bsr.w Pad_Field
FF4FA4  54 8f                    addq.l #2,a7
FF4FA6  61 00 e9 c2              bsr.w Num_ToDecimal
FF4FAA  20 29 00 00              move.l $0(a1),d0
FF4FAE  41 f9 00 ff 52 ad        lea $00FF52AD.l,a0
FF4FB4  3f 3c 00 03              move.w #$3,-(a7)
FF4FB8  61 00 02 98              bsr.w Pad_Field
FF4FBC  54 8f                    addq.l #2,a7
FF4FBE  61 00 e9 aa              bsr.w Num_ToDecimal
FF4FC2  20 29 00 40              move.l $40(a1),d0
FF4FC6  41 f9 00 ff 52 b5        lea $00FF52B5.l,a0
FF4FCC  3f 3c 00 03              move.w #$3,-(a7)
FF4FD0  61 00 02 80              bsr.w Pad_Field
FF4FD4  54 8f                    addq.l #2,a7
FF4FD6  61 00 e9 92              bsr.w Num_ToDecimal
FF4FDA  20 29 00 80              move.l $80(a1),d0
FF4FDE  41 f9 00 ff 52 c3        lea $00FF52C3.l,a0
FF4FE4  3f 3c 00 03              move.w #$3,-(a7)
FF4FE8  61 00 02 68              bsr.w Pad_Field
FF4FEC  54 8f                    addq.l #2,a7
FF4FEE  61 00 e9 7a              bsr.w Num_ToDecimal
FF4FF2  20 29 00 c0              move.l $C0(a1),d0
FF4FF6  41 f9 00 ff 52 cb        lea $00FF52CB.l,a0
FF4FFC  3f 3c 00 03              move.w #$3,-(a7)
FF5000  61 00 02 50              bsr.w Pad_Field
FF5004  54 8f                    addq.l #2,a7
FF5006  61 00 e9 62              bsr.w Num_ToDecimal
FF500A  20 29 02 c0              move.l $2C0(a1),d0
FF500E  41 f9 00 ff 52 d9        lea $00FF52D9.l,a0
FF5014  3f 3c 00 03              move.w #$3,-(a7)
FF5018  61 00 02 38              bsr.w Pad_Field
FF501C  54 8f                    addq.l #2,a7
FF501E  61 00 e9 4a              bsr.w Num_ToDecimal
FF5022  20 29 02 80              move.l $280(a1),d0
FF5026  41 f9 00 ff 52 e1        lea $00FF52E1.l,a0
FF502C  3f 3c 00 03              move.w #$3,-(a7)
FF5030  61 00 02 20              bsr.w Pad_Field
FF5034  54 8f                    addq.l #2,a7
FF5036  61 00 e9 32              bsr.w Num_ToDecimal
FF503A  20 29 03 40              move.l $340(a1),d0
FF503E  41 f9 00 ff 52 ef        lea $00FF52EF.l,a0
FF5044  3f 3c 00 03              move.w #$3,-(a7)
FF5048  61 00 02 08              bsr.w Pad_Field
FF504C  54 8f                    addq.l #2,a7
FF504E  61 00 e9 1a              bsr.w Num_ToDecimal
FF5052  20 29 02 40              move.l $240(a1),d0
FF5056  41 f9 00 ff 52 f7        lea $00FF52F7.l,a0
FF505C  3f 3c 00 06              move.w #$6,-(a7)
FF5060  61 00 01 f0              bsr.w Pad_Field
FF5064  54 8f                    addq.l #2,a7
FF5066  61 00 e9 02              bsr.w Num_ToDecimal
FF506A  61 00 00 c4              bsr.w Status_FillLists             ; second block: equipment/skill lists (6.3)
FF506E  20 29 0b 80              move.l $B80(a1),d0
FF5072  41 f9 00 ff 54 4f        lea $00FF544F.l,a0
FF5078  3f 3c 00 02              move.w #$2,-(a7)
FF507C  61 00 01 d4              bsr.w Pad_Field
FF5080  54 8f                    addq.l #2,a7
FF5082  61 00 e8 e6              bsr.w Num_ToDecimal
FF5086  20 29 0b 40              move.l $B40(a1),d0
FF508A  41 f9 00 ff 54 58        lea $00FF5458.l,a0
FF5090  3f 3c 00 02              move.w #$2,-(a7)
FF5094  61 00 01 bc              bsr.w Pad_Field
FF5098  54 8f                    addq.l #2,a7
FF509A  61 00 e8 ce              bsr.w Num_ToDecimal
FF509E  20 29 0c 00              move.l $C00(a1),d0
FF50A2  41 f9 00 ff 54 60        lea $00FF5460.l,a0
FF50A8  3f 3c 00 02              move.w #$2,-(a7)
FF50AC  61 00 01 a4              bsr.w Pad_Field
FF50B0  54 8f                    addq.l #2,a7
FF50B2  61 00 e8 b6              bsr.w Num_ToDecimal
FF50B6  20 29 0c 40              move.l $C40(a1),d0
FF50BA  41 f9 00 ff 54 6a        lea $00FF546A.l,a0
FF50C0  3f 3c 00 02              move.w #$2,-(a7)
FF50C4  61 00 01 8c              bsr.w Pad_Field
FF50C8  54 8f                    addq.l #2,a7
FF50CA  61 00 e8 9e              bsr.w Num_ToDecimal
FF50CE  20 29 0c 80              move.l $C80(a1),d0
FF50D2  41 f9 00 ff 54 73        lea $00FF5473.l,a0
FF50D8  3f 3c 00 02              move.w #$2,-(a7)
FF50DC  61 00 01 74              bsr.w Pad_Field
FF50E0  54 8f                    addq.l #2,a7
FF50E2  61 00 e8 86              bsr.w Num_ToDecimal
FF50E6  20 29 09 c0              move.l $9C0(a1),d0
FF50EA  41 f9 00 ff 54 8e        lea $00FF548E.l,a0
FF50F0  3f 3c 00 02              move.w #$2,-(a7)
FF50F4  61 00 01 5c              bsr.w Pad_Field
FF50F8  54 8f                    addq.l #2,a7
FF50FA  61 00 e8 6e              bsr.w Num_ToDecimal
FF50FE  20 29 0a 80              move.l $A80(a1),d0
FF5102  41 f9 00 ff 54 9b        lea $00FF549B.l,a0
FF5108  3f 3c 00 02              move.w #$2,-(a7)
FF510C  61 00 01 44              bsr.w Pad_Field
FF5110  54 8f                    addq.l #2,a7
FF5112  61 00 e8 56              bsr.w Num_ToDecimal
FF5116  20 29 0a 40              move.l $A40(a1),d0
FF511A  41 f9 00 ff 54 a7        lea $00FF54A7.l,a0
FF5120  3f 3c 00 02              move.w #$2,-(a7)
FF5124  61 00 01 2c              bsr.w Pad_Field
FF5128  54 8f                    addq.l #2,a7
FF512A  61 00 e8 3e              bsr.w Num_ToDecimal
FF512E  4e 75                    rts

; ============================================================================================
; 6.3  Status_FillLists : BLANK THE LIST FIELDS AND FILL EQUIPMENT / ITEM / SPELL NAMES
; First blanks six 13-byte lines at $FF5310,$FF532D,...,$FF53A1 and four 28-byte lines at $FF53C4..$FF541B (the four
; lines TRAP #15 function $38 later prints, 6.7).  Then, for six records (A3 = base+$640, stride $40, one long each; A2 = base+$7C0,
; same stride): a non-zero A3 long is a 1-based line number - that line of the six gets "*" ($2A) as its first cell - and the
; A2 long (+9) is the pool string number printed on the line with PoolName_ToBytes; a zero A3 prints pool string 9 (blank).
; The last loop walks the eight longs at base+$7C0 (stride $40) and writes each name after the marker column of the
; line addressed by the pointer table $FF54AA (6.5b).  (Exact meaning of the records is inferred from the code only.)
; ============================================================================================

Status_FillLists:
FF5130  43 f8 82 72              lea $8272.w,a1                     ; A1 = character base
FF5134  41 f9 00 ff 53 10        lea $00FF5310.l,a0
FF513A  3f 3c 00 0d              move.w #$D,-(a7)
FF513E  61 00 01 12              bsr.w Pad_Field
FF5142  54 8f                    addq.l #2,a7
FF5144  41 f9 00 ff 53 2d        lea $00FF532D.l,a0
FF514A  3f 3c 00 0d              move.w #$D,-(a7)
FF514E  61 00 01 02              bsr.w Pad_Field
FF5152  54 8f                    addq.l #2,a7
FF5154  41 f9 00 ff 53 4a        lea $00FF534A.l,a0
FF515A  3f 3c 00 0d              move.w #$D,-(a7)
FF515E  61 00 00 f2              bsr.w Pad_Field
FF5162  54 8f                    addq.l #2,a7
FF5164  41 f9 00 ff 53 67        lea $00FF5367.l,a0
FF516A  3f 3c 00 0d              move.w #$D,-(a7)
FF516E  61 00 00 e2              bsr.w Pad_Field
FF5172  54 8f                    addq.l #2,a7
FF5174  41 f9 00 ff 53 84        lea $00FF5384.l,a0
FF517A  3f 3c 00 0d              move.w #$D,-(a7)
FF517E  61 00 00 d2              bsr.w Pad_Field
FF5182  54 8f                    addq.l #2,a7
FF5184  41 f9 00 ff 53 a1        lea $00FF53A1.l,a0
FF518A  3f 3c 00 0d              move.w #$D,-(a7)
FF518E  61 00 00 c2              bsr.w Pad_Field
FF5192  54 8f                    addq.l #2,a7
FF5194  41 f9 00 ff 53 c4        lea $00FF53C4.l,a0
FF519A  3f 3c 00 1c              move.w #$1C,-(a7)
FF519E  61 00 00 b2              bsr.w Pad_Field
FF51A2  54 8f                    addq.l #2,a7
FF51A4  41 f9 00 ff 53 e1        lea $00FF53E1.l,a0
FF51AA  3f 3c 00 1c              move.w #$1C,-(a7)
FF51AE  61 00 00 a2              bsr.w Pad_Field
FF51B2  54 8f                    addq.l #2,a7
FF51B4  41 f9 00 ff 53 fe        lea $00FF53FE.l,a0
FF51BA  3f 3c 00 1c              move.w #$1C,-(a7)
FF51BE  61 00 00 92              bsr.w Pad_Field
FF51C2  54 8f                    addq.l #2,a7
FF51C4  41 f9 00 ff 54 1b        lea $00FF541B.l,a0
FF51CA  3f 3c 00 1c              move.w #$1C,-(a7)
FF51CE  61 00 00 82              bsr.w Pad_Field
FF51D2  54 8f                    addq.l #2,a7
FF51D4  45 e9 07 c0              lea $7C0(a1),a2                    ; A2 = records at +$7C0 (pool string numbers)
FF51D8  47 e9 06 40              lea $640(a1),a3                    ; A3 = records at +$640 (line numbers)
FF51DC  41 f9 00 ff 53 10        lea $00FF5310.l,a0
FF51E2  7e 05                    moveq #5,d7                        ; six equipment lines
.LFF51E4:
FF51E4  20 13                    move.l (a3),d0
FF51E6  67 00 00 2c              beq.w .LFF5214
FF51EA  53 80                    subq.l #1,d0
FF51EC  48 e7 80 80              movem.l a0/d0,-(a7)
FF51F0  41 f9 00 ff 54 aa        lea $00FF54AA.l,a0
FF51F6  e5 48                    lsl.w #2,d0
FF51F8  20 70 00 00              movea.l $0(a0,d0.w),a0
FF51FC  10 bc 00 2a              move.b #$2A,(a0)                   ; put "*" in the first cell of that line
FF5200  4c df 01 01              movem.l (a7)+,d0/a0
FF5204  ed 48                    lsl.w #6,d0
FF5206  20 32 00 00              move.l $0(a2,d0.w),d0
FF520A  06 40 00 09              addi.w #$9,d0
FF520E  61 00 e8 04              bsr.w PoolName_ToBytes             ; name -> half-width bytes
FF5212  60 06                    bra.s .LFF521A
.LFF5214:
FF5214  70 09                    moveq #9,d0                        ; empty slot: pool string number 9 (blank/dash line)
FF5216  61 00 e7 fc              bsr.w PoolName_ToBytes
.LFF521A:
FF521A  41 e8 00 1d              lea $1D(a0),a0                     ; next 29-byte line
FF521E  47 eb 00 40              lea $40(a3),a3
FF5222  51 cf ff c0              dbf d7,.LFF51E4
FF5226  47 f9 00 ff 54 aa        lea $00FF54AA.l,a3                 ; second loop: eight list lines
FF522C  45 e9 07 c0              lea $7C0(a1),a2
FF5230  7e 07                    moveq #7,d7
.LFF5232:
FF5232  20 12                    move.l (a2),d0
FF5234  67 10                    beq.s .LFF5246
FF5236  06 40 00 09              addi.w #$9,d0
FF523A  20 53                    movea.l (a3),a0
FF523C  d1 fc 00 00 00 01        adda.l #$1,a0                      ; skip the marker column
FF5242  61 00 e7 d0              bsr.w PoolName_ToBytes
.LFF5246:
FF5246  58 8b                    addq.l #4,a3
FF5248  45 ea 00 40              lea $40(a2),a2
FF524C  51 cf ff e4              dbf d7,.LFF5232
FF5250  4e 75                    rts

; ============================================================================================
; 6.4a  Pad_Field : FILL A TEMPLATE FIELD WITH SPACES
; Entry: A0 = field address;  width W on the stack (word, pushed before the BSR).  Registers preserved.
; ============================================================================================

Pad_Field:
FF5252  48 e7 80 80              movem.l a0/d0,-(a7)                ; save A0, D0
FF5256  30 2f 00 0c              move.w $C(a7),d0                   ; D0 = W (stack arg: 8 bytes of saved regs + 4 return address = offset $C)
FF525A  53 40                    subq.w #1,d0
.LFF525C:
FF525C  10 fc 00 20              move.b #$20,(a0)+                  ; store W spaces
FF5260  51 c8 ff fa              dbf d0,.LFF525C
FF5264  4c df 01 01              movem.l (a7)+,d0/a0
FF5268  4e 75                    rts                                ; return

; ============================================================================================
; 6.5  DATA : STATUS-PANEL TEXT TEMPLATE  ($FF526A-$FF54A9, 28 cells wide per line)
; Half-width katakana labels (decoded on each line; CP932 single bytes $A1-$DF) and ASCII; each zero byte ends one screen line.
; ASCII labels: LEVEL, LP, MP, ATK, DEF, SPD, INT, MOV, CRI, MIS, EXP.  Katakana labels (readings): ﾌﾞｷ weapon, ﾀﾃ shield,
; ﾖﾛｲ armor, ｱｼ feet, ｳﾃﾞ arms, ｿﾉﾀ other; headings "-- ｿｳﾋﾞ --" (equipment), "-- ｱｲﾃﾑ --" (items), "-- ｷﾞﾉｳ ﾚﾍﾞﾙ --"
; (skill level), "-- ﾏﾎｳ ﾚﾍﾞﾙ --" (magic level).  The first six bytes after the page start (ﾃﾞｨｰﾄﾞ) are a default name that
; Status_FillFields overwrites.  A translation can use plain ASCII here: Print8x8_ByteString maps $20-$5C to the ASCII tiles.
; ============================================================================================
FF526A  20 20 20 20 20 20 c3 de  dc.b $20,$20,$20,$20,$20,$20,$C3,$DE,$A8,$B0,$C4,$DE,$20,$4C,$45,$56 ; "      ﾃﾞｨｰﾄﾞ LEV"
FF527A  45 4c 20 20 00 20 20 20  dc.b $45,$4C,$20,$20,$00,$20,$20,$20,$20,$20,$20,$4C,$50,$20,$3A,$20 ; "EL  |      LP : "
FF528A  20 20 2f 20 20 20 00 20  dc.b $20,$20,$2F,$20,$20,$20,$00,$20,$20,$20,$20,$20,$20,$4D,$50,$20 ; "  /   |      MP "
FF529A  3a 20 20 20 2f 20 20 20  dc.b $3A,$20,$20,$20,$2F,$20,$20,$20,$00,$20,$20,$20,$20,$20,$20,$41 ; ":   /   |      A"
FF52AA  54 4b 3a 20 20 20 20 44  dc.b $54,$4B,$3A,$20,$20,$20,$20,$44,$45,$46,$3A,$20,$20,$20,$00,$20 ; "TK:    DEF:   | "
FF52BA  20 20 20 20 20 53 50 44  dc.b $20,$20,$20,$20,$20,$53,$50,$44,$3A,$20,$20,$20,$20,$49,$4E,$54 ; "     SPD:    INT"
FF52CA  3a 20 20 20 00 20 20 20  dc.b $3A,$20,$20,$20,$00,$20,$20,$20,$20,$20,$20,$4D,$4F,$56,$3A,$20 ; ":   |      MOV: "
FF52DA  20 20 20 43 52 49 3a 20  dc.b $20,$20,$20,$43,$52,$49,$3A,$20,$20,$20,$00,$20,$20,$20,$20,$20 ; "   CRI:   |     "
FF52EA  20 4d 49 53 3a 20 20 20  dc.b $20,$4D,$49,$53,$3A,$20,$20,$20,$20,$45,$58,$50,$3A,$20,$20,$20 ; " MIS:    EXP:   "
FF52FA  20 20 20 20 20 00 2d 2d  dc.b $20,$20,$20,$20,$20,$00,$2D,$2D,$20,$BF,$B3,$CB,$DE,$20,$2D,$2D ; "     |-- ｿｳﾋﾞ --"
FF530A  00 20 cc de b7 3a 20 20  dc.b $00,$20,$CC,$DE,$B7,$3A,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20 ; "| ﾌﾞｷ:          "
FF531A  20 20 20 20 20 20 20 20  dc.b $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$00,$20,$C0 ; "             | ﾀ"
FF532A  c3 20 3a 20 20 20 20 20  dc.b $C3,$20,$3A,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20 ; "ﾃ :             "
FF533A  20 20 20 20 20 20 20 20  dc.b $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$00,$20,$D6,$DB,$B2,$3A ; "          | ﾖﾛｲ:"
FF534A  20 20 20 20 20 20 20 20  dc.b $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20 ; "                "
FF535A  20 20 20 20 20 20 20 00  dc.b $20,$20,$20,$20,$20,$20,$20,$00,$20,$B1,$BC,$20,$3A,$20,$20,$20 ; "       | ｱｼ :   "
FF536A  20 20 20 20 20 20 20 20  dc.b $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20 ; "                "
FF537A  20 20 20 20 00 20 b3 c3  dc.b $20,$20,$20,$20,$00,$20,$B3,$C3,$DE,$3A,$20,$20,$20,$20,$20,$20 ; "    | ｳﾃﾞ:      "
FF538A  20 20 20 20 20 20 20 20  dc.b $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20 ; "                "
FF539A  20 00 20 bf c9 c0 3a 20  dc.b $20,$00,$20,$BF,$C9,$C0,$3A,$20,$20,$20,$20,$20,$20,$20,$20,$20 ; " | ｿﾉﾀ:         "
FF53AA  20 20 20 20 20 20 20 20  dc.b $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$00,$2D ; "              |-"
FF53BA  2d 20 b1 b2 c3 d1 20 2d  dc.b $2D,$20,$B1,$B2,$C3,$D1,$20,$2D,$2D,$00,$20,$20,$20,$20,$20,$20 ; "- ｱｲﾃﾑ --|      "
FF53CA  20 20 20 20 20 20 20 20  dc.b $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20 ; "                "
FF53DA  20 20 20 20 20 20 00 20  dc.b $20,$20,$20,$20,$20,$20,$00,$20,$20,$20,$20,$20,$20,$20,$20,$20 ; "      |         "
FF53EA  20 20 20 20 20 20 20 20  dc.b $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20 ; "                "
FF53FA  20 20 20 00 20 20 20 20  dc.b $20,$20,$20,$00,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20 ; "   |            "
FF540A  20 20 20 20 20 20 20 20  dc.b $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20 ; "                "
FF541A  00 20 20 20 20 20 20 20  dc.b $00,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20 ; "|               "
FF542A  20 20 20 20 20 20 20 20  dc.b $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$00,$2D,$2D ; "             |--"
FF543A  20 b7 de c9 b3 20 da cd  dc.b $20,$B7,$DE,$C9,$B3,$20,$DA,$CD,$DE,$D9,$20,$2D,$2D,$00,$20,$C0 ; " ｷﾞﾉｳ ﾚﾍﾞﾙ --| ﾀ"
FF544A  c3 20 20 20 3a 20 20 20  dc.b $C3,$20,$20,$20,$3A,$20,$20,$20,$B9,$DD,$20,$20,$20,$3A,$20,$20 ; "ﾃ   :   ｹﾝ   :  "
FF545A  20 d8 ae b3 c3 3a 20 20  dc.b $20,$D8,$AE,$B3,$C3,$3A,$20,$20,$00,$20,$C4,$CB,$DE,$20,$20,$3A ; " ﾘｮｳﾃ:  | ﾄﾋﾞ  :"
FF546A  20 20 20 b5 c9 ce ba 20  dc.b $20,$20,$20,$B5,$C9,$CE,$BA,$20,$3A,$20,$20,$00,$2D,$2D,$20,$CF ; "   ｵﾉﾎｺ :  |-- ﾏ"
FF547A  ce b3 20 da cd de d9 20  dc.b $CE,$B3,$20,$DA,$CD,$DE,$D9,$20,$2D,$2D,$00,$20,$BA,$C0,$DE,$B2 ; "ﾎｳ ﾚﾍﾞﾙ --| ｺﾀﾞｲ"
FF548A  ba de 20 3a 20 20 20 20  dc.b $BA,$DE,$20,$3A,$20,$20,$20,$20,$20,$BC,$DD,$BE,$B2,$CF,$CE,$B3 ; "ｺﾞ :     ｼﾝｾｲﾏﾎｳ"
FF549A  3a 20 20 00 20 be b2 da  dc.b $3A,$20,$20,$00,$20,$BE,$B2,$DA,$B2,$CF,$CE,$B3,$3A,$20,$20,$00 ; ":  | ｾｲﾚｲﾏﾎｳ:  |"

; ============================================================================================
; 6.5b  DATA : TABLE OF LINE POINTERS INTO THE TEMPLATE  ($FF54AA, 8 longs)
; Used by 6.3 (the "*" marker and the eight list lines).
; ============================================================================================
FF54AA  00 ff 53 c5              dc.l $00FF53C5
FF54AE  00 ff 53 d3              dc.l $00FF53D3
FF54B2  00 ff 53 e2              dc.l $00FF53E2
FF54B6  00 ff 53 f0              dc.l $00FF53F0
FF54BA  00 ff 53 ff              dc.l $00FF53FF
FF54BE  00 ff 54 0d              dc.l $00FF540D
FF54C2  00 ff 54 1c              dc.l $00FF541C
FF54C6  00 ff 54 2a              dc.l $00FF542A

; ============================================================================================
; 6.6  Status_DrawBothPages / Status_DrawPanel : DRAW THE TEMPLATE TWICE (PAGE 1 AND PAGE 2)
; $FF54CA: sets the page word $FF5584 to $20 (cells), draws, issues VDP command $54000000 (write VRAM $1000 region,
; plane scroll data) and a $0100 data word - this is the horizontal scroll word that offsets page 2 - then repeats with
; the page word 0 and scroll 0.  $FF5506 draws one page: frame (Win_DrawFrameA at x = 1 + page), three runs of text
; lines (9 + 9 + 7 lines) via Print8x8_ByteString at name-table address $84 + 2*page, each separated by $80 (one row),
; each run starting with a Wait_VBlank so the VDP is not overrun, and finally the portrait ($FF5EC0, not text).
; ============================================================================================

; Status_DrawBothPages:

Status_DrawBothPages:
FF54CA  33 fc 00 20 00 ff 55 84  move.w #$20,$00FF5584.l            ; page offset = $20 cells
FF54D2  61 00 00 32              bsr.w Status_DrawPanel             ; draw page 2
FF54D6  23 fc 54 00 00 00 00..   move.l #$54000000,$00C00004.l      ; VDP command: write VRAM
FF54E0  33 fc 01 00 00 c0 00 00  move.w #$100,$00C00000.l           ; data word = $0100 (scroll)
FF54E8  42 79 00 ff 55 84        clr.w $00FF5584.l                  ; page offset = 0
FF54EE  61 00 00 16              bsr.w Status_DrawPanel             ; draw page 1
FF54F2  23 fc 54 00 00 00 00..   move.l #$54000000,$00C00004.l
FF54FC  33 fc 00 00 00 c0 00 00  move.w #$0,$00C00000.l             ; data word = 0
FF5504  4e 75                    rts                                ; return

; Status_DrawPanel:

Status_DrawPanel:
FF5506  70 01                    moveq #1,d0                        ; D0 = x = 1 + page
FF5508  d0 79 00 ff 55 84        add.w $00FF5584.l,d0
FF550E  72 00                    moveq #0,d1                        ; D1 = y = 0
FF5510  74 1c                    moveq #28,d2                       ; D2 = interior width-1 = 28
FF5512  76 0d                    moveq #13,d3                       ; D3 = height
FF5514  61 00 16 32              bsr.w Win_DrawFrameA               ; draw the frame (4.x)
FF5518  41 f9 00 ff 52 6a        lea $00FF526A.l,a0                 ; A0 -> template line 0
FF551E  32 3c 00 84              move.w #$84,d1                     ; D1 = name-table address $84 ...
FF5522  d2 79 00 ff 55 84        add.w $00FF5584.l,d1               ; ... + 2 * page offset
FF5528  d2 79 00 ff 55 84        add.w $00FF5584.l,d1
FF552E  7e 08                    moveq #8,d7                        ; first run: nine lines
FF5530  61 00 0c c0              bsr.w Wait_VBlank                  ; wait for V-blank
.LFF5534:
FF5534  61 00 e6 e6              bsr.w Print8x8_ByteString          ; print one template line (advances A0 past its zero)
FF5538  06 41 00 80              addi.w #$80,d1                     ; next row ($80 = one name-table row)
FF553C  51 cf ff f6              dbf d7,.LFF5534
FF5540  7e 08                    moveq #8,d7                        ; second run: nine lines
FF5542  61 00 0c ae              bsr.w Wait_VBlank
.LFF5546:
FF5546  61 00 e6 d4              bsr.w Print8x8_ByteString
FF554A  06 41 00 80              addi.w #$80,d1
FF554E  51 cf ff f6              dbf d7,.LFF5546
FF5552  7e 06                    moveq #6,d7                        ; third run: seven lines
FF5554  61 00 0c 9c              bsr.w Wait_VBlank
.LFF5558:
FF5558  61 00 e6 c2              bsr.w Print8x8_ByteString
FF555C  06 41 00 80              addi.w #$80,d1
FF5560  51 cf ff f6              dbf d7,.LFF5558
FF5564  20 38 90 b6              move.l $90B6.w,d0                  ; D0 = character index
FF5568  53 40                    subq.w #1,d0
FF556A  c0 fc 00 03              mulu.w #$3,d0                      ; *3 + 1: portrait slot
FF556E  52 40                    addq.w #1,d0
FF5570  32 3c 30 20              move.w #$3020,d1                   ; D1 = name-table position of the portrait
FF5574  76 02                    moveq #2,d3
FF5576  d6 79 00 ff 55 84        add.w $00FF5584.l,d3
FF557C  78 01                    moveq #1,d4
FF557E  61 00 09 40              bsr.w $FF5EC0                      ; load + draw the portrait (graphics)
FF5582  4e 75                    rts

; ============================================================================================
; 6.7  TRAP #15 FUNCTION $38 : INFO BOX  (frame 28 x 2, four lines from $FF53C4)
; Vector: $FF1430+4*$38 = $FF1510 holds "bra.w $FF5586".  Locks the VDP, draws a frame at x=1,y=15 whose
; interior is 28 cells wide and 2 text lines high (D3 = 2: window (28+2) x (2*2+2)), then prints the four 28-byte lines
; that Status_FillLists (6.3) blanked at $FF53C4,$FF53E1,$FF53FE,$FF541B, one per call to Print8x8_ByteString, starting
; at name-table address $804 (row 16, column 2) and stepping $80 (one row) per line.  The text is ASCII and half-width
; katakana only.  The routine runs for the "item/skill description" box used by the status screen.
; Nothing in it uses the message buffer, so a translation just edits the template bytes (6.5).
; ============================================================================================

; Trap38_InfoBox:

Trap38_InfoBox:
FF5586  4e 4c                    trap #12                           ; lock VDP
FF5588  70 01                    moveq #1,d0                        ; D0 = x = 1
FF558A  72 0f                    moveq #15,d1                       ; D1 = y = 15
FF558C  74 1c                    moveq #28,d2                       ; D2 = width-1 = 28
FF558E  76 02                    moveq #2,d3                        ; D3 = text lines = 2
FF5590  61 00 15 b6              bsr.w Win_DrawFrameA               ; draw the frame (Win_DrawFrameA)
FF5594  41 f9 00 ff 53 c4        lea $00FF53C4.l,a0                 ; A0 -> first of the four lines
FF559A  7e 03                    moveq #3,d7                        ; four lines
FF559C  32 3c 08 04              move.w #$804,d1                    ; D1 = name-table address $804
.LFF55A0:
FF55A0  61 00 e6 7a              bsr.w Print8x8_ByteString          ; print one line (A0 advances past the zero)
FF55A4  06 41 00 80              addi.w #$80,d1                     ; next row
FF55A8  51 cf ff f6              dbf d7,.LFF55A0
FF55AC  4e 4d                    trap #13                           ; unlock VDP
FF55AE  4e 75                    rts                                ; return

; Variable used by 6.6:  $FF5584 = page offset in cells (0 or $20); data, not code.
FF5584  00 00                    dc.w $0000

; ============================================================================================
; 6.8  Num_ToDecimal : D0 (LONG) -> LEFT-ALIGNED ASCII DECIMAL TEXT AT (A0), ZERO-TERMINATED
; Entry: D0 = value (0 or negative prints a single "0"), A0 = destination.  No terminator is written.  Registers preserved.  Works in a scratch buffer at
; $FFEE82: for each power of ten in the table at $FF39F0 (10^9 ... 10) the digit is found by repeated subtraction
; (helper $FF39D2: returns the quotient in D2, remainder in D0), the last digit is the remainder.  Leading "0" characters
; are skipped when the digits are copied to (A0); the copy stops at the buffer terminator, which is not copied.
; ============================================================================================

Num_ToDecimal:
FF396A  2f 08                    move.l a0,-(a7)                    ; save A0
FF396C  4a 80                    tst.l d0                           ; zero?
FF396E  67 5a                    beq.s .LFF39CA                     ; yes: print "0"
FF3970  6b 58                    bmi.s .LFF39CA                     ; negative: also "0"
FF3972  48 e7 f0 c0              movem.l a1/a0/d3/d2/d1/d0,-(a7)
FF3976  2f 08                    move.l a0,-(a7)
FF3978  41 f8 ee 82              lea $EE82.w,a0                     ; A0 = scratch buffer $FFEE82
FF397C  91 fc 00 00 00 01        suba.l #$1,a0
FF3982  43 fa 00 68              lea $68(pc)                        ; A1 -> power-of-ten table - 4
FF3986  76 08                    moveq #8,d3                        ; nine powers
.LFF3988:
FF3988  52 88                    addq.l #1,a0
FF398A  58 89                    addq.l #4,a1
FF398C  10 bc 00 30              move.b #$30,(a0)                   ; start the digit at "0"
FF3990  b0 91                    cmp.l (a1),d0                      ; value < power?
FF3992  65 08                    bcs.s .LFF399C
FF3994  22 11                    move.l (a1),d1
FF3996  61 00 00 3a              bsr.w .LFF39D2                     ; D2 = quotient, D0 = remainder
FF399A  d5 10                    add.b d2,(a0)                      ; digit = "0" + quotient
.LFF399C:
FF399C  51 cb ff ea              dbf d3,.LFF3988
FF39A0  52 88                    addq.l #1,a0                       ; last digit
FF39A2  10 bc 00 30              move.b #$30,(a0)
FF39A6  d1 18                    add.b d0,(a0)+                     ; digit = "0" + remainder
FF39A8  42 18                    clr.b (a0)+                        ; terminator of the scratch buffer
FF39AA  22 5f                    movea.l (a7)+,a1
FF39AC  41 f8 ee 82              lea $EE82.w,a0                     ; skip leading "0"s...
.LFF39B0:
FF39B0  0c 18 00 30              cmpi.b #$30,(a0)+
FF39B4  66 02                    bne.s .LFF39B8
FF39B6  60 f8                    bra.s .LFF39B0
.LFF39B8:
FF39B8  53 48                    subq.w #1,a0
.LFF39BA:
FF39BA  10 18                    move.b (a0)+,d0                    ; copy the digits (not the terminator) to the caller
FF39BC  67 04                    beq.s .LFF39C2
FF39BE  12 c0                    move.b d0,(a1)+
FF39C0  60 f8                    bra.s .LFF39BA
.LFF39C2:
FF39C2  4c df 03 0f              movem.l (a7)+,d0-d3/a0-a1
FF39C6  20 5f                    movea.l (a7)+,a0
FF39C8  4e 75                    rts
.LFF39CA:
FF39CA  10 fc 00 30              move.b #$30,(a0)+                  ; 0 or negative: write "0"
FF39CE  20 5f                    movea.l (a7)+,a0
FF39D0  4e 75                    rts

; Num_Div10pow:
.LFF39D2:
FF39D2  4a 80                    tst.l d0                           ; repeated subtraction divide
FF39D4  67 14                    beq.s .LFF39EA
FF39D6  74 00                    moveq #0,d2
.LFF39D8:
FF39D8  90 81                    sub.l d1,d0
FF39DA  67 06                    beq.s .LFF39E2
FF39DC  6b 08                    bmi.s .LFF39E6
FF39DE  52 82                    addq.l #1,d2
FF39E0  60 f6                    bra.s .LFF39D8
.LFF39E2:
FF39E2  52 82                    addq.l #1,d2
FF39E4  4e 75                    rts
.LFF39E6:
FF39E6  d0 81                    add.l d1,d0
FF39E8  4e 75                    rts
.LFF39EA:
FF39EA  70 00                    moveq #0,d0
FF39EC  74 00                    moveq #0,d2                        ; (entry used when D0 = 0)
FF39EE  4e 75                    rts

; ============================================================================================
; 6.9  PoolName_ToBytes : COPY A POOL STRING (SHIFT-JIS) TO (A0) AS HALF-WIDTH BYTES
; Entry: D0 = pool string number, A0 = destination (no terminator is written).  The index table is the word array at
; $20E000 (Word RAM, loaded with the overlay) and the strings are at $20E400 + index.  Each Shift-JIS code is converted
; by Kana_ToHalfWidth (6.10) to two bytes (the second may be a space).  Strings end with a zero byte.
; ============================================================================================

PoolName_ToBytes:
FF3A14  48 e7 80 90              movem.l a3/a0/d0,-(a7)             ; save A3, A0, D0
FF3A18  d0 40                    add.w d0,d0                        ; word index
FF3A1A  47 f9 00 20 e0 00        lea $0020E000.l,a3                 ; index table
FF3A20  30 33 00 00              move.w $0(a3,d0.w),d0              ; D0 = offset of the string
FF3A24  47 f9 00 20 e4 00        lea $0020E400.l,a3                 ; string pool
FF3A2A  47 f3 00 00              lea $0(a3,d0.w),a3
.LFF3A2E:
FF3A2E  10 1b                    move.b (a3)+,d0                    ; next code: high byte
FF3A30  67 18                    beq.s .LFF3A4A                     ; zero = end of string
FF3A32  e1 48                    lsl.w #8,d0
FF3A34  10 1b                    move.b (a3)+,d0                    ; low byte
FF3A36  61 00 10 d2              bsr.w Kana_ToHalfWidth             ; D0.w = 2 half-width bytes
FF3A3A  0c 00 00 20              cmpi.b #$20,d0                     ; second byte a space?
FF3A3E  67 04                    beq.s .LFF3A44
FF3A40  e1 58                    rol.w #8,d0                        ; no: write the first byte...
FF3A42  10 c0                    move.b d0,(a0)+
.LFF3A44:
FF3A44  e1 58                    rol.w #8,d0                        ; ...(or only) the other
FF3A46  10 c0                    move.b d0,(a0)+
FF3A48  60 e4                    bra.s .LFF3A2E
.LFF3A4A:
FF3A4A  4c df 09 01              movem.l (a7)+,d0/a0/a3
FF3A4E  4e 75                    rts

; ============================================================================================
; 6.9b  Num_ToDigits3 : D1 (0-999) -> THREE ASCII DIGITS AT (A0), LEADING ZEROS BLANKED
; Entry: D1 = value, A0 = three-byte destination.  Values >= 1000 print "999".  Leading zeros become spaces, so
; " 7" style right alignment results.  Used by the HUD for LP/MP and by the party list.
; ============================================================================================

Num_ToDigits3:
FF3A50  3f 07                    move.w d7,-(a7)                    ; save D7
FF3A52  7e 00                    moveq #0,d7                        ; D7 = "digit seen" flag
FF3A54  74 30                    moveq #48,d2                       ; D2 = "0"
FF3A56  0c 40 03 e8              cmpi.w #$3E8,d0                    ; < 1000?
FF3A5A  64 00 00 4c              bcc.w .LFF3AA8
FF3A5E  3f 02                    move.w d2,-(a7)
FF3A60  82 fc 00 64              divu.w #$64,d1                     ; hundreds = D1 / 100
FF3A64  d2 42                    add.w d2,d1
FF3A66  b2 42                    cmp.w d2,d1
FF3A68  66 06                    bne.s .LFF3A70                     ; zero?
FF3A6A  32 3c 00 20              move.w #$20,d1                     ; yes: space
FF3A6E  60 02                    bra.s .LFF3A72
.LFF3A70:
FF3A70  7e 01                    moveq #1,d7                        ; else mark seen
.LFF3A72:
FF3A72  11 41 00 00              move.b d1,$0(a0)                   ; store hundreds
FF3A76  42 41                    clr.w d1
FF3A78  48 41                    swap d1
FF3A7A  82 fc 00 0a              divu.w #$A,d1                      ; tens = remainder / 10
FF3A7E  d2 42                    add.w d2,d1
FF3A80  b2 42                    cmp.w d2,d1
FF3A82  66 00 00 10              bne.w .LFF3A94
FF3A86  4a 47                    tst.w d7                           ; seen yet?
FF3A88  66 06                    bne.s .LFF3A90
FF3A8A  32 3c 00 20              move.w #$20,d1                     ; no: blank
FF3A8E  60 04                    bra.s .LFF3A94
.LFF3A90:
FF3A90  32 3c 00 30              move.w #$30,d1                     ; yes: "0"
.LFF3A94:
FF3A94  11 41 00 01              move.b d1,$1(a0)                   ; store tens
FF3A98  42 41                    clr.w d1
FF3A9A  48 41                    swap d1
FF3A9C  d2 42                    add.w d2,d1
FF3A9E  11 41 00 02              move.b d1,$2(a0)                   ; units = remainder
FF3AA2  34 1f                    move.w (a7)+,d2
FF3AA4  3e 1f                    move.w (a7)+,d7
FF3AA6  4e 75                    rts
.LFF3AA8:
FF3AA8  10 fc 00 39              move.b #$39,(a0)+                  ; >= 1000: "999"
FF3AAC  10 fc 00 39              move.b #$39,(a0)+
FF3AB0  10 fc 00 39              move.b #$39,(a0)+
FF3AB4  3e 1f                    move.w (a7)+,d7
FF3AB6  4e 75                    rts

; ============================================================================================
; 6.10  Kana_ToHalfWidth : ONE FULL-WIDTH SHIFT-JIS CODE (D0.w) -> TWO HALF-WIDTH BYTES (D0.w)
; Searches the 95-entry table at $FF4BA6 (6.11b) for the code in D0; a zero code ends the table.  Found: D0.w = the two
; half-width bytes (second byte $20 when the character needs only one).  Not found: D0.w = $2020 (two spaces).
; ============================================================================================

Kana_ToHalfWidth:
FF4B0A  48 e7 40 40              movem.l a1/d1,-(a7)                ; save A1, D1
FF4B0E  43 f9 00 ff 4b a6        lea $00FF4BA6.l,a1                 ; A1 -> conversion table
.LFF4B14:
FF4B14  32 19                    move.w (a1)+,d1                    ; D1 = table code
FF4B16  67 08                    beq.s .LFF4B20                     ; 0 = end: not found
FF4B18  b2 40                    cmp.w d0,d1                        ; match?
FF4B1A  67 0e                    beq.s .LFF4B2A
FF4B1C  54 89                    addq.l #2,a1                       ; skip the two replacement bytes
FF4B1E  60 f4                    bra.s .LFF4B14
.LFF4B20:
FF4B20  30 3c 20 20              move.w #$2020,d0                   ; not found: two spaces
FF4B24  4c df 02 02              movem.l (a7)+,d1/a1
FF4B28  4e 75                    rts
.LFF4B2A:
FF4B2A  30 11                    move.w (a1),d0                     ; found: D0 = the replacement bytes
FF4B2C  4c df 02 02              movem.l (a7)+,d1/a1
FF4B30  4e 75                    rts

; ============================================================================================
; 6.9c  DATA : POWERS OF TEN FOR Num_ToDecimal  ($FF39F0, 9 longs)
; ============================================================================================
FF39F0  3b 9a ca 00              dc.l $3B9ACA00
FF39F4  05 f5 e1 00              dc.l $05F5E100
FF39F8  00 98 96 80              dc.l $00989680
FF39FC  00 0f 42 40              dc.l $000F4240
FF3A00  00 01 86 a0              dc.l $000186A0
FF3A04  00 00 27 10              dc.l $00002710
FF3A08  00 00 03 e8              dc.l $000003E8
FF3A0C  00 00 00 64              dc.l $00000064
FF3A10  00 00 00 0a              dc.l $0000000A

; ============================================================================================
; 6.11a  DATA : LIST OF FULL-WIDTH KATAKANA CODES  ($FF4B32-$FF4BA5)
; A zero-terminated array of 57 Shift-JIS words ($8392 ヲ, $8340 ァ ... $8393 ン, $817C －).  Not referenced by the print routines in this
; listing (probably the name-entry cursor order); shown so that the data between code and the conversion table is accounted for.
; ============================================================================================
FF4B32  83 92                    dc.w $8392
FF4B34  83 40                    dc.w $8340
FF4B36  83 42                    dc.w $8342
FF4B38  83 44                    dc.w $8344
FF4B3A  83 46                    dc.w $8346
FF4B3C  83 48                    dc.w $8348
FF4B3E  83 83                    dc.w $8383
FF4B40  83 85                    dc.w $8385
FF4B42  83 87                    dc.w $8387
FF4B44  83 62                    dc.w $8362
FF4B46  81 5b                    dc.w $815B
FF4B48  83 41                    dc.w $8341
FF4B4A  83 43                    dc.w $8343
FF4B4C  83 45                    dc.w $8345
FF4B4E  83 47                    dc.w $8347
FF4B50  83 49                    dc.w $8349
FF4B52  83 4a                    dc.w $834A
FF4B54  83 4c                    dc.w $834C
FF4B56  83 4e                    dc.w $834E
FF4B58  83 50                    dc.w $8350
FF4B5A  83 52                    dc.w $8352
FF4B5C  83 54                    dc.w $8354
FF4B5E  83 56                    dc.w $8356
FF4B60  83 58                    dc.w $8358
FF4B62  83 5a                    dc.w $835A
FF4B64  83 5c                    dc.w $835C
FF4B66  83 5e                    dc.w $835E
FF4B68  83 60                    dc.w $8360
FF4B6A  83 63                    dc.w $8363
FF4B6C  83 65                    dc.w $8365
FF4B6E  83 67                    dc.w $8367
FF4B70  83 69                    dc.w $8369
FF4B72  83 6a                    dc.w $836A
FF4B74  83 6b                    dc.w $836B
FF4B76  83 6c                    dc.w $836C
FF4B78  83 6d                    dc.w $836D
FF4B7A  83 6e                    dc.w $836E
FF4B7C  83 71                    dc.w $8371
FF4B7E  83 74                    dc.w $8374
FF4B80  83 77                    dc.w $8377
FF4B82  83 7a                    dc.w $837A
FF4B84  83 7d                    dc.w $837D
FF4B86  83 7e                    dc.w $837E
FF4B88  83 80                    dc.w $8380
FF4B8A  83 81                    dc.w $8381
FF4B8C  83 82                    dc.w $8382
FF4B8E  83 84                    dc.w $8384
FF4B90  83 86                    dc.w $8386
FF4B92  83 88                    dc.w $8388
FF4B94  83 89                    dc.w $8389
FF4B96  83 8a                    dc.w $838A
FF4B98  83 8b                    dc.w $838B
FF4B9A  83 8c                    dc.w $838C
FF4B9C  83 8d                    dc.w $838D
FF4B9E  83 8f                    dc.w $838F
FF4BA0  83 93                    dc.w $8393
FF4BA2  81 7c                    dc.w $817C
FF4BA4  00 00                    dc.w $0000

; ============================================================================================
; 6.11b  DATA : FULL-WIDTH -> HALF-WIDTH CONVERSION TABLE  ($FF4BA6-$FF4D21, 95 entries of 4 bytes, then a zero word)
; Entry = Shift-JIS word, then two half-width bytes.  83 katakana (dakuten/handakuten split into base + $DE/$DF),
; digits $31-$39, and ー/－ -> "-", ＋ -> "+".  There are NO hiragana entries, so hiragana names cannot pass through
; Kana_ToHalfWidth and print as two spaces.
; ============================================================================================
FF4BA6  81 5b 2d 20              dc.w $815B,$2D20                 ; ー -> -
FF4BAA  81 7c 2d 20              dc.w $817C,$2D20                 ; － -> -
FF4BAE  83 40 a7 20              dc.w $8340,$A720                 ; ァ -> ｧ
FF4BB2  83 41 b1 20              dc.w $8341,$B120                 ; ア -> ｱ
FF4BB6  83 42 a8 20              dc.w $8342,$A820                 ; ィ -> ｨ
FF4BBA  83 43 b2 20              dc.w $8343,$B220                 ; イ -> ｲ
FF4BBE  83 44 a9 20              dc.w $8344,$A920                 ; ゥ -> ｩ
FF4BC2  83 45 b3 20              dc.w $8345,$B320                 ; ウ -> ｳ
FF4BC6  83 46 aa 20              dc.w $8346,$AA20                 ; ェ -> ｪ
FF4BCA  83 47 b4 20              dc.w $8347,$B420                 ; エ -> ｴ
FF4BCE  83 48 ab 20              dc.w $8348,$AB20                 ; ォ -> ｫ
FF4BD2  83 49 b5 20              dc.w $8349,$B520                 ; オ -> ｵ
FF4BD6  83 4a b6 20              dc.w $834A,$B620                 ; カ -> ｶ
FF4BDA  83 4b b6 de              dc.w $834B,$B6DE                 ; ガ -> ｶﾞ
FF4BDE  83 4c b7 20              dc.w $834C,$B720                 ; キ -> ｷ
FF4BE2  83 4d b7 de              dc.w $834D,$B7DE                 ; ギ -> ｷﾞ
FF4BE6  83 4e b8 20              dc.w $834E,$B820                 ; ク -> ｸ
FF4BEA  83 4f b8 de              dc.w $834F,$B8DE                 ; グ -> ｸﾞ
FF4BEE  83 50 b9 20              dc.w $8350,$B920                 ; ケ -> ｹ
FF4BF2  83 51 b9 de              dc.w $8351,$B9DE                 ; ゲ -> ｹﾞ
FF4BF6  83 52 ba 20              dc.w $8352,$BA20                 ; コ -> ｺ
FF4BFA  83 53 ba de              dc.w $8353,$BADE                 ; ゴ -> ｺﾞ
FF4BFE  83 54 bb 20              dc.w $8354,$BB20                 ; サ -> ｻ
FF4C02  83 55 bb de              dc.w $8355,$BBDE                 ; ザ -> ｻﾞ
FF4C06  83 56 bc 20              dc.w $8356,$BC20                 ; シ -> ｼ
FF4C0A  83 57 bc de              dc.w $8357,$BCDE                 ; ジ -> ｼﾞ
FF4C0E  83 58 bd 20              dc.w $8358,$BD20                 ; ス -> ｽ
FF4C12  83 59 bd de              dc.w $8359,$BDDE                 ; ズ -> ｽﾞ
FF4C16  83 5a be 20              dc.w $835A,$BE20                 ; セ -> ｾ
FF4C1A  83 5b be de              dc.w $835B,$BEDE                 ; ゼ -> ｾﾞ
FF4C1E  83 5c bf 20              dc.w $835C,$BF20                 ; ソ -> ｿ
FF4C22  83 5d bf de              dc.w $835D,$BFDE                 ; ゾ -> ｿﾞ
FF4C26  83 5e c0 20              dc.w $835E,$C020                 ; タ -> ﾀ
FF4C2A  83 5f c0 de              dc.w $835F,$C0DE                 ; ダ -> ﾀﾞ
FF4C2E  83 60 c1 20              dc.w $8360,$C120                 ; チ -> ﾁ
FF4C32  83 61 c1 de              dc.w $8361,$C1DE                 ; ヂ -> ﾁﾞ
FF4C36  83 62 af 20              dc.w $8362,$AF20                 ; ッ -> ｯ
FF4C3A  83 63 c2 20              dc.w $8363,$C220                 ; ツ -> ﾂ
FF4C3E  83 64 c2 de              dc.w $8364,$C2DE                 ; ヅ -> ﾂﾞ
FF4C42  83 65 c3 20              dc.w $8365,$C320                 ; テ -> ﾃ
FF4C46  83 66 c3 de              dc.w $8366,$C3DE                 ; デ -> ﾃﾞ
FF4C4A  83 67 c4 20              dc.w $8367,$C420                 ; ト -> ﾄ
FF4C4E  83 68 c4 de              dc.w $8368,$C4DE                 ; ド -> ﾄﾞ
FF4C52  83 69 c5 20              dc.w $8369,$C520                 ; ナ -> ﾅ
FF4C56  83 6a c6 20              dc.w $836A,$C620                 ; ニ -> ﾆ
FF4C5A  83 6b c7 20              dc.w $836B,$C720                 ; ヌ -> ﾇ
FF4C5E  83 6c c8 20              dc.w $836C,$C820                 ; ネ -> ﾈ
FF4C62  83 6d c9 20              dc.w $836D,$C920                 ; ノ -> ﾉ
FF4C66  83 6e ca 20              dc.w $836E,$CA20                 ; ハ -> ﾊ
FF4C6A  83 6f ca de              dc.w $836F,$CADE                 ; バ -> ﾊﾞ
FF4C6E  83 70 ca df              dc.w $8370,$CADF                 ; パ -> ﾊﾟ
FF4C72  83 71 cb 20              dc.w $8371,$CB20                 ; ヒ -> ﾋ
FF4C76  83 72 cb de              dc.w $8372,$CBDE                 ; ビ -> ﾋﾞ
FF4C7A  83 73 cb df              dc.w $8373,$CBDF                 ; ピ -> ﾋﾟ
FF4C7E  83 74 cc 20              dc.w $8374,$CC20                 ; フ -> ﾌ
FF4C82  83 75 cc de              dc.w $8375,$CCDE                 ; ブ -> ﾌﾞ
FF4C86  83 76 cc df              dc.w $8376,$CCDF                 ; プ -> ﾌﾟ
FF4C8A  83 77 cd 20              dc.w $8377,$CD20                 ; ヘ -> ﾍ
FF4C8E  83 78 cd de              dc.w $8378,$CDDE                 ; ベ -> ﾍﾞ
FF4C92  83 79 cd df              dc.w $8379,$CDDF                 ; ペ -> ﾍﾟ
FF4C96  83 7a ce 20              dc.w $837A,$CE20                 ; ホ -> ﾎ
FF4C9A  83 7b ce de              dc.w $837B,$CEDE                 ; ボ -> ﾎﾞ
FF4C9E  83 7c ce df              dc.w $837C,$CEDF                 ; ポ -> ﾎﾟ
FF4CA2  83 7d cf 20              dc.w $837D,$CF20                 ; マ -> ﾏ
FF4CA6  83 7e d0 20              dc.w $837E,$D020                 ; ミ -> ﾐ
FF4CAA  83 80 d1 20              dc.w $8380,$D120                 ; ム -> ﾑ
FF4CAE  83 81 d2 20              dc.w $8381,$D220                 ; メ -> ﾒ
FF4CB2  83 82 d3 20              dc.w $8382,$D320                 ; モ -> ﾓ
FF4CB6  83 83 ac 20              dc.w $8383,$AC20                 ; ャ -> ｬ
FF4CBA  83 84 d4 20              dc.w $8384,$D420                 ; ヤ -> ﾔ
FF4CBE  83 85 ad 20              dc.w $8385,$AD20                 ; ュ -> ｭ
FF4CC2  83 86 d5 20              dc.w $8386,$D520                 ; ユ -> ﾕ
FF4CC6  83 87 ae 20              dc.w $8387,$AE20                 ; ョ -> ｮ
FF4CCA  83 88 d6 20              dc.w $8388,$D620                 ; ヨ -> ﾖ
FF4CCE  83 89 d7 20              dc.w $8389,$D720                 ; ラ -> ﾗ
FF4CD2  83 8a d8 20              dc.w $838A,$D820                 ; リ -> ﾘ
FF4CD6  83 8b d9 20              dc.w $838B,$D920                 ; ル -> ﾙ
FF4CDA  83 8c da 20              dc.w $838C,$DA20                 ; レ -> ﾚ
FF4CDE  83 8d db 20              dc.w $838D,$DB20                 ; ロ -> ﾛ
FF4CE2  83 8e dc 20              dc.w $838E,$DC20                 ; ヮ -> ﾜ
FF4CE6  83 8f dc 20              dc.w $838F,$DC20                 ; ワ -> ﾜ
FF4CEA  83 93 dd 20              dc.w $8393,$DD20                 ; ン -> ﾝ
FF4CEE  83 94 b3 de              dc.w $8394,$B3DE                 ; ヴ -> ｳﾞ
FF4CF2  83 95 b6 20              dc.w $8395,$B620                 ; ヵ -> ｶ
FF4CF6  83 96 b9 20              dc.w $8396,$B920                 ; ヶ -> ｹ
FF4CFA  81 7b 2b 20              dc.w $817B,$2B20                 ; ＋ -> +
FF4CFE  82 50 31 20              dc.w $8250,$3120                 ; １ -> 1
FF4D02  82 51 32 20              dc.w $8251,$3220                 ; ２ -> 2
FF4D06  82 52 33 20              dc.w $8252,$3320                 ; ３ -> 3
FF4D0A  82 53 34 20              dc.w $8253,$3420                 ; ４ -> 4
FF4D0E  82 54 35 20              dc.w $8254,$3520                 ; ５ -> 5
FF4D12  82 55 36 20              dc.w $8255,$3620                 ; ６ -> 6
FF4D16  82 56 37 20              dc.w $8256,$3720                 ; ７ -> 7
FF4D1A  82 57 38 20              dc.w $8257,$3820                 ; ８ -> 8
FF4D1E  82 58 39 20              dc.w $8258,$3920                 ; ９ -> 9
FF4D22  00 00                    dc.w $0000                         ; end of table

; ============================================================================================
; 6.12  Hud_FindSlot : FIND THE PARTY SLOT FOR THE CURRENT HUD CHARACTER (D0 = slot or $FF)
; Copies the two selector longs ($91C2, $91C6) into $EC74/$EC78 and scans the 12 slots of the party array; D0 = slot index
; where both identifiers match and the slot is in use, else -1 ($FFFFFFFF -> byte $FF tested by the HUD).
; ============================================================================================

Hud_FindSlot:
FF3BC4  48 e7 7f fe              movem.l a6/a5/a4/a3/a2/a1/a0/d7/d6/d5/d4/d3/d2/d1,-(a7) ; save registers
FF3BC8  21 f8 91 c2 ec 74        move.l $91C2.w,$EC74.w             ; selector 1
FF3BCE  21 f8 91 c6 ec 78        move.l $91C6.w,$EC78.w             ; selector 2
FF3BD4  61 00 00 08              bsr.w .LFF3BDE                     ; scan
FF3BD8  4c df 7f fe              movem.l (a7)+,d1-d7/a0-a6
FF3BDC  4e 75                    rts
.LFF3BDE:
FF3BDE  7e 00                    moveq #0,d7                        ; D7 = slot counter
FF3BE0  7c 0b                    moveq #11,d6                       ; 12 slots
FF3BE2  4d f8 82 36              lea $8236.w,a6
FF3BE6  43 ee 05 80              lea $580(a6),a1
FF3BEA  45 ee 05 00              lea $500(a6),a2
FF3BEE  47 ee 05 40              lea $540(a6),a3
.LFF3BF2:
FF3BF2  4a 91                    tst.l (a1)
FF3BF4  67 00 00 16              beq.w .LFF3C0C
FF3BF8  20 12                    move.l (a2),d0
FF3BFA  22 13                    move.l (a3),d1
FF3BFC  b0 b8 ec 74              cmp.l $EC74.w,d0
FF3C00  66 0a                    bne.s .LFF3C0C
FF3C02  b2 b8 ec 78              cmp.l $EC78.w,d1
FF3C06  66 04                    bne.s .LFF3C0C
FF3C08  20 07                    move.l d7,d0
FF3C0A  4e 75                    rts
.LFF3C0C:
FF3C0C  58 89                    addq.l #4,a1                       ; next slot
FF3C0E  58 8a                    addq.l #4,a2
FF3C10  58 8b                    addq.l #4,a3
FF3C12  52 87                    addq.l #1,d7
FF3C14  51 ce ff dc              dbf d6,.LFF3BF2
FF3C18  70 ff                    moveq #-1,d0                       ; not found: -1
FF3C1A  4e 75                    rts

; ============================================================================================
; 6.13  Hud_DrawMember : THE BATTLE/FIELD HUD  (name, status flags, LP and MP)
; Entry: none (selector in $91C2/$91C6).  Layout: a 11 x 2 outline frame at (18,1) [Win_DrawOutline 6.17], then four
; byte-strings written with Print8x8_ByteString:  name (name-table $126), "L" level line ($136), "LP:000/000" ($1A6), "MP:000/000"
; ($226) and the status line ($2A6, 12 bytes per status combination, text "ST:        ", "ST:       D", "ST:     D E",
; "ST:   SLEEP" ...).  The LP/MP numbers are rendered by Num_ToDigits3 straight into the template strings (6.14);
; a value of 999 (the "hidden" marker $3E7) prints "???".  Falls to Hud_ClearRows (6.15) when no character is selected.
; ============================================================================================

Hud_DrawMember:
FF3540  48 e7 ff fe              movem.l a6/a5/a4/a3/a2/a1/a0/d7/d6/d5/d4/d3/d2/d1/d0,-(a7) ; save all
FF3544  61 00 06 7e              bsr.w Hud_FindSlot                 ; find the slot
FF3548  0c 00 00 ff              cmpi.b #$FF,d0                     ; none?
FF354C  67 00 01 90              beq.w .LFF36DE                     ; yes: blank the HUD
FF3550  3f 00                    move.w d0,-(a7)
FF3552  30 1f                    move.w (a7)+,d0
FF3554  02 40 00 1f              andi.w #$1F,d0                     ; slot * 4
FF3558  e5 48                    lsl.w #2,d0
FF355A  41 f8 85 b6              lea $85B6.w,a0                     ; LP max array
FF355E  d0 c0                    adda.w d0,a0
FF3560  22 10                    move.l (a0),d1
FF3562  41 f8 85 36              lea $8536.w,a0                     ; status array
FF3566  d0 c0                    adda.w d0,a0
FF3568  33 e8 00 02 00 ff 36 e8  move.w $2(a0),$00FF36E8.l          ; save the status word
FF3570  41 f8 83 f6              lea $83F6.w,a0
FF3574  d0 c0                    adda.w d0,a0                       ; level array
FF3576  33 e8 00 02 00 ff 36 ea  move.w $2(a0),$00FF36EA.l
FF357E  0c 41 03 e7              cmpi.w #$3E7,d1                    ; hidden marker $3E7?
FF3582  67 00 00 20              beq.w .LFF35A4
FF3586  41 f9 00 ff 36 f7        lea $00FF36F7.l,a0                 ; max LP digits
FF358C  61 00 04 c2              bsr.w Num_ToDigits3
FF3590  41 f8 83 76              lea $8376.w,a0                     ; current LP array
FF3594  d0 c0                    adda.w d0,a0
FF3596  22 10                    move.l (a0),d1
FF3598  41 f9 00 ff 36 f3        lea $00FF36F3.l,a0                 ; current LP digits
FF359E  61 00 04 b0              bsr.w Num_ToDigits3
FF35A2  60 30                    bra.s .LFF35D4
.LFF35A4:
FF35A4  13 fc 00 3f 00 ff 36 f3  move.b #$3F,$00FF36F3.l            ; hidden: "?" ($3F) x3 for both
FF35AC  13 fc 00 3f 00 ff 36 f4  move.b #$3F,$00FF36F4.l
FF35B4  13 fc 00 3f 00 ff 36 f5  move.b #$3F,$00FF36F5.l
FF35BC  13 fc 00 3f 00 ff 36 f7  move.b #$3F,$00FF36F7.l
FF35C4  13 fc 00 3f 00 ff 36 f8  move.b #$3F,$00FF36F8.l
FF35CC  13 fc 00 3f 00 ff 36 f9  move.b #$3F,$00FF36F9.l
.LFF35D4:
FF35D4  41 f8 85 f6              lea $85F6.w,a0                     ; MP, same procedure
FF35D8  d0 c0                    adda.w d0,a0
FF35DA  22 10                    move.l (a0),d1
FF35DC  0c 41 03 e7              cmpi.w #$3E7,d1
FF35E0  67 00 00 20              beq.w .LFF3602
FF35E4  41 f9 00 ff 37 03        lea $00FF3703.l,a0
FF35EA  61 00 04 64              bsr.w Num_ToDigits3
FF35EE  41 f8 83 b6              lea $83B6.w,a0
FF35F2  d0 c0                    adda.w d0,a0
FF35F4  22 10                    move.l (a0),d1
FF35F6  41 f9 00 ff 36 ff        lea $00FF36FF.l,a0
FF35FC  61 00 04 52              bsr.w Num_ToDigits3
FF3600  60 30                    bra.s .LFF3632
.LFF3602:
FF3602  13 fc 00 3f 00 ff 37 03  move.b #$3F,$00FF3703.l
FF360A  13 fc 00 3f 00 ff 37 04  move.b #$3F,$00FF3704.l
FF3612  13 fc 00 3f 00 ff 37 05  move.b #$3F,$00FF3705.l
FF361A  13 fc 00 3f 00 ff 36 ff  move.b #$3F,$00FF36FF.l
FF3622  13 fc 00 3f 00 ff 37 00  move.b #$3F,$00FF3700.l
FF362A  13 fc 00 3f 00 ff 37 01  move.b #$3F,$00FF3701.l
.LFF3632:
FF3632  48 a7 f0 00              movem.w d3/d2/d1/d0,-(a7)          ; draw the frame
FF3636  70 12                    moveq #18,d0
FF3638  72 01                    moveq #1,d1
FF363A  74 0b                    moveq #11,d2
FF363C  76 02                    moveq #2,d3
FF363E  61 00 36 22              bsr.w Win_DrawOutline              ; outline frame
FF3642  4c 9f 00 0f              movem.w (a7)+,d0-d3
FF3646  32 3c 01 26              move.w #$126,d1                    ; name at $126
FF364A  41 f9 00 ff 38 0e        lea $00FF380E.l,a0                 ; name pointer table (6.16)
FF3650  20 70 00 00              movea.l $0(a0,d0.w),a0
FF3654  42 28 00 0b              clr.b $B(a0)                       ; name is 11 chars + 0
FF3658  61 00 05 c2              bsr.w Print8x8_ByteString          ; print the name
FF365C  30 39 00 ff 36 ea        move.w $00FF36EA.l,d0              ; level
FF3662  67 00 00 30              beq.w .LFF3694
FF3666  13 fc 00 20 00 ff 36 ed  move.b #$20,$00FF36ED.l            ; blank the digits
FF366E  13 fc 00 20 00 ff 36 ee  move.b #$20,$00FF36EE.l
FF3676  42 39 00 ff 36 ef        clr.b $00FF36EF.l
FF367C  41 f9 00 ff 36 ed        lea $00FF36ED.l,a0
FF3682  61 00 02 e6              bsr.w Num_ToDecimal                ; convert the level
FF3686  32 3c 01 36              move.w #$136,d1
FF368A  41 f9 00 ff 36 ec        lea $00FF36EC.l,a0
FF3690  61 00 05 8a              bsr.w Print8x8_ByteString
.LFF3694:
FF3694  32 3c 01 a6              move.w #$1A6,d1                    ; LP line
FF3698  41 f9 00 ff 36 f0        lea $00FF36F0.l,a0
FF369E  61 00 05 7c              bsr.w Print8x8_ByteString
FF36A2  32 3c 02 26              move.w #$226,d1                    ; MP line
FF36A6  41 f9 00 ff 36 fc        lea $00FF36FC.l,a0
FF36AC  61 00 05 6e              bsr.w Print8x8_ByteString
FF36B0  32 3c 02 a6              move.w #$2A6,d1                    ; status line
FF36B4  41 f9 00 ff 37 08        lea $00FF3708.l,a0
FF36BA  30 3a 00 2c              move.w $2C(pc)                     ; status word
FF36BE  02 40 00 0f              andi.w #$F,d0
FF36C2  e7 48                    lsl.w #3,d0
FF36C4  3f 00                    move.w d0,-(a7)
FF36C6  30 3a 00 20              move.w $20(pc)
FF36CA  02 40 00 0f              andi.w #$F,d0
FF36CE  e5 48                    lsl.w #2,d0
FF36D0  d0 5f                    add.w (a7)+,d0
FF36D2  d0 c0                    adda.w d0,a0
FF36D4  61 00 05 46              bsr.w Print8x8_ByteString          ; print
FF36D8  4c df 7f ff              movem.l (a7)+,d0-d7/a0-a6
FF36DC  4e 75                    rts
.LFF36DE:
FF36DE  61 00 00 f4              bsr.w Hud_ClearRows                ; no character: clear the rows
FF36E2  4c df 7f ff              movem.l (a7)+,d0-d7/a0-a6
FF36E6  4e 75                    rts

; ============================================================================================
; 6.14  DATA : HUD TEXT TEMPLATES  ($FF36E8-$FF3767)
; $FF36E8/$FF36EA = two word variables (status code, level).  Strings: $FF36EC "L  ", $FF36F0 "LP:000/000 ", $FF36FC "MP:000/000 ",
; $FF3708 = eight 12-byte status strings.  The digits are written at +3 (current) and +7 (max).
; ============================================================================================
FF36E8  00 00                    dc.w $0000
FF36EA  00 00                    dc.w $0000
FF36EC  4c 20 20 00 4c 50 3a 30  dc.b $4C,$20,$20,$00,$4C,$50,$3A,$30,$30,$30,$2F,$30,$30,$30,$20,$00 ; "L  |LP:000/000 |"
FF36FC  4d 50 3a 30 30 30 2f 30  dc.b $4D,$50,$3A,$30,$30,$30,$2F,$30,$30,$30,$20,$00,$53,$54,$3A,$20 ; "MP:000/000 |ST: "
FF370C  20 20 20 20 20 20 20 00  dc.b $20,$20,$20,$20,$20,$20,$20,$00,$53,$54,$3A,$20,$20,$20,$20,$20 ; "       |ST:     "
FF371C  20 20 44 00 53 54 3a 20  dc.b $20,$20,$44,$00,$53,$54,$3A,$20,$20,$20,$20,$20,$20,$20,$45,$00 ; "  D|ST:       E|"
FF372C  53 54 3a 20 20 20 20 20  dc.b $53,$54,$3A,$20,$20,$20,$20,$20,$44,$20,$45,$00,$53,$54,$3A,$20 ; "ST:     D E|ST: "
FF373C  20 20 53 4c 45 45 50 00  dc.b $20,$20,$53,$4C,$45,$45,$50,$00,$53,$54,$3A,$20,$20,$20,$53,$4C ; "  SLEEP|ST:   SL"
FF374C  45 45 50 00 53 54 3a 20  dc.b $45,$45,$50,$00,$53,$54,$3A,$20,$20,$20,$53,$4C,$45,$45,$50,$00 ; "EEP|ST:   SLEEP|"
FF375C  53 54 3a 20 20 20 53 4c  dc.b $53,$54,$3A,$20,$20,$20,$53,$4C,$45,$45,$50,$00  ; "ST:   SLEEP|"

; ============================================================================================
; 6.15  Hud_ClearRows : BLANK SIX HUD ROWS (writes tile $0180 cells)
; Writes eight cells of $8180 per row for six rows starting at name-table $A4 (the portrait/name area).
; ============================================================================================

Hud_ClearRows:
FF37D4  48 e7 c7 80              movem.l a0/d7/d6/d5/d1/d0,-(a7)    ; save
FF37D8  7e 05                    moveq #5,d7                        ; 6 rows
FF37DA  32 3c 00 a4              move.w #$A4,d1                     ; start address
FF37DE  2a 3c 81 80 81 80        move.l #$81808180,d5               ; blank cell pair
FF37E4  41 f9 00 c0 00 00        lea $00C00000.l,a0
.LFF37EA:
FF37EA  61 00 04 7e              bsr.w Vdp_SetWriteAddr             ; set VDP address
FF37EE  20 85                    move.l d5,(a0)
FF37F0  20 85                    move.l d5,(a0)
FF37F2  20 85                    move.l d5,(a0)
FF37F4  20 85                    move.l d5,(a0)
FF37F6  20 85                    move.l d5,(a0)
FF37F8  20 85                    move.l d5,(a0)
FF37FA  20 85                    move.l d5,(a0)
FF37FC  30 85                    move.w d5,(a0)
FF37FE  06 41 00 80              addi.w #$80,d1                     ; next row
FF3802  51 cf ff e6              dbf d7,.LFF37EA
FF3806  4c df 01 e3              movem.l (a7)+,d0-d1/d5-d7/a0
FF380A  4e 75                    rts
FF380C  4e 75                    rts

; ============================================================================================
; 6.16  DATA : NAME-SLOT POINTER TABLE  ($FF380E, 16 longs, 16 bytes apart from $FFFFEC9C)
; Used by the HUD and the party list: the character name (up to 11 half-width characters) lives in a 16-byte slot, one per
; object.  This is the same table described in the report as "names at $FFEC9C".
; ============================================================================================
FF380E  ff ff ec 9c              dc.l $FFFFEC9C
FF3812  ff ff ec ac              dc.l $FFFFECAC
FF3816  ff ff ec bc              dc.l $FFFFECBC
FF381A  ff ff ec cc              dc.l $FFFFECCC
FF381E  ff ff ec dc              dc.l $FFFFECDC
FF3822  ff ff ec ec              dc.l $FFFFECEC
FF3826  ff ff ec fc              dc.l $FFFFECFC
FF382A  ff ff ed 0c              dc.l $FFFFED0C
FF382E  ff ff ed 1c              dc.l $FFFFED1C
FF3832  ff ff ed 2c              dc.l $FFFFED2C
FF3836  ff ff ed 3c              dc.l $FFFFED3C
FF383A  ff ff ed 4c              dc.l $FFFFED4C
FF383E  ff ff ed 5c              dc.l $FFFFED5C
FF3842  ff ff ed 6c              dc.l $FFFFED6C
FF3846  ff ff ed 7c              dc.l $FFFFED7C
FF384A  ff ff ed 8c              dc.l $FFFFED8C

; ============================================================================================
; 6.17  PartyList_DrawA : PARTY LIST WITH EXTRA STAT WORDS (frame 16 x 3)
; Frame at (1,1) interior 16 wide / 3 high.  For each of six party members (index list at $F948, extra values at $F9EC) prints
; the name (Print8x8_ByteString, name-table $104 + $80 * row) then LP/MP through PartyList_DrawLpMp (6.19).  The only
; difference to 6.18 is the "+ extra word" added to the LP value (item/spell effect preview).
; ============================================================================================

PartyList_DrawA:
FF384E  70 01                    moveq #1,d0                        ; x
FF3850  72 01                    moveq #1,d1                        ; y
FF3852  74 10                    moveq #16,d2                       ; width
FF3854  76 03                    moveq #3,d3                        ; height
FF3856  61 00 32 f0              bsr.w Win_DrawFrameA               ; frame
FF385A  3e 3c 01 04              move.w #$104,d7                    ; D7 = first row address
FF385E  43 f8 f9 48              lea $F948.w,a1                     ; member list
FF3862  45 f8 f9 ec              lea $F9EC.w,a2                     ; extra values
FF3866  7c 05                    moveq #5,d6                        ; six members
.LFF3868:
FF3868  32 11                    move.w (a1),d1                     ; member index
FF386A  6b 00 00 34              bmi.w .LFF38A0                     ; < 0 = end of list
FF386E  e9 49                    lsl.w #4,d1                        ; index * 16
FF3870  41 f8 ec 9c              lea $EC9C.w,a0                     ; name slot base $FFEC9C
FF3874  d0 c1                    adda.w d1,a0
FF3876  32 07                    move.w d7,d1
FF3878  61 00 03 a2              bsr.w Print8x8_ByteString          ; print the name
FF387C  72 00                    moveq #0,d1
FF387E  32 11                    move.w (a1),d1
FF3880  e5 49                    lsl.w #2,d1
FF3882  41 f8 82 36              lea $8236.w,a0
FF3886  d0 c1                    adda.w d1,a0
FF3888  20 28 03 80              move.l $380(a0),d0
FF388C  22 28 01 40              move.l $140(a0),d1                 ; LP max
FF3890  d2 5a                    add.w (a2)+,d1                     ; + extra
FF3892  61 00 00 5a              bsr.w PartyList_DrawLpMp           ; draw LP/MP
FF3896  06 47 00 80              addi.w #$80,d7                     ; next row
FF389A  54 89                    addq.l #2,a1
FF389C  51 ce ff ca              dbf d6,.LFF3868
.LFF38A0:
FF38A0  4e 75                    rts

; ============================================================================================
; 6.18  PartyList_DrawB : PARTY LIST (same, without the extra words)
; ============================================================================================

PartyList_DrawB:
FF38A2  70 01                    moveq #1,d0                        ; same frame and loop as 6.17
FF38A4  72 01                    moveq #1,d1
FF38A6  74 10                    moveq #16,d2
FF38A8  76 03                    moveq #3,d3
FF38AA  61 00 32 9c              bsr.w Win_DrawFrameA
FF38AE  3e 3c 01 04              move.w #$104,d7
FF38B2  43 f8 f9 48              lea $F948.w,a1
FF38B6  7c 05                    moveq #5,d6
.LFF38B8:
FF38B8  32 11                    move.w (a1),d1
FF38BA  6b 30                    bmi.s .LFF38EC
FF38BC  e9 49                    lsl.w #4,d1
FF38BE  41 f8 ec 9c              lea $EC9C.w,a0
FF38C2  d0 c1                    adda.w d1,a0
FF38C4  32 07                    move.w d7,d1
FF38C6  61 00 03 54              bsr.w Print8x8_ByteString          ; print the name
FF38CA  72 00                    moveq #0,d1
FF38CC  32 11                    move.w (a1),d1
FF38CE  e5 49                    lsl.w #2,d1
FF38D0  41 f8 82 36              lea $8236.w,a0
FF38D4  d0 c1                    adda.w d1,a0
FF38D6  20 28 03 80              move.l $380(a0),d0
FF38DA  22 28 01 40              move.l $140(a0),d1
FF38DE  61 00 00 0e              bsr.w PartyList_DrawLpMp           ; LP only
FF38E2  06 47 00 80              addi.w #$80,d7                     ; draw LP/MP
FF38E6  54 89                    addq.l #2,a1
FF38E8  51 ce ff ce              dbf d6,.LFF38B8
.LFF38EC:
FF38EC  4e 75                    rts

; ============================================================================================
; 6.19  PartyList_DrawLpMp : PRINT "cur/max" FOR ONE PARTY MEMBER NEXT TO THE NAME
; Entry: A0 = character base ($FF8236 + 4*index), D1 = second value, D7 = row address.  If the max LP is the hidden marker
; $3E7 the string "???/???" ($3F3F3F2F3F3F3F) is printed.  Otherwise both numbers go through Num_ToDigits3 into the string at
; $FF3962 and it is printed at row address + $12 (nine cells to the right of the name).
; ============================================================================================

PartyList_DrawLpMp:
FF38EE  0c a8 00 00 03 e7 03 80  cmpi.l #$3E7,$380(a0)              ; hidden?
FF38F6  67 00 00 3c              beq.w .LFF3934                     ; yes: the "?" string
FF38FA  48 e7 c0 80              movem.l a0/d1/d0,-(a7)
FF38FE  41 f9 00 ff 39 62        lea $00FF3962.l,a0                 ; buffer $FF3962
FF3904  61 00 01 4a              bsr.w Num_ToDigits3                ; first number
FF3908  4c df 01 03              movem.l (a7)+,d0-d1/a0
FF390C  48 e7 c0 80              movem.l a0/d1/d0,-(a7)
FF3910  22 28 03 80              move.l $380(a0),d1                 ; D1 = LP max
FF3914  41 f9 00 ff 39 66        lea $00FF3966.l,a0                 ; second number slot
FF391A  61 00 01 34              bsr.w Num_ToDigits3                ; second number
FF391E  41 f9 00 ff 39 62        lea $00FF3962.l,a0                 ; buffer
FF3924  32 07                    move.w d7,d1
FF3926  06 41 00 12              addi.w #$12,d1                     ; column + 9
FF392A  61 00 02 f0              bsr.w Print8x8_ByteString          ; print
FF392E  4c df 01 03              movem.l (a7)+,d0-d1/a0
FF3932  60 2c                    bra.s .LFF3960
.LFF3934:
FF3934  48 e7 c0 80              movem.l a0/d1/d0,-(a7)
FF3938  41 f9 00 ff 39 62        lea $00FF3962.l,a0
FF393E  20 fc 3f 3f 3f 2f        move.l #$3F3F3F2F,(a0)+            ; "???/"
FF3944  30 fc 3f 3f              move.w #$3F3F,(a0)+                ; "???"
FF3948  10 bc 00 3f              move.b #$3F,(a0)                   ; terminator
FF394C  41 f9 00 ff 39 62        lea $00FF3962.l,a0
FF3952  32 07                    move.w d7,d1
FF3954  06 41 00 12              addi.w #$12,d1
FF3958  61 00 02 c2              bsr.w Print8x8_ByteString
FF395C  4c df 01 03              movem.l (a7)+,d0-d1/a0
.LFF3960:
FF3960  4e 75                    rts

; ============================================================================================
; 6.19b  DATA : "cur/max" BUFFER  ($FF3962)
; ============================================================================================
FF3962  20 20 20 2f 20 20 20 00  dc.b $20,$20,$20,$2F,$20,$20,$20,$00                  ; "   /   |"

; ============================================================================================
; 6.20  ListMenu_Entry : SCROLLING LIST MENU (entries $FF0B2C, $FF0B42, $FF0B5A)
; Three entry points (item list, spell list, equipment list) differ only in the table loaded into A1 (item limits and string
; pointers: $FF5D68, $FF5DB4, $FF5DE0), the visible rows in D6 and the count in D7.  The common part ($FF0B78) opens a
; frame whose height is the visible row count (via Win_DrawFrameA_RowsEntry, D2 = 18 wide), then walks the string pointer
; list at A1 and prints each name with Print8x8_ByteString at name-table (row+1)*$80 + (col+2)*2; a null pointer ends
; the list.  The cursor routine is $FF59DC (input, not text).  A pointer table of byte strings is all a translation has to edit.
; ============================================================================================

ListMenu_Entry:
FF0B2C  43 f9 00 ff 5d 68        lea $00FF5D68.l,a1                 ; A1 -> item list table
FF0B32  3c 3c 00 08              move.w #$8,d6                      ; rows visible
FF0B36  2e 28 0a 80              move.l $A80(a0),d7                 ; count
FF0B3A  61 00 50 e0              bsr.w $FF5C1C                      ; prepare
FF0B3E  60 00 00 38              bra.w .LFF0B78
FF0B42  20 78 e5 54              movea.l $E554.w,a0
FF0B46  43 f9 00 ff 5d b4        lea $00FF5DB4.l,a1
FF0B4C  3c 3c 00 0e              move.w #$E,d6
FF0B50  2e 28 0a 40              move.l $A40(a0),d7
FF0B54  61 00 51 10              bsr.w $FF5C66
FF0B58  60 1e                    bra.s .LFF0B78
.LFF0B5A:
FF0B5A  61 00 5c b8              bsr.w $FF6814
FF0B5E  61 00 4f 2e              bsr.w $FF5A8E
FF0B62  43 f9 00 ff 5d e0        lea $00FF5DE0.l,a1
FF0B68  3c 3c 00 11              move.w #$11,d6
FF0B6C  20 78 e5 54              movea.l $E554.w,a0
FF0B70  2e 28 0a 40              move.l $A40(a0),d7
FF0B74  61 00 51 3a              bsr.w $FF5CB0
.LFF0B78:
FF0B78  67 00 ff 68              beq.w $FF0AE2                      ; common part
FF0B7C  61 00 5c 96              bsr.w $FF6814
FF0B80  61 00 4f 0c              bsr.w $FF5A8E
FF0B84  30 3a 00 6e              move.w $6E(pc)                     ; D0 = x (word variable)
FF0B88  32 3a 00 6c              move.w $6C(pc)                     ; D1 = y
FF0B8C  74 12                    moveq #18,d2                       ; D2 = width
FF0B8E  26 19                    move.l (a1)+,d3                    ; D3 = height limit
FF0B90  b6 47                    cmp.w d7,d3
FF0B92  65 02                    bcs.s .LFF0B96
FF0B94  36 07                    move.w d7,d3
.LFF0B96:
FF0B96  4e 4c                    trap #12                           ; lock VDP
FF0B98  61 00 5f a2              bsr.w Win_DrawFrameA_RowsEntry     ; frame with row-count height
FF0B9C  30 3a 00 56              move.w $56(pc)
FF0BA0  32 3a 00 54              move.w $54(pc)
FF0BA4  53 47                    subq.w #1,d7                       ; rows - 1
FF0BA6  54 40                    addq.w #2,d0
FF0BA8  52 41                    addq.w #1,d1
FF0BAA  d0 40                    add.w d0,d0
FF0BAC  ef 49                    lsl.w #7,d1
FF0BAE  d2 40                    add.w d0,d1
FF0BB0  76 00                    moveq #0,d3
.LFF0BB2:
FF0BB2  20 59                    movea.l (a1)+,a0                   ; next string pointer
FF0BB4  b1 fc 00 00 00 00        cmpa.l #$0,a0                      ; null?
FF0BBA  67 0e                    beq.s .LFF0BCA
FF0BBC  61 00 30 5e              bsr.w Print8x8_ByteString          ; print the item name
FF0BC0  06 41 00 80              addi.w #$80,d1                     ; next row
FF0BC4  52 43                    addq.w #1,d3
FF0BC6  51 cf ff ea              dbf d7,.LFF0BB2
.LFF0BCA:
FF0BCA  4e 4d                    trap #13                           ; unlock
FF0BCC  30 3a 00 26              move.w $26(pc)
FF0BD0  32 3a 00 24              move.w $24(pc)
FF0BD4  61 00 4e 06              bsr.w $FF59DC                      ; run the cursor
FF0BD8  0c 40 ff ff              cmpi.w #$FFFF,d0
FF0BDC  67 00 01 66              beq.w $FF0D44                      ; cancel?
FF0BE0  d0 46                    add.w d6,d0
FF0BE2  0c 40 00 0f              cmpi.w #$F,d0
FF0BE6  67 00 ff 72              beq.w .LFF0B5A
FF0BEA  61 00 5c 28              bsr.w $FF6814
FF0BEE  61 00 4e 9e              bsr.w $FF5A8E
FF0BF2  60 0c                    bra.s $FF0C00

; ============================================================================================
; 6.21  Win_DrawFrameA_RowsEntry : ROW-COUNT VARIANT OF THE FRAME ROUTINE
; Same as Win_DrawFrameA (4.7) but the height in D3 counts text rows (h-1) via Win_FramePrep_Rows ($FF6C30).
; ============================================================================================

Win_DrawFrameA_RowsEntry:
FF6B3C  48 e7 ff fe              movem.l a6/a5/a4/a3/a2/a1/a0/d7/d6/d5/d4/d3/d2/d1/d0,-(a7) ; save all
FF6B40  61 00 00 ee              bsr.w Win_FramePrep_Rows           ; prepare with D3 = rows
FF6B44  60 00 00 0a              bra.w $FF6B50                      ; continue in the common frame code

; ============================================================================================
; 6.22  Win_DrawOutline : OUTLINE FRAME (tiles $94-$9B, height D3 = interior rows, no fill)
; Entry: D0 = x, D1 = y, D2 = width, D3 = height.  Draws only the border: top row ($E094,$E095..,$E894), then for each of D3
; rows a left and right edge ($E096/$E896), then the bottom row ($F094..$F894).  Used by the HUD (6.13).
; ============================================================================================

Win_DrawOutline:
FF6C62  48 e7 ff fe              movem.l a6/a5/a4/a3/a2/a1/a0/d7/d6/d5/d4/d3/d2/d1/d0,-(a7) ; save all
FF6C66  4e 4c                    trap #12                           ; lock
FF6C68  53 42                    subq.w #1,d2                       ; D2 = w-1
FF6C6A  d6 43                    add.w d3,d3                        ; D3 = 2h-1
FF6C6C  53 43                    subq.w #1,d3
FF6C6E  ef 49                    lsl.w #7,d1                        ; address = y*128 + x*2
FF6C70  d0 40                    add.w d0,d0
FF6C72  d2 40                    add.w d0,d1
FF6C74  61 00 cf f4              bsr.w Vdp_SetWriteAddr             ; VDP address
FF6C78  33 fc e0 94 00 c0 00 00  move.w #$E094,$00C00000.l          ; top-left
FF6C80  3f 02                    move.w d2,-(a7)
.LFF6C82:
FF6C82  33 fc e0 95 00 c0 00 00  move.w #$E095,$00C00000.l          ; top edge
FF6C8A  51 ca ff f6              dbf d2,.LFF6C82
FF6C8E  34 1f                    move.w (a7)+,d2
FF6C90  33 fc e8 94 00 c0 00 00  move.w #$E894,$00C00000.l          ; top-right
FF6C98  06 41 00 80              addi.w #$80,d1
.LFF6C9C:
FF6C9C  61 00 cf cc              bsr.w Vdp_SetWriteAddr             ; new row address
FF6CA0  33 fc e0 96 00 c0 00 00  move.w #$E096,$00C00000.l          ; left edge
FF6CA8  d2 42                    add.w d2,d1
FF6CAA  d2 42                    add.w d2,d1
FF6CAC  58 41                    addq.w #4,d1
FF6CAE  61 00 cf ba              bsr.w Vdp_SetWriteAddr
FF6CB2  33 fc e8 96 00 c0 00 00  move.w #$E896,$00C00000.l          ; right edge
FF6CBA  92 42                    sub.w d2,d1
FF6CBC  92 42                    sub.w d2,d1
FF6CBE  59 41                    subq.w #4,d1
FF6CC0  06 41 00 80              addi.w #$80,d1
FF6CC4  51 cb ff d6              dbf d3,.LFF6C9C                    ; rows
FF6CC8  61 00 cf a0              bsr.w Vdp_SetWriteAddr
FF6CCC  33 fc f0 94 00 c0 00 00  move.w #$F094,$00C00000.l          ; bottom-left
FF6CD4  3f 02                    move.w d2,-(a7)
.LFF6CD6:
FF6CD6  33 fc f0 95 00 c0 00 00  move.w #$F095,$00C00000.l          ; bottom edge
FF6CDE  51 ca ff f6              dbf d2,.LFF6CD6
FF6CE2  34 1f                    move.w (a7)+,d2
FF6CE4  33 fc f8 94 00 c0 00 00  move.w #$F894,$00C00000.l          ; bottom-right
FF6CEC  4e 4d                    trap #13                           ; unlock
FF6CEE  4c df 7f ff              movem.l (a7)+,d0-d7/a0-a6
FF6CF2  4e 75                    rts

; ============================================================================================
; 6.20b  DATA : LIST MENU VARIABLES  ($FF0BF4-$FF0BFB)
; ============================================================================================
FF0BF4  00 00                    dc.w $0000
FF0BF6  00 00                    dc.w $0000
FF0BF8  00 00                    dc.w $0000
FF0BFA  00 00                    dc.w $0000
