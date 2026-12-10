; Display around the Cornucopia SID player: the song's name, where it plays,
; what the three chip voices do, and how many raster lines a player call takes.
;
; SPDX-License-Identifier: MIT
; Copyright (c) 2026 Dr. Michael Lauer
;
; Permission is hereby granted, free of charge, to any person obtaining a copy
; of this software and associated documentation files (the "Software"), to deal
; in the Software without restriction, including without limitation the rights
; to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
; copies of the Software, and to permit persons to whom the Software is
; furnished to do so, subject to the following conditions:
;
; The above copyright notice and this permission notice shall be included in all
; copies or substantial portions of the Software.
;
; THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
; IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
; FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
; AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
; LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
; OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
; SOFTWARE.
;
; standalone.asm includes this file when SHOWCASE is set, calls showcase_init
; once and showcase_frame after every player call. The display reads the
; player's state and writes no SID register, so `make parity-showcase` has to
; find the same register writes as `make parity`.
;
; showcase-text.asm, generated with the song, holds the song's texts.

SCREEN          = $0400
COLOUR_RAM      = $d800
VIC_MEMORY      = $d018
BORDER          = $d020
BACKGROUND      = $d021

; The display never returns to BASIC and takes its zero page from it.
sc_source       = $02
sc_screen       = $04
sc_colour       = $06

BLACK           = 0
WHITE           = 1
CYAN            = 3
BLUE            = 6
YELLOW          = 7
LIGHT_RED       = 10
DARK_GREY       = 11
GREY            = 12
LIGHT_GREEN     = 13
LIGHT_BLUE      = 14

ROW_BRAND       = 1
ROW_TITLE       = 4
ROW_INFO        = 5
ROW_POSITION    = 9
ROW_HEADER      = 11
ROW_VOICE       = 13
ROW_SAMPLE      = 19
ROW_RASTER      = 22
ROW_CREDIT      = 24
RULE_ROWS       = [2, 7, 21]

COLUMN_ORDER    = 15
COLUMN_ROW      = 28
COLUMN_NOTE     = 6
COLUMN_INSTRUMENT = 12
COLUMN_WAVE     = 16
COLUMN_BAR      = 22
COLUMN_LINES    = 11
COLUMN_PEAK     = 34

BAR_WIDTH       = 16
; Where the bar of a voice with an open gate comes to rest. The player cannot
; read the chip's envelopes, so the bar shows the gate, not the loudness.
BAR_HELD        = 9
BAR_FULL        = $a0
SPACE           = $20
RULE            = $40
ITEM_END        = $ff

; The texts are written as they appear; the C64's default character set has
; its capitals at the screen codes 1 to 26.
                .enc "showcase"
                .cdef " ?", $20
                .cdef "AZ", $01

BRAND           = "CORNUCOPIA SOUND SYSTEM"
BRAND_COLUMN    = (40 - len(BRAND)) / 2
CREDIT          = "PAULINCHE - CORNUCOPIA SID PLAYER"
LAST_ORDER      = format("/%02X", SONG_ORDER_COUNT - 1)
VOICE_COLOURS   = [LIGHT_GREEN, YELLOW, LIGHT_RED]

                .include "showcase-text.asm"

item            .macro
                .word SCREEN + (\1) * 40 + (\2)
                .byte \3
                .text \4
                .byte ITEM_END
                .endm

at_row          .macro
                lda #<(SCREEN + (\1) * 40)
                sta sc_screen
                lda #>(SCREEN + (\1) * 40)
                sta sc_screen + 1
                .endm

showcase_init   lda #BLACK
                sta BORDER
                sta BACKGROUND
                ; Capitals and graphics from the character ROM, screen at $0400.
                lda #$15
                sta VIC_MEMORY
                ldx #0
-               lda #SPACE
                sta SCREEN,x
                sta SCREEN + $100,x
                sta SCREEN + $200,x
                sta SCREEN + $2e8,x
                lda #BLUE
                sta COLOUR_RAM,x
                sta COLOUR_RAM + $100,x
                sta COLOUR_RAM + $200,x
                sta COLOUR_RAM + $2e8,x
                inx
                bne -
                ldx #39
                lda #RULE
-
        .for rule_row in RULE_ROWS
                sta SCREEN + rule_row * 40,x
        .next
                dex
                bpl -
                ldx #sc_state_end - sc_state - 1
                lda #0
-               sta sc_state,x
                dex
                bpl -

                lda #<items
                sta sc_source
                lda #>items
                sta sc_source + 1
