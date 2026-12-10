; C64 image of a .sid file around the Cornucopia SID player.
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
; The image is assembled as a program file; behind the header in
; sid-header.bin, its load address and all, it is the .sid file.
;
; A song without samples is the player alone: a PSID, whose host calls
; PLAYER_BASE for init and PLAYER_BASE + 3 on every frame.
;
; A song with samples plays them from a timer interrupt, which only the real
; machine has: an RSID. Its init at SIDFILE_INIT, the address the header
; names, takes the frame from the raster interrupt and returns.
;
; PLAYER_BASE, PLAYER_ZP and SIDFILE_INIT come from the assembler's command
; line; see the Makefile.

                .include "song-config.asm"

        .if SONG_SAMPLE_COUNT > 0
; With the KERNAL switched out the sample interrupt reaches the player seven
; cycles sooner, on every value.
PLAYER_NMI_VECTOR = $fffa
; First line below the display, as in standalone.asm: the next badline is
; far enough away that none stretches a player call.
CALL_RASTER     = $fb

                * = SIDFILE_INIT

rsid_init       sei
                lda #$7f
                sta $dc0d
                sta $dd0d
                lda $dc0d
                lda $dd0d
                lda #$35                ; RAM under the ROMs, I/O stays
                sta $01
                lda #<rsid_frame
                sta $fffe
                lda #>rsid_frame
                sta $ffff
                lda #CALL_RASTER
                sta $d012
                lda $d011
                and #$7f
                sta $d011
                lda #1
                sta $d01a
                sta $d019
                lda #0
                jsr player_init
                cli
                rts

rsid_frame      pha
                txa
                pha
                tya
                pha
                lda #1
                sta $d019
                jsr player_play
                pla
                tay
                pla
                tax
                pla
                rti

                .cerror * > PLAYER_BASE, "the init of the .sid file runs into the player"
        .endif

                .include "player.asm"
                .include "song-data.asm"

                .cerror * > $d000, "player and song do not fit below the I/O area"
