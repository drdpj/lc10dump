\ SPDX-License-Identifier: GPL-3.0-or-later
\ Copyright (C) 2026 Daniel Jameson
\ This program is free software: you can redistribute it and/or modify it under
\ the terms of the GNU General Public License as published by the Free Software
\ Foundation, either version 3 of the License, or (at your option) any later
\ version. It is distributed WITHOUT ANY WARRANTY; see the LICENSE file.
\ ============================================================================
\  LC10DUMP - Star LC-10 Colour screen dump for the BBC Micro (B, B+, Master)
\
\  Works in MODEs 0-7 (and the shadow variants 128-135).
\
\    MODEs 0-6   every pixel is read with OSWORD &09 (so hardware scrolling,
\                shadow RAM and non-default screen start are all handled by
\                the OS), the logical colour is turned into a physical colour
\                with OSWORD &0B (so VDU 19 palette changes are honoured) and
\                then into one of the printer's seven ink colours.
\    MODE 7      the 40x25 character screen is read back with OSBYTE &87 and
\                rendered with the OS 8x8 font (OSWORD &0A) plus teletext
\                colour / graphics / separated-graphics / background codes.
\
\  Output is always 640 dots wide (ESC * 4, 80 dpi = 8 inch) with every screen
\  pixel row printed 2 dots tall, so all modes come out roughly 4:3.
\
\  Build:   beebasm -i lc10dump.asm -do lc10dump.ssd
\  Use:     *DUMP                (dumps the screen as it is)
\           CALL &2000           (from BASIC; A% is ignored)
\           ?&2003=1 : CALL &2000   (swap black <-> white, saves ink)
\
\  Printer: Star LC-10 Colour (or anything that speaks ESC r / ESC * 4).
\           Set to 8-bit, parallel (*FX5,1 is the BBC default).
\           It does not matter whether the printer's CR auto-LF switch is on.
\ ============================================================================

CODE_ORG = &2000                \ load / exec address
BUF_SIZE = &0500                \ colbuf: 640 columns x 2 bytes

OSWRCH   = &FFEE
OSWORD   = &FFF1
OSBYTE   = &FFF4
ESCFLG   = &FF

ORG CODE_ORG
GUARD CODE_ORG + &0B00
colbuf   = CODE_ORG + &0B00     \ band buffer (just below &3000 by default)
rowchars = colbuf + 640         \ MODE 7 work areas live in the unused half
rowfont  = rowchars + 40        \ of colbuf (MODE 7 only needs 320 columns)
rowfg    = rowfont + 320
rowbg    = rowfg + 40

\ ---- zero page (the user area &70-&8F) -------------------------------------
ptr      = &70                  \ 2  colbuf pointer
dptr     = &72                  \ 2  MODE 7 glyph destination
fptr     = &74                  \ 2  MODE 7 glyph source
cnt      = &76                  \ 2  column counter
mask     = &78
pcol     = &79                  \ current pass colour code 0-6
pcolhi   = &7A                  \ pcol << 4
cbuf     = &7B                  \ 4  colour codes of the 4 pixel rows of a column
tmp      = &7F

MACRO PUTB n
    LDA #n : JSR putc
ENDMACRO

.start
    JMP dump                    \ &2000  entry point

.options
    EQUB 0                      \ &2003  bit 0 set: swap black and white

\ ----------------------------------------------------------------------------
.dump
    LDA #6 : LDX #&FE : JSR OSBYTE      \ printer ignore char := &FE (never used)
    STX oldign                          \ (default is 10 = LF, which we need)
    LDA #&87 : JSR OSBYTE               \ read mode -> Y
    TYA : AND #7 : STA mode
    JSR setup_pcode
    JSR prt_init
    LDA mode : CMP #7 : BEQ dump7
    JSR gfx_dump
    JMP dump_end
.dump7
    JSR text_dump
.dump_end
    JSR prt_end
    LDA ESCFLG : BPL dump_ok
    LDA #126 : JSR OSBYTE               \ acknowledge ESCAPE
.dump_ok
    LDA #6 : LDX oldign : JSR OSBYTE    \ restore ignore char
    RTS

\ ---- BBC physical colour -> printer colour code ----------------------------
\ printer codes: 0 black 1 magenta 2 cyan 3 violet 4 yellow 5 orange 6 green
\ 7 = no ink (paper)
.setup_pcode
    LDX #7
