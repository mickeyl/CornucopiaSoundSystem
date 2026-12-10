; SID toolchain spike (SID_TARGET_PLAN.md, Phase 0).
;
; Proves three things before any player exists:
;   1. 64tass builds a runnable .prg and x64sc runs it headless.
;   2. VICE's `dump` sound device yields an ordered SID write trace.
;   3. A two-phase hard restart with an exact 300-cycle gap fits one call.
;
; Every call ends with a trace marker: the raw CIA timer value of the call
; goes to the unused SID registers $1e/$1f. Call 0 runs an empty routine, so
; its marker is the measurement overhead the host subtracts.

SID             = $d400
RASTER          = $d012
CIA1_TA         = $dc04
CIA1_CRA        = $dc0e
DEBUGCART       = $d7ff

CALL_RASTER     = $fb           ; first line below the display: no badlines
                                ; for the next ~6800 cycles
TOTAL_CALLS     = 16
RESTART_CALL    = 2
RELEASE_CALL    = 11

FREQ            = $1cd6         ; A-4 at the PAL clock
PULSE           = $0800

                * = $0801
                .word (+), 2026
                .null $9e, format("%d", start)
+               .word 0

start           sei
                lda #$7f
                sta $dc0d
                sta $dd0d
                lda $dc0d
                lda $dd0d
                lda #0
                sta call

frame           lda RASTER
                cmp #CALL_RASTER
                bne frame

                lda #$ff
                sta CIA1_TA
                sta CIA1_TA+1
                lda #%00011001  ; force load, one-shot, start
                sta CIA1_CRA
                jsr play
                lda #%00001000  ; stop
                sta CIA1_CRA
                lda CIA1_TA
                sta SID+$1e
                lda CIA1_TA+1
                sta SID+$1f

                inc call
                lda call
                cmp #TOTAL_CALLS
                beq done
-               lda RASTER      ; leave the call line before polling again
                cmp #CALL_RASTER
                beq -
                jmp frame

done            lda #0
                sta DEBUGCART   ; x64sc -debugcart exits with this code
-               jmp -

play            lda call
                bne +
                rts             ; call 0: measurement overhead only
+               cmp #1
                bne +
                lda #$0f
                sta SID+$18
                rts
+               cmp #RESTART_CALL
                beq restart
                cmp #RELEASE_CALL
                bcs release

sustain         lda #<FREQ
                sta SID+0
                lda #>FREQ
                sta SID+1
                lda #<PULSE
                sta SID+2
                lda #>PULSE
                sta SID+3
                lda #$41
                sta SID+4
                rts

release         lda #$40
                sta SID+4
                rts

restart         lda #0
                sta SID+5
                sta SID+6
                lda #$08
                sta SID+4       ; last write of the reset group

                ; 296 cycles here, then the 4-cycle STA whose write lands on
                ; cycle 300 after the reset group's last write.
                ldx #57         ; 2
delay           dex             ; 57 * 5 - 1 = 284
                bne delay
                .cerror (* >> 8) != (delay >> 8), "delay loop must not cross a page"
                nop             ; 6
                nop
                nop
                lda #<FREQ      ; 2
                nop             ; 2

                sta SID+0       ; first write of the trigger group
                lda #>FREQ
                sta SID+1
                lda #<PULSE
                sta SID+2
                lda #>PULSE
                sta SID+3
                lda #$09
                sta SID+5
                lda #$a8
                sta SID+6
                lda #$41
                sta SID+4
                rts

call            .byte 0