_item           ldy #1
                lda (sc_source),y
                bmi _done
                sta sc_screen + 1
                clc
                adc #>(COLOUR_RAM - SCREEN)
                sta sc_colour + 1
                dey
                lda (sc_source),y
                sta sc_screen
                sta sc_colour
                ldy #2
                lda (sc_source),y
                sta sc_value
                lda sc_source
                clc
                adc #3
                sta sc_source
                bcc +
                inc sc_source + 1
+               ldy #0
_character      lda (sc_source),y
                cmp #ITEM_END
                beq _next
                sta (sc_screen),y
                lda sc_value
                sta (sc_colour),y
                iny
                bne _character
_next           tya
                sec                     ; one more for the end marker
                adc sc_source
                sta sc_source
                bcc _item
                inc sc_source + 1
                bne _item
_done           rts

showcase_frame  lda RASTER
                ldx #BLACK
                stx BORDER
                sec
                sbc #CALL_RASTER - 1
                sta sc_lines
                cmp sc_peak
                bcc +
                sta sc_peak
+
                #at_row ROW_POSITION
                ldy #COLUMN_ORDER
                lda order
                jsr put_hex
                ldy #COLUMN_ROW
                lda row
                jsr put_hex

                #at_row ROW_RASTER
                ldy #COLUMN_LINES
                lda sc_lines
                jsr put_decimal
                ldy #COLUMN_PEAK
                lda sc_peak
                jsr put_decimal

                ldx #2
_voice          stx sc_voice
                lda lane_lo,x
                sta sc_screen
                lda lane_hi,x
                sta sc_screen + 1

                lda v_triggered,x
                beq _no_trigger
                lda #BAR_WIDTH
                bne _set_level
_no_trigger     ldy sc_level,x
                beq _level_done
                lda sh_control,x
                lsr a
                bcc _fall
                cpy #BAR_HELD + 1
                bcc _level_done
                lda sc_frames
                lsr a
                bcc _level_done
_fall           dey
                tya
_set_level      sta sc_level,x
_level_done
                ldy #COLUMN_NOTE
                lda v_instrument,x
                bne _named
                lda #'-'
                sta (sc_screen),y
                iny
                sta (sc_screen),y
                iny
                sta (sc_screen),y
                ldy #COLUMN_INSTRUMENT
                sta (sc_screen),y
                iny
                sta (sc_screen),y
                bne _wave
_named          lda v_note,x
                ldx #0
-               cmp #12
                bcc +
                sbc #12
                inx
                bne -
+               stx sc_value
                tax
                lda note_letter,x
                sta (sc_screen),y
                iny
                lda note_sign,x
                sta (sc_screen),y
                iny
                ldx sc_value
                lda octave_digit,x
                sta (sc_screen),y
                ldx sc_voice
                ldy v_instrument,x
                lda showcase_instrument_number,y
                ldy #COLUMN_INSTRUMENT
                jsr put_hex

_wave           ldx sc_voice
                lda sh_control,x
                sta sc_value
                ldy #COLUMN_WAVE + 3
                ldx #3
-               lda #'.'
                asl sc_value
                bcc +
                lda wave_letter,x
+               sta (sc_screen),y
                dey
                dex
                bpl -

                ldx sc_voice
                lda sc_level,x
                sta sc_value
                ldy #COLUMN_BAR
                ldx #0
-               lda #BAR_FULL
                cpx sc_value
                bcc +
                lda #'.'
+               sta (sc_screen),y
                iny
                inx
                cpx #BAR_WIDTH
                bne -

                ldx sc_voice
                dex
                bmi +
                jmp _voice
+
        .if SONG_SAMPLE_COUNT > 0
                ; The sample voice has no gate; its bar is lit while the
                ; timer clocks values out.
                #at_row ROW_SAMPLE
                ldx #'.'
                lda sample_active
                beq +
                ldx #BAR_FULL
+               txa
                ldy #COLUMN_BAR + BAR_WIDTH - 1
-               sta (sc_screen),y
                dey
                cpy #COLUMN_BAR
                bcs -
        .endif
                lda sc_frames
                lsr a
                lsr a
                sta sc_value
                ldx #len(BRAND) - 1
-               txa
                sec
                sbc sc_value
                and #$0f
                tay
                lda wash,y
                sta COLOUR_RAM + ROW_BRAND * 40 + BRAND_COLUMN,x
                dex
                bpl -
                inc sc_frames
                rts