.sp_l
    LDA pcodes,X : STA pcode,X
    DEX : BPL sp_l
    LDA options : AND #1 : BEQ sp_done
    LDA #7 : STA pcode+0
    LDA #0 : STA pcode+7
.sp_done
    RTS

.pcodes                         \ blk red grn yel blu mag cyn wht
    EQUB 0, 5, 6, 4, 3, 1, 2, 7

\ ---- printer set-up / tidy-up -----------------------------------------------
.prt_init
    LDA #2 : JSR OSWRCH
    PUTB 27 : PUTB &33 : PUTB 0         \ ESC 3 0   line feed = 0 (so an auto-LF CR is harmless)
    PUTB 27 : PUTB &55 : PUTB 1         \ ESC U 1   unidirectional, keeps colour passes registered
    LDA #3 : JMP OSWRCH

.prt_end
    LDA #2 : JSR OSWRCH
    PUTB 27 : PUTB &55 : PUTB 0         \ ESC U 0
    PUTB 27 : PUTB &72 : PUTB 0         \ ESC r 0   black ribbon
    PUTB 27 : PUTB &32                  \ ESC 2     1/6 inch line spacing
    LDA #3 : JMP OSWRCH

\ send A to the printer only (VDU 1,A)
.putc
    PHA
    LDA #1 : JSR OSWRCH
    PLA
    JMP OSWRCH

\ ============================================================================
\  Graphics modes 0-6
\ ============================================================================
.setup_gfx
    LDX mode
    LDA wtab_lo,X : STA wlo
    LDA wtab_hi,X : STA whi
    LDA reptab,X  : STA rep
    LDA dxtab,X   : STA dx
    LDA bandtab,X : STA nbands
    LDA ncoltab,X : STA ncol
    LDA #0 : STA lcol
.sg_pal
    LDA lcol : STA osw11
    LDA #11 : LDX #LO(osw11) : LDY #HI(osw11) : JSR OSWORD
    LDA osw11+1 : AND #7 : TAX
    LDA pcode,X
    LDX lcol : STA lut,X
    INC lcol : LDA lcol : CMP ncol : BNE sg_pal
    RTS

.gfx_dump
    JSR setup_gfx
    LDA #0 : STA band
.gd_band
    LDA ESCFLG : BMI gd_done
    JSR read_band_gfx
    JSR print_band
    INC band
    LDA band : CMP nbands : BNE gd_band
.gd_done
    RTS

\ read 4 pixel rows (= one print band) into colbuf, 2 bytes per column:
\   byte 0 = row0<<4 | row1     byte 1 = row2<<4 | row3     (printer colour codes)
.read_band_gfx
    LDA band : STA tmp : LDA #0 : STA tmp2          \ ytop = 1023 - 16*band
    ASL tmp : ROL tmp2 : ASL tmp : ROL tmp2
    ASL tmp : ROL tmp2 : ASL tmp : ROL tmp2
    SEC : LDA #&FF : SBC tmp : STA ytop
    LDA #3 : SBC tmp2 : STA ytop+1
    LDA #0 : STA present
    LDA #LO(colbuf) : STA ptr : LDA #HI(colbuf) : STA ptr+1
    LDA #0 : STA osw : STA osw+1                    \ x = 0
    LDA wlo : STA cnt : LDA whi : STA cnt+1
.rb_col
    LDA ytop : STA osw+2 : LDA ytop+1 : STA osw+3
    LDA #0 : STA ri
.rb_row
    LDA #9 : LDX #LO(osw) : LDY #HI(osw) : JSR OSWORD
    LDA osw+4 : CMP #16 : BCS rb_off
    TAX : LDA lut,X
    JMP rb_got
.rb_off
    LDA #7
.rb_got
    LDX ri : STA cbuf,X
    TAX : LDA bits,X : ORA present : STA present
    SEC : LDA osw+2 : SBC #4 : STA osw+2            \ next pixel row down
    LDA osw+3 : SBC #0 : STA osw+3
    INC ri : LDA ri : CMP #4 : BNE rb_row
    JSR pack_col
    CLC : LDA osw : ADC dx : STA osw                \ next column
    BCC rb_nx : INC osw+1
.rb_nx
    JSR dec_cnt
    BNE rb_col
    RTS

