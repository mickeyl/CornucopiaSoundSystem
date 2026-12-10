; Runnable program around the Cornucopia SID player.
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
; TRACE = 0 plays the song until reset. TRACE = 1 is the parity build: it
; plays TRACE_CALLS calls, ends every call with a marker on the unused SID
; registers $1e/$1f that carries the raw CIA timer value of the call, and
; leaves the emulator through the VICE debug cartridge. The first marker
; times nothing: the measurement overhead the host subtracts, so a call's
; cost runs from the caller's JSR to the return of its RTS.
;
; SHOWCASE = 1 adds the display of showcase.asm around the same frame loop.
; The player call stays where it is, so both builds play the same writes.
;
; PLAYER_BASE, PLAYER_ZP, TRACE, TRACE_CALLS and SHOWCASE come from the
; assembler's command line; see the Makefile.

RASTER          = $d012
CIA1_TA         = $dc04
CIA1_CRA        = $dc0e
DEBUGCART       = $d7ff
; First line below the display. The next badline is about 6800 cycles away,
; so no player call is stretched by one and the hard restart gap is exact.
CALL_RASTER     = $fb
; Border colour while a player call runs: its height is the call's cost.
CALL_BAND       = 11

                .include "song-config.asm"

        .if SONG_SAMPLE_COUNT > 0
; With the KERNAL switched out the sample interrupt reaches the player seven
; cycles sooner, on every value.
PLAYER_NMI_VECTOR = $fffa
        .endif

                * = $0801
                .word (+), 2026
                .null $9e, format("%d", start)
+               .word 0

timer_start     .macro
                lda #$ff
                sta CIA1_TA
                sta CIA1_TA + 1
                lda #%00011001  ; force load, one-shot, start
                sta CIA1_CRA
                .endm

timer_stop      .macro
                lda #%00001000  ; stop
                sta CIA1_CRA
                lda CIA1_TA
                sta SID + $1e
                lda CIA1_TA + 1
                sta SID + $1f
                .endm

start           sei
                lda #$7f
                sta $dc0d
                sta $dd0d
                lda $dc0d
                lda $dd0d
        .if SONG_SAMPLE_COUNT > 0
                lda #$35                ; RAM under the ROMs, I/O stays
                sta $01
        .endif
        .if SHOWCASE
                jsr showcase_init
        .endif
                lda #0
                jsr player_init
        .if TRACE
                lda #<TRACE_CALLS
                sta calls_left
                lda #>TRACE_CALLS
                sta calls_left + 1
                jsr wait_frame
                #timer_start
                #timer_stop
        .endif

frame           jsr wait_frame
        .if SHOWCASE
                lda #CALL_BAND
                sta BORDER
        .endif
        .if TRACE
                lda calls_left
                ora calls_left + 1
                beq done
                #timer_start
                jsr player_play
                #timer_stop
                lda calls_left
                bne +
                dec calls_left + 1
+               dec calls_left
        .else
                jsr player_play
        .endif
        .if SHOWCASE
                jsr showcase_frame
        .endif
                jmp frame

        .if TRACE
done            lda #0
                sta DEBUGCART
-               jmp -

calls_left      .word 0
        .endif

; The line is taken on reaching it or any of the four after it: a sample
; interrupt between two looks at the register is as long as a raster line.
wait_frame      lda RASTER
                cmp #CALL_RASTER
                bcs wait_frame
-               lda RASTER
                cmp #CALL_RASTER
                bcc -
                rts

        .if SHOWCASE
                .include "showcase.asm"
        .endif

                .cerror * > PLAYER_BASE, "the program wrapper runs into the player"

                .include "player.asm"
                .include "song-data.asm"

                .cerror * > $d000, "player and song do not fit below the I/O area"