; A = value, Y = column in the row at sc_screen. X is clobbered.
put_hex         pha
                lsr a
                lsr a
                lsr a
                lsr a
                tax
                lda hex_digit,x
                sta (sc_screen),y
                iny
                pla
                and #$0f
                tax
                lda hex_digit,x
                sta (sc_screen),y
                rts

; A = value, shown as two decimal digits; Y = column. X is clobbered.
put_decimal     cmp #100
                bcc +
                lda #99
+               ldx #'0'
-               cmp #10
                bcc +
                sbc #10
                inx
                bne -
+               pha
                txa
                sta (sc_screen),y
                iny
                pla
                ora #'0'
                sta (sc_screen),y
                rts

note_letter     .text "CCDDEFFGGAAB"
note_sign       .text "-#-#--#-#-#-"
; MIDI note 0 is C of the octave -1.
octave_digit    .text "-0123456789"
wave_letter     .text "TSPN"
hex_digit       .text "0123456789ABCDEF"
wash            .byte BLUE, BLUE, LIGHT_BLUE, LIGHT_BLUE, CYAN, CYAN, WHITE, WHITE
                .byte WHITE, CYAN, CYAN, LIGHT_BLUE, LIGHT_BLUE, BLUE, BLUE, BLUE
lane_lo         .byte <(SCREEN + range(3) * 80 + ROW_VOICE * 40)
lane_hi         .byte >(SCREEN + range(3) * 80 + ROW_VOICE * 40)

items           #item ROW_BRAND, BRAND_COLUMN, BLUE, BRAND
                #item ROW_TITLE, (40 - len(SHOWCASE_TITLE)) / 2, WHITE, SHOWCASE_TITLE
                #item ROW_INFO, (40 - len(SHOWCASE_INFO)) / 2, CYAN, SHOWCASE_INFO
                #item ROW_POSITION, COLUMN_ORDER - 6, GREY, "ORDER"
                #item ROW_POSITION, COLUMN_ORDER, WHITE, "00"
                #item ROW_POSITION, COLUMN_ORDER + 2, GREY, LAST_ORDER
                #item ROW_POSITION, COLUMN_ROW - 4, GREY, "ROW"
                #item ROW_POSITION, COLUMN_ROW, WHITE, "00"
                #item ROW_HEADER, 2, DARK_GREY, "V"
                #item ROW_HEADER, COLUMN_NOTE, DARK_GREY, "NOTE"
                #item ROW_HEADER, COLUMN_INSTRUMENT, DARK_GREY, "IN"
                #item ROW_HEADER, COLUMN_WAVE, DARK_GREY, "WAVE"
                #item ROW_HEADER, COLUMN_BAR, DARK_GREY, "GATE"
        .for voice in range(3)
                #item ROW_VOICE + voice * 2, 2, VOICE_COLOURS[voice], format("%d", voice + 1)
                #item ROW_VOICE + voice * 2, COLUMN_NOTE, WHITE, "---"
                #item ROW_VOICE + voice * 2, COLUMN_INSTRUMENT, GREY, "--"
                #item ROW_VOICE + voice * 2, COLUMN_WAVE, GREY, "...."
                #item ROW_VOICE + voice * 2, COLUMN_BAR, VOICE_COLOURS[voice], "." x BAR_WIDTH
        .next
        .if SONG_SAMPLE_COUNT > 0
                #item ROW_SAMPLE, 2, CYAN, "4"
                #item ROW_SAMPLE, COLUMN_NOTE, WHITE, "SAMPLE"
                #item ROW_SAMPLE, COLUMN_BAR, CYAN, "." x BAR_WIDTH
        .else
                #item ROW_SAMPLE, 2, DARK_GREY, "4"
                #item ROW_SAMPLE, COLUMN_NOTE, DARK_GREY, "SAMPLE VOICE: NO SAMPLES"
        .endif
                #item ROW_RASTER, COLUMN_LINES - 7, GREY, "PLAYER"
                #item ROW_RASTER, COLUMN_LINES, WHITE, "00"
                #item ROW_RASTER, COLUMN_LINES + 3, GREY, "RASTER LINES"
                #item ROW_RASTER, COLUMN_PEAK - 5, GREY, "PEAK"
                #item ROW_RASTER, COLUMN_PEAK, WHITE, "00"
                #item ROW_CREDIT, (40 - len(CREDIT)) / 2, DARK_GREY, CREDIT
                .word $ffff

sc_state
sc_level        .fill 3
sc_lines        .byte 0
sc_peak         .byte 0
sc_frames       .byte 0
sc_voice        .byte 0
sc_value        .byte 0
sc_state_end

                .enc "none"