\ pack cbuf[0..3] into (ptr),0..1 and advance ptr by 2
.pack_col
    LDA cbuf : ASL A : ASL A : ASL A : ASL A : ORA cbuf+1
    LDY #0 : STA (ptr),Y
    LDA cbuf+2 : ASL A : ASL A : ASL A : ASL A : ORA cbuf+3
    INY : STA (ptr),Y
    CLC : LDA ptr : ADC #2 : STA ptr
    BCC pc_nx : INC ptr+1
.pc_nx
    RTS

\ 16 bit decrement of cnt; Z set when it reaches zero
.dec_cnt
    LDA cnt : BNE dc_lo
    DEC cnt+1
.dc_lo
    DEC cnt
    LDA cnt : ORA cnt+1
    RTS

\ ============================================================================
\  Print one band (8 pins = 4 screen pixel rows) from colbuf
\ ============================================================================
.print_band
    LDA #2 : JSR OSWRCH                             \ printer on
    LDA #0 : STA pcol
.pb_loop
    LDX pcol : LDA bits,X : AND present : BEQ pb_next
    JSR do_pass
.pb_next
    INC pcol : LDA pcol : CMP #7 : BNE pb_loop
    PUTB 27 : PUTB &4A : PUTB 24                    \ ESC J 24  (= 8 pins, 24/216")
    LDA #3 : JMP OSWRCH                             \ printer off

\ one ink colour across the whole line
.do_pass
    PUTB 27 : PUTB &72 : LDA pcol : JSR putc        \ ESC r colour
    PUTB 27 : PUTB &2A : PUTB 4 : PUTB 128 : PUTB 2 \ ESC * 4 640   (n1=128 n2=2)
    LDA pcol : ASL A : ASL A : ASL A : ASL A : STA pcolhi
    LDA #LO(colbuf) : STA ptr : LDA #HI(colbuf) : STA ptr+1
    LDA wlo : STA cnt : LDA whi : STA cnt+1
.dp_col
    LDA #0 : STA mask : LDY #0
    LDA (ptr),Y : AND #&F0 : CMP pcolhi : BNE dp_1
    LDA #&C0 : STA mask
.dp_1
    LDA (ptr),Y : AND #&0F : CMP pcol : BNE dp_2
    LDA mask : ORA #&30 : STA mask
.dp_2
    INY
    LDA (ptr),Y : AND #&F0 : CMP pcolhi : BNE dp_3
    LDA mask : ORA #&0C : STA mask
.dp_3
    LDA (ptr),Y : AND #&0F : CMP pcol : BNE dp_4
    LDA mask : ORA #&03 : STA mask
.dp_4
    LDX rep
.dp_rep
    LDA mask : JSR putc
    DEX : BNE dp_rep
    CLC : LDA ptr : ADC #2 : STA ptr
    BCC dp_nx : INC ptr+1
.dp_nx
    JSR dec_cnt
    BNE dp_col
    PUTB 13                                         \ CR: back to the left margin
    RTS

\ ============================================================================
\  MODE 7 (teletext)
\ ============================================================================
.text_dump
    LDA #&40 : STA wlo : LDA #1 : STA whi           \ 320 virtual columns
    LDA #2 : STA rep
    LDA #50 : STA nbands
    LDA #134 : JSR OSBYTE : STX savx : STY savy     \ text cursor
    LDA #160 : LDX #8  : JSR OSBYTE : STX winl      \ text window
    LDA #160 : LDX #9  : JSR OSBYTE : STX winb
    LDA #160 : LDX #10 : JSR OSBYTE : STX winr
    LDA #160 : LDX #11 : JSR OSBYTE : STX wint
    LDA #28 : JSR OSWRCH : LDA #0 : JSR OSWRCH      \ VDU 28,0,24,39,0
    LDA #24 : JSR OSWRCH : LDA #39 : JSR OSWRCH
    LDA #0 : JSR OSWRCH
    LDA #0 : STA trow
.td_row
    LDA ESCFLG : BMI td_done
    JSR read_trow
    JSR build_trow
    LDA #0 : STA half
.td_half
    JSR build_band7
    JSR print_band
    INC half : LDA half : CMP #2 : BNE td_half
    INC trow : LDA trow : CMP #25 : BNE td_row
.td_done
    LDA #28 : JSR OSWRCH : LDA winl : JSR OSWRCH    \ put the window and cursor back
    LDA winb : JSR OSWRCH : LDA winr : JSR OSWRCH
    LDA wint : JSR OSWRCH
    LDA #31 : JSR OSWRCH : LDA savx : JSR OSWRCH
    LDA savy : JMP OSWRCH

\ read one text row into rowchars (printer is off, so VDU 31 is not echoed)
.read_trow
    LDA #0 : STA ci
.rt_loop
    LDA #31 : JSR OSWRCH : LDA ci : JSR OSWRCH : LDA trow : JSR OSWRCH
    LDA #&87 : JSR OSBYTE
    TXA : LDX ci : STA rowchars,X
    INC ci : LDA ci : CMP #40 : BNE rt_loop
    RTS

\ run the teletext control-code state machine along the row.
\ output per cell: 8 glyph bytes (rowfont), foreground and background code
.build_trow
    LDA #7 : STA fg7
    LDA #0 : STA bg7 : STA gfx : STA sep
    LDA #LO(rowfont) : STA dptr : LDA #HI(rowfont) : STA dptr+1
    LDA #0 : STA ci
.bt_cell
    LDX ci : LDA rowchars,X : STA ch
    CMP #156 : BNE bt_a                             \ black background (acts at once)
    LDA #0 : STA bg7 : JMP bt_ctrl
.bt_a
    CMP #157 : BNE bt_b                             \ new background (acts at once)
    LDA fg7 : STA bg7 : JMP bt_ctrl
.bt_b
    CMP #128 : BCS bt_ctrl
    LDA gfx : BEQ bt_alpha
    LDA ch : AND #&20 : BEQ bt_alpha
    JSR make_sext
    JMP bt_store
.bt_alpha
    LDA ch : CMP #33 : BCC bt_ctrl
    STA osw10
    LDA #10 : LDX #LO(osw10) : LDY #HI(osw10) : JSR OSWORD
    LDY #0
.bt_cp
    LDA osw10+1,Y : STA (dptr),Y
    INY : CPY #8 : BNE bt_cp
    JMP bt_store
.bt_ctrl
    LDA #0 : LDY #7                                 \ control code / space: blank cell
.bt_bl
    STA (dptr),Y : DEY : BPL bt_bl
.bt_store
    LDX ci
    LDA fg7 : AND #7 : TAY : LDA pcode,Y : STA rowfg,X
    LDA bg7 : AND #7 : TAY : LDA pcode,Y : STA rowbg,X
    LDA ch : BPL bt_next                            \ codes that act on what follows
    CMP #129 : BCC bt_next
    CMP #136 : BCS bt_c1
    AND #7 : STA fg7 : LDA #0 : STA gfx : JMP bt_next       \ alpha colour
.bt_c1
    CMP #145 : BCC bt_next
    CMP #152 : BCS bt_c2
    AND #7 : STA fg7 : LDA #1 : STA gfx : JMP bt_next       \ graphics colour
.bt_c2
    CMP #153 : BNE bt_c3
    LDA #0 : STA sep : JMP bt_next                          \ contiguous graphics
.bt_c3
    CMP #154 : BNE bt_next
    LDA #1 : STA sep                                        \ separated graphics
.bt_next
    CLC : LDA dptr : ADC #8 : STA dptr
    BCC bt_nx : INC dptr+1
.bt_nx
    INC ci : LDA ci : CMP #40 : BEQ bt_end
    JMP bt_cell
.bt_end
    RTS

\ teletext block graphics: 2x3 blocks drawn into an 8x8 cell at (dptr)
.make_sext
    LDA sep : BNE ms_sep
    LDA #&F0 : STA lmask : LDA #&0F : STA rmask : JMP ms_go
.ms_sep
    LDA #&E0 : STA lmask : LDA #&0E : STA rmask
.ms_go
    LDY #0
.ms_row
    LDX rowreg,Y
    LDA #0 : STA tmp
    LDA sep : BEQ ms_cont
    LDA rowoff,Y : BNE ms_store
.ms_cont
    LDA ch : AND lbit,X : BEQ ms_r
    LDA lmask : STA tmp
.ms_r
    LDA ch : AND rbit,X : BEQ ms_store
    LDA tmp : ORA rmask : STA tmp
.ms_store
    LDA tmp : STA (dptr),Y
    INY : CPY #8 : BNE ms_row
    RTS

\ build colbuf for half (0/1) of the current text row: 320 columns x 4 pixel rows
.build_band7
    LDA #0 : STA present
    LDA #LO(colbuf) : STA ptr : LDA #HI(colbuf) : STA ptr+1
    LDA half : ASL A : ASL A : CLC : ADC #LO(rowfont) : STA fptr
    LDA #HI(rowfont) : ADC #0 : STA fptr+1
    LDA #0 : STA ci
.b7_cell
    LDY #3
.b7_ld
    LDA (fptr),Y : STA fb,Y
    DEY : BPL b7_ld
    LDX ci : LDA rowfg,X : STA fcode : LDA rowbg,X : STA bcode
    LDX bcode : LDA bits,X : ORA present : STA present
    LDA fb : ORA fb+1 : ORA fb+2 : ORA fb+3 : BEQ b7_nofg
    LDX fcode : LDA bits,X : ORA present : STA present
.b7_nofg
    LDA #8 : STA fxc
.b7_px
    ASL fb   : LDA bcode : BCC b7_s0 : LDA fcode
.b7_s0
    STA cbuf
    ASL fb+1 : LDA bcode : BCC b7_s1 : LDA fcode
.b7_s1
    STA cbuf+1
    ASL fb+2 : LDA bcode : BCC b7_s2 : LDA fcode
.b7_s2
    STA cbuf+2
    ASL fb+3 : LDA bcode : BCC b7_s3 : LDA fcode
.b7_s3
    STA cbuf+3
    JSR pack_col
    DEC fxc : BNE b7_px
    CLC : LDA fptr : ADC #8 : STA fptr
    BCC b7_nx : INC fptr+1
.b7_nx
    INC ci : LDA ci : CMP #40 : BEQ b7_end
    JMP b7_cell
.b7_end
    RTS

\ ============================================================================
\  data
\ ============================================================================
.bits    EQUB 1, 2, 4, 8, 16, 32, 64, 128

\ mode:      0    1    2    3    4    5    6
.wtab_lo EQUB &80, &40, &A0, &80, &40, &A0, &40     \ width in pixels
.wtab_hi EQUB   2,   1,   0,   2,   1,   0,   1
.reptab  EQUB   1,   2,   4,   1,   2,   4,   2     \ dots per pixel across
.dxtab   EQUB   2,   4,   8,   2,   4,   8,   4     \ OS units per pixel
.bandtab EQUB  64,  64,  64,  50,  64,  64,  50     \ 4 pixel rows per band
.ncoltab EQUB   2,   4,  16,   2,   2,   4,   2

.rowreg  EQUB 0, 0, 0, 1, 1, 2, 2, 2                \ sextant block rows 3,2,3
.rowoff  EQUB 0, 0, 1, 0, 1, 0, 0, 1                \ rows blanked when separated
.lbit    EQUB &01, &04, &10
.rbit    EQUB &02, &08, &40

\ ---- variables --------------------------------------------------------------
.mode    EQUB 0
.wlo     EQUB 0
.whi     EQUB 0
.rep     EQUB 0
.dx      EQUB 0
.nbands  EQUB 0
.ncol    EQUB 0
.band    EQUB 0
.present EQUB 0
.ytop    EQUW 0
.ri      EQUB 0
.tmp2    EQUB 0
.oldign  EQUB 0
.lcol    EQUB 0
.trow    EQUB 0
.ci      EQUB 0
.ch      EQUB 0
.fg7     EQUB 0
.bg7     EQUB 0
.gfx     EQUB 0
.sep     EQUB 0
.half    EQUB 0
.fcode   EQUB 0
.bcode   EQUB 0
.fxc     EQUB 0
.lmask   EQUB 0
.rmask   EQUB 0
.savx    EQUB 0
.savy    EQUB 0
.winl    EQUB 0
.winb    EQUB 0
.winr    EQUB 0
.wint    EQUB 0
.fb      EQUB 0, 0, 0, 0
.pcode   EQUB 0, 0, 0, 0, 0, 0, 0, 0
.lut     EQUB 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7
.osw     EQUB 0, 0, 0, 0, 0                         \ OSWORD 9  pixel
.osw11   EQUB 0, 0, 0, 0, 0                         \ OSWORD 11 palette
.osw10   EQUB 0, 0, 0, 0, 0, 0, 0, 0, 0            \ OSWORD 10 character definition
.code_end

SAVE "DUMP", CODE_ORG, code_end, start
PRINT "code ends at", ~code_end, " bytes used", code_end - CODE_ORG
