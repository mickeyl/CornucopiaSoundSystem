; Cornucopia SID player for the 6510, player ABI v0.
;
; This file is copied into exported projects and becomes part of the exported
; program. Unlike the application that exports it, it is under the MIT
; license below, so that music exported with it stays its author's to license.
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
; ABI
;   PLAYER_BASE + 0   init. Resets the song. A, X and Y are clobbered.
;   PLAYER_BASE + 3   play. Call once per frame. A, X and Y are clobbered.
;   Zero page         four bytes from PLAYER_ZP, used only inside init/play.
;   Interrupts        none taken, none masked, in a song without samples.
;
; A song with samples plays them through the volume register from the NMI of
; CIA 2 timer A. The player then owns that timer, its control register and the
; NMI vector at PLAYER_NMI_VECTOR, which it points at its own handlers; it
; uses no zero page there and keeps A, X and Y. PLAYER_NMI_VECTOR is $0318,
; the KERNAL's indirection, unless the including file defines it: $fffa, with
; the KERNAL switched out, saves seven cycles on every sample value.
;
; The including file defines PLAYER_BASE and PLAYER_ZP, includes
; song-config.asm before this file and song-data.asm after it.
;
; Every play call computes all register values first, then writes them in the
; contract's order: the reset group of freshly triggered voices, the hard
; restart gap, and the canonical group of all 25 registers. The host kernel
; (SIDPlayerKernel.swift) is the reference; a change here without the same
; change there breaks parity.
;
; Instrument tables are indexed by instrument number. Number 0 is no
; instrument: its entries are zero, which is what a voice that never played
; writes.

SID             = $d400
SAMPLE_CHANNEL  = 3
EFFECT_NOTE_OFF = 4
; Effects a chip voice carries through the calls of its row. The numbers are
; SIDEffectOpcode's.
FX_ARPEGGIO     = 5
FX_SLIDE_UP     = 6
FX_SLIDE_DOWN   = 7
FX_PORTAMENTO   = 8
FX_VIBRATO      = 9
FX_CUT          = 10
FX_DELAY        = 11
FX_LEGATO       = 12
; Phase of an effect vibrato that is not running.
VIBRATO_RESTS   = $80
STEP_SIZE       = 3
; Bits of ins_flags besides bit 0, which routes the voice through the filter.
FLAG_CLAIMS_FILTER  = $80
FLAG_FILTER_CARRIES = $40
FLAG_PULSE_CARRIES  = $20
; v_triggered of a note that left its pulse table running.
TRIGGER_CARRIES = 2
; Step pitches are stored with this offset so a note plus a negative relative
; step stays an unsigned byte.
PITCH_BIAS      = 64
MAXIMUM_NOTE    = PITCH_BIAS + (SONG_MAXIMUM_PITCH >> 8)

zp_ptr          = PLAYER_ZP
zp_tmp          = PLAYER_ZP + 2

CIA2_TIMER_A    = $dd04
CIA2_INTERRUPTS = $dd0d
CIA2_CONTROL_A  = $dd0e
; The trace build names the sample it starts, and 0 for a stop, on an unused
; register: the comparison tells the sample's values from the player's own
; writes to the volume register by it.
SAMPLE_TAG      = SID + $1d

        .weak
PLAYER_NMI_VECTOR = $0318
TRACE           = 0
        .endweak

                * = PLAYER_BASE

player_init     jmp init
player_play     jmp play

        .if SONG_SAMPLE_COUNT > 0
; --- Sample voice: the interrupt side ---------------------------------------

; A data byte holds two values. Two handlers take turns, one per nibble, and
; each points the vector at the other, which is cheaper than a flag. Both put
; their value into the register 33 cycles after the interrupt, so the values
; come one timer period apart; the operands of their instructions are the
; voice's state. With the interrupt's own seven cycles a value costs 51 and
; 55 cycles; `SIDSampleVoice.handlerCycles` is their mean.
;
; A handler reads the CIA's interrupt register, which lets the next interrupt
; through, only when all that is left of it is to restore A. A badline can
; hold a handler up until the next underflow is due; that interrupt then
; enters the other handler, which finds everything in place.

nmi_first       sta nmi_first_a + 1
nmi_data        = * + 1
                lda $ffff
                sta nmi_play + 1
                lsr a
                lsr a
                lsr a
                lsr a
nmi_shadow_first = * + 1
                ora #0
                sta SID + $18
                lda #<nmi_second
                sta PLAYER_NMI_VECTOR
                bit CIA2_INTERRUPTS
nmi_first_a     lda #0
                rti

nmi_second      sta nmi_second_a + 1
                lda #<nmi_first
                sta PLAYER_NMI_VECTOR
                inc nmi_data
nmi_play        lda #0
                and #$0f
nmi_shadow_second = * + 1
                ora #0
                sta SID + $18
                lda nmi_data
                beq nmi_page
nmi_compare
nmi_end_lo      = * + 1
                cmp #0
                beq nmi_last
nmi_done        bit CIA2_INTERRUPTS
nmi_second_a    lda #0
                rti

nmi_page        inc nmi_data + 1
                bne nmi_compare
nmi_last        lda nmi_data + 1
nmi_end_hi      = * + 1
                cmp #0
                bne nmi_done
                ; The data is through: a loop goes on at its start, and a
                ; sample that plays once has one more interrupt to come.
nmi_loop_hi     = * + 1
                lda #0
                beq nmi_once
                sta nmi_data + 1
nmi_loop_lo     = * + 1
                lda #0
                sta nmi_data
                jmp nmi_done
nmi_once        lda #<nmi_end
                sta PLAYER_NMI_VECTOR
                bne nmi_done

; One period after a sample's last value: the register goes back to the
; frame player.
nmi_end         sta nmi_end_a + 1
                lda #0
                sta CIA2_CONTROL_A
                sta sample_active
                lda nmi_shadow_first
                ora #SONG_MASTER_VOLUME
                sta SID + $18
                bit CIA2_INTERRUPTS
nmi_end_a       lda #0
nmi_idle        rti
                .cerror (nmi_first >> 8) != (nmi_idle >> 8), "the sample handlers must share one page: they switch the vector's low byte only"
        .endif

; --- Register writes --------------------------------------------------------

; The register writes come first in memory: their hard restart timing needs
; branches that stay inside one page, and here no other change moves them.

emit            lda trigger_mask
                beq _canonical
        .if SONG_HARD_RESTART
                ; The contract puts exactly HARD_RESTART_GAP cycles between
                ; the last reset write and the first canonical write. Every
                ; path from here to there has a fixed length: a voice that is
                ; skipped costs 5 cycles, which is one turn of the delay loop,
                ; so the loop count depends only on the last triggered voice.
                ldx #0
                ldy #$08
_reset
          .for voice := 0, voice < 3, voice += 1
                lsr a
                bcc +
                stx SID + voice * 7 + 5
                stx SID + voice * 7 + 6
                sty SID + voice * 7 + 4
+
          .next
                ldy trigger_mask
                ldx restart_loops,y
_wait           dex
                bne _wait
                .cerror (* >> 8) != (_reset >> 8), "the hard restart code must not cross a page"
        .else
          .for voice := 0, voice < 3, voice += 1
                lsr a
                bcc +
                pha
                ldy v_instrument + voice
                lda ins_first_control,y
                sta SID + voice * 7 + 4
                pla
+
          .next
        .endif
_canonical
        .for voice := 0, voice < 3, voice += 1
                lda sh_frequency_lo + voice
                sta SID + voice * 7 + 0
                lda sh_frequency_hi + voice
                sta SID + voice * 7 + 1
                lda v_pw_lo + voice
                sta SID + voice * 7 + 2
                lda v_pw_hi + voice
                sta SID + voice * 7 + 3
                ldy v_instrument + voice
                lda ins_attack_decay,y
                sta SID + voice * 7 + 5
                lda ins_sustain_release,y
                sta SID + voice * 7 + 6
                ; Control last: the gate opens on a complete voice state.
                lda sh_control + voice
                sta SID + voice * 7 + 4
        .next
                lda sh_cutoff_lo
                sta SID + $15
                lda sh_cutoff_hi
                sta SID + $16
                lda sh_resonance
                sta SID + $17
        .if SONG_SAMPLE_COUNT > 0
                ; A playing sample has the volume nibble; the filter mode
                ; reaches the chip with its next value. The handlers get the
                ; mode before the look at the voice, so a sample that ends in
                ; between hands the register back with the new one.
                lda sh_mode_volume
                and #$f0
                sta nmi_shadow_first
                sta nmi_shadow_second
                lda sample_active
                bne +
                lda sh_mode_volume
                sta SID + $18
+               rts
        .else
                lda sh_mode_volume
                sta SID + $18
                rts
        .endif

HARD_RESTART_GAP = 300
; From the last reset write to the first canonical write: 5 cycles per voice
; skipped after it, LDY and LDX (8), the loop (5 per turn, less 1), and the
; first LDA/STA pair (8).
restart_turns   .function last_voice
                .endf (HARD_RESTART_GAP - 15 - (2 - last_voice) * 5) / 5
                .cerror (HARD_RESTART_GAP - 15) % 5 != 0, "the delay loop cannot hit the hard restart gap"
        .if SONG_HARD_RESTART
; Indexed by the mask of triggered voices; its highest bit is the last voice.
restart_loops   .byte 0
                .byte restart_turns(0)
                .byte restart_turns(1), restart_turns(1)
                .byte restart_turns(2), restart_turns(2), restart_turns(2), restart_turns(2)
                .cerror (* >> 8) != (restart_loops >> 8), "the delay table must not cross a page"
        .endif

; --- Entry points -----------------------------------------------------------

init
        .if SONG_SAMPLE_COUNT > 0
                jsr sample_stop
                lda #$7f
                sta CIA2_INTERRUPTS
                lda #<nmi_idle
                sta PLAYER_NMI_VECTOR
                lda #>nmi_idle
                sta PLAYER_NMI_VECTOR + 1
                lda #$81
                sta CIA2_INTERRUPTS
        .endif
                ldx #state_end - state_begin
                lda #0
-               sta state_begin - 1,x
                dex
                bne -
                .cerror state_end - state_begin > 255, "player state must fit one index register"
                lda #SONG_SPEED
                sta speed
                lda #$ff
                sta pending_jump
                sta pending_break
                sta filter_owner
        .if SONG_SAMPLE_COUNT > 0
                sta sample_cut
        .endif
                rts

play            lda #0
                sta v_triggered
                sta v_triggered + 1
                sta v_triggered + 2
                sta trigger_mask
                sta filter_claimed
                lda tick
                bne +
                jsr decode_row
+
        .if SONG_SAMPLE_COUNT > 0
                lda tick
                cmp sample_cut
                bne +
                jsr sample_stop
+
        .endif
                jsr run_effects

                ldx #2
_voice          lda v_sounding,x
                beq _next
                lda v_triggered,x
        .if SONG_PULSE_CARRIES
                beq _program
                ; A fresh note rests its tables in this call; only a pulse
                ; table that carries on from the note before moves.
                cmp #TRIGGER_CARRIES
                bne _next
                jsr advance_pulse
                jmp _next
_program
        .else
                bne _next
        .endif
                jsr advance_program
_next           dex
                bpl _voice

        .if SONG_FILTER_ROWS > 1
                ldx filter_owner
                bmi +
                lda filter_claimed
                bne +
                jsr advance_filter
+
        .endif
                jsr compute_voices
                jsr compute_shared
                jsr emit
                jmp advance_transport

; --- Row decoding -----------------------------------------------------------

decode_row      ldx order
                ldy song_order_pattern,x
                lda song_rowlo_lo,y
                sta zp_ptr
                lda song_rowlo_hi,y
                sta zp_ptr + 1
                lda song_rowhi_lo,y
                sta zp_tmp
                lda song_rowhi_hi,y
                sta zp_tmp + 1
                ldy row
                lda (zp_ptr),y
                tax
                lda (zp_tmp),y
                sta zp_ptr + 1
                stx zp_ptr

                ; A row is a mask and the fields of the cells that have any.
                ; Each cell owns two bits of the mask, the first voice the
                ; lowest: an effect half (argument, effect) and a note half
                ; (instrument, note), stored in that order.
                ldy #0
                lda (zp_ptr),y
                sta row_mask
                iny
                ldx #0
_cell           lsr row_mask
                bcs _with_effect
                ; A cell without an effect on a voice that carries none has
                ; nothing to end and nothing to begin. Most cells are like
                ; that, and the calls that decode a row are the longest.
                lda v_fx,x
                beq +
                lda #0
                sta zp_tmp
                sta zp_tmp + 1
                sty cell_offset
                jsr latch_effect
                ldy cell_offset
+               lsr row_mask
                bcc _next
                lda (zp_ptr),y
                beq +
                sta v_selected,x
+               iny
                lda (zp_ptr),y
                beq _unplayed
                sty cell_offset
                ldy v_selected,x
                beq +
                jsr trigger
+               ldy cell_offset
_unplayed       iny
_next           inx
                cpx #SAMPLE_CHANNEL
                bne _cell
                beq _sample_voice

_with_effect    lda (zp_ptr),y
                sta zp_tmp + 1
                iny
                lda (zp_ptr),y
                sta zp_tmp
                iny
                cmp #FX_ARPEGGIO
                bcs _latch
                lda v_fx,x
                beq _note
_latch          sty cell_offset
                jsr latch_effect
                ldy cell_offset
_note           lsr row_mask
                bcc _row_effect
                lda (zp_ptr),y
                beq +
                sta v_selected,x
+               iny
                lda (zp_ptr),y
                beq _silent
                sty cell_offset
                ldy v_selected,x
                beq +
                jsr start_note
+               ldy cell_offset
_silent         iny
                ; A voice effect has been latched. What else there is belongs
                ; to the row: a note off, or one of the song's effects, whose
                ; opcodes 1 to 3 store their argument into the three bytes
                ; that follow each other at effect_targets.
_row_effect     lda v_fx,x
                bne _next
                lda zp_tmp
                cmp #EFFECT_NOTE_OFF
                bcc _global
                bne _next
                jsr release
                bne _next
_global         sty cell_offset
                tay
                lda zp_tmp + 1
                sta effect_targets - 1,y
                ldy cell_offset
                bne _next

_sample_voice
        .if SONG_SAMPLE_COUNT > 0
                jsr sample_cell
        .else
                ; A song without samples has nothing to play here; the
                ; voice's effects still steer the song.
                lsr row_mask
                bcc +
                lda (zp_ptr),y
                tax
                iny
                lda (zp_ptr),y
                cmp #EFFECT_NOTE_OFF
                bcs +
                tay
                txa
                sta effect_targets - 1,y
+
        .endif

        .if SONG_GROOVE_LENGTH > 0
                ldx groove_index
                lda song_groove,x
        .else
                lda speed
        .endif
                sta row_ticks
                rts

; A = note + 1, X = voice, Y = instrument number. The row's effect decides
; whether the note triggers now, later, or only moves the pitch.
start_note      pha
                lda v_fx,x
                cmp #FX_DELAY
                bne +
                pla
                sta v_delay_note,x
                rts
+               cmp #FX_PORTAMENTO
                beq _retarget
                cmp #FX_LEGATO
                bne _trigger
                ; A voice that never played has nothing to carry over.
_retarget       lda v_sounding,x
                beq _trigger
                pla
                sec
                sbc #1
                sta v_target,x
                ldy v_fx,x
                cpy #FX_LEGATO
                bne +
                sta v_note,x
                lda #0
                sta v_fine,x
                inc v_dirty,x
+               rts
_trigger        pla

; A = note + 1, X = voice, Y = instrument number. X is kept.
trigger         sec
                sbc #1
                sta v_note,x
                sta v_target,x
        .if SONG_PULSE_CARRIES
                ; A note that repeats the voice's instrument may keep the
                ; pulse width and the place in its table. Before the first
                ; note v_instrument is 0, which is no instrument's number.
                lda ins_flags,y
                and #FLAG_PULSE_CARRIES
                beq _pulse_starts
                tya
                cmp v_instrument,x
                bne _pulse_starts
                lda #TRIGGER_CARRIES
                bne _pulse_done
_pulse_starts
        .endif
                lda ins_pulse_lo,y
                sta v_pw_lo,x
                lda ins_pulse_hi,y
                sta v_pw_hi,x
        .if SONG_PULSE_ROWS > 1
                lda ins_pulse_row,y
                sta v_pt_row,x
                lda ins_pulse_calls,y
                sta v_pt_calls,x
        .endif
                lda #1
_pulse_done     sta v_triggered,x
                tya
                sta v_instrument,x
                lda #1
                sta v_sounding,x
                sta v_dirty,x
                lda trigger_mask
                ora voice_bit,x
                sta trigger_mask
                lda #$ff
                sta v_gate_mask,x
                lda #0
                sta v_step,x
                sta v_step_calls,x
                sta v_vib_falling,x
                sta v_fine,x
                ; The bend starts at what an effect vibrato of this row holds,
                ; which runs on under the new note; without one that is zero.
        .if SONG_FINE_TUNES
                ; A fine tune is where the instrument's bend starts: the
                ; vibrato swings around it and no call pays for it again.
                clc
                lda v_fxvib_lo,x
                adc ins_tune_lo,y
                sta v_vib_lo,x
                lda v_fxvib_hi,x
                adc ins_tune_hi,y
                sta v_vib_hi,x
        .else
                lda v_fxvib_lo,x
                sta v_vib_lo,x
                lda v_fxvib_hi,x
                sta v_vib_hi,x
        .endif
                lda ins_vibrato_delay,y
                sta v_vib_delay,x
                ; The triangle starts at its centre: the first leg is half one.
                lda ins_vibrato_half,y
                lsr a
                sta v_vib_calls,x
                lda ins_flags,y
                bpl _no_claim
                stx filter_owner
        .if SONG_FILTER_CARRIES
                ; A filter table that carries on from the last note of this
                ; instrument advances in this call like in any other; one
                ; that starts over rests in the call that starts it.
                and #FLAG_FILTER_CARRIES
                beq _filter_starts
                cpy filter_instrument
                beq _claimed
_filter_starts  sty filter_instrument
        .endif
                lda ins_cutoff_lo,y
                sta filter_cutoff
                lda ins_cutoff_hi,y
                sta filter_cutoff + 1
                lda ins_resonance,y
                sta filter_resonance
                lda ins_filter_mode,y
                sta filter_mode
        .if SONG_FILTER_ROWS > 1
                lda ins_filter_row,y
                sta filter_row
                lda ins_filter_calls,y
                sta filter_calls
        .endif
                inc filter_claimed
_claimed        rts
_no_claim       cpx filter_owner
                bne +
                lda #$ff
                sta filter_owner
+               rts

; X = voice. Shuts the gate; a released owner gives the filter back. Returns
; with the zero flag clear.
release         cpx filter_owner
                bne +
                lda #$ff
                sta filter_owner
+               lda #$fe
                sta v_gate_mask,x
                rts

; --- Pattern effects --------------------------------------------------------

; X = voice, zp_tmp = effect, zp_tmp + 1 = argument. Takes the row's effect
; over for its calls; what the last row's effect added to the pitch for the
; moment ends with that row.
latch_effect    lda zp_tmp + 1
                sta v_fx_arg,x
                lda #0
                sta v_delay_note,x
                sta v_arp_phase,x
                ldy v_arp,x
                beq +
                sta v_arp,x
                inc v_dirty,x
+               lda zp_tmp
                cmp #FX_ARPEGGIO
                bcs +
                ; Song effects and the note off are the row's, not the voice's.
                lda #0
+               sta v_fx,x
                cmp #FX_VIBRATO
                beq _vibrato
                cmp #FX_PORTAMENTO
                bne +
                lda zp_tmp + 1
                beq +
                sta v_porta_rate,x
+               lda #VIBRATO_RESTS
                sta v_fxvib_phase,x
                lda v_fxvib_lo,x
                ora v_fxvib_hi,x
                beq _done
                jmp clear_fxvib
                ; A vibrato that begins starts at the centre; one that
                ; carries on from the row before keeps its place. A nibble
                ; of zero keeps the last speed or depth.
_vibrato        lda v_fxvib_phase,x
                bpl +
                lda #0
                sta v_fxvib_phase,x
+               lda zp_tmp + 1
                and #$f0
                bne +
                lda v_vib_memory,x
                and #$f0
+               sta zp_tmp
                lda zp_tmp + 1
                and #$0f
                bne +
                lda v_vib_memory,x
                and #$0f
+               ora zp_tmp
                sta v_vib_memory,x
_done           rts

; Voices in rising order, as the host kernel takes them: two delayed notes
; that claim the filter in the same call must settle it the same way.
run_effects     lda v_fx
                ora v_fx + 1
                ora v_fx + 2
                beq _none
                ldx #0
_voice          ldy v_fx,x
                beq +
                jsr _handler
+               inx
                cpx #3
                bne _voice
_none           rts
                ; Leaves through the handler's RTS.
_handler        lda handler_hi - FX_ARPEGGIO,y
                pha
                lda handler_lo - FX_ARPEGGIO,y
                pha
                rts

; The legato does all it does when its row is decoded.
handlers        = [on_arpeggio, on_slide_up, on_slide_down, on_portamento, on_vibrato, on_cut, on_delay, run_effects._none]
handler_lo      .byte <(handlers - 1)
handler_hi      .byte >(handlers - 1)

; The note plus nothing, the high nibble and the low nibble in turn.
on_arpeggio     lda #0
                ldy v_arp_phase,x
                beq _set
                lda v_fx_arg,x
                cpy #1
                bne _low
                lsr a
                lsr a
                lsr a
                lsr a
                bpl _set
_low            and #$0f
_set            cmp v_arp,x
                beq +
                sta v_arp,x
                inc v_dirty,x
+               iny
                cpy #3
                bcc +
                ldy #0
+               tya
                sta v_arp_phase,x
                rts

; A = rate in sixteenths of a semitone. Leaves it in 1/256 semitones in
; zp_tmp (low) and zp_tmp + 1 (high).
load_rate       sta zp_tmp + 1
                asl a
                asl a
                asl a
                asl a
                sta zp_tmp
                lda zp_tmp + 1
                lsr a
                lsr a
                lsr a
                lsr a
                sta zp_tmp + 1
                rts

; Slides and the portamento rest on a row's first call, as in ProTracker.
on_slide_up     lda tick
                beq _rest
                lda v_fx_arg,x
                jsr load_rate
                clc
                lda v_fine,x
                adc zp_tmp
                sta v_fine,x
                lda v_note,x
                adc zp_tmp + 1
                sta v_note,x
                cmp #>SONG_MAXIMUM_PITCH
                bcc _moved
                bne _top
                lda #<SONG_MAXIMUM_PITCH
                cmp v_fine,x
                bcs _moved
_top            lda #>SONG_MAXIMUM_PITCH
                sta v_note,x
                lda #<SONG_MAXIMUM_PITCH
                sta v_fine,x
_moved          inc v_dirty,x
_rest           rts

on_slide_down   lda tick
                beq _rest
                lda v_fx_arg,x
                jsr load_rate
                sec
                lda v_fine,x
                sbc zp_tmp
                sta v_fine,x
                lda v_note,x
                sbc zp_tmp + 1
                sta v_note,x
                bcs +
                lda #0
                sta v_note,x
                sta v_fine,x
+               inc v_dirty,x
_rest           rts

; Towards the note in v_target, whose fraction is zero.
on_portamento   lda tick
                beq _rest
                lda v_porta_rate,x
                jsr load_rate
                lda v_note,x
                cmp v_target,x
                bcc _up
                bne _down
                lda v_fine,x
                beq _rest
_down           sec
                lda v_fine,x
                sbc zp_tmp
                sta v_fine,x
                lda v_note,x
                sbc zp_tmp + 1
                sta v_note,x
                bcc _arrive
                cmp v_target,x
                bcs _moved
_arrive         lda v_target,x
                sta v_note,x
                lda #0
                sta v_fine,x
_moved          inc v_dirty,x
_rest           rts
_up             clc
                lda v_fine,x
                adc zp_tmp
                sta v_fine,x
                lda v_note,x
                adc zp_tmp + 1
                sta v_note,x
                cmp v_target,x
                bcs _arrive
                bcc _moved

; A triangle over 64 phases with its peak at 16; the offset is position
; times depth times two, in 1/256 semitones.
on_vibrato      lda tick
                bne +
                rts
+               lda v_vib_memory,x
                lsr a
                lsr a
                lsr a
                lsr a
                clc
                adc v_fxvib_phase,x
                and #$3f
                sta v_fxvib_phase,x
                ; A = distance from the centre, Y = 1 below it.
                ldy #0
                cmp #16
                bcc _scale
                cmp #48
                bcs _tail
                cmp #33
                bcs _below
                eor #$ff
                sec
                adc #32
                bpl _scale
_below          sbc #32
                iny
                bne _scale
_tail           eor #$ff
                sec
                adc #64
                iny
_scale          sta zp_tmp
                sty zp_ptr
                lda v_vib_memory,x
                and #$0f
                sta zp_tmp + 1
                lda #0
                ldy #4
-               lsr zp_tmp + 1
                bcc +
                clc
                adc zp_tmp
+               asl zp_tmp
                dey
                bne -
                asl a
                sta zp_tmp
                lda #0
                rol a
                sta zp_tmp + 1
                lda zp_ptr
                beq +
                sec
                lda #0
                sbc zp_tmp
                sta zp_tmp
                lda #0
                sbc zp_tmp + 1
                sta zp_tmp + 1
+               jsr clear_fxvib
                clc
                lda v_vib_lo,x
                adc zp_tmp
                sta v_vib_lo,x
                lda v_vib_hi,x
                adc zp_tmp + 1
                sta v_vib_hi,x
                lda zp_tmp
                sta v_fxvib_lo,x
                lda zp_tmp + 1
                sta v_fxvib_hi,x
                rts

; X = voice. Takes the effect vibrato's offset out of the voice's bend, which
; it shares with the instrument's vibrato.
clear_fxvib     sec
                lda v_vib_lo,x
                sbc v_fxvib_lo,x
                sta v_vib_lo,x
                lda v_vib_hi,x
                sbc v_fxvib_hi,x
                sta v_vib_hi,x
                lda #0
                sta v_fxvib_lo,x
                sta v_fxvib_hi,x
                inc v_dirty,x
                rts

on_cut          lda tick
                cmp v_fx_arg,x
                bne +
                jsr release
+               rts

on_delay        lda tick
                cmp v_fx_arg,x
                bne +
                lda v_delay_note,x
                beq +
                pha
                lda #0
                sta v_delay_note,x
                pla
                ldy v_selected,x
                jsr trigger
+               rts

; --- Instrument programs ----------------------------------------------------

; X = voice. The step sequence and the vibrato of a running note; its pulse
; table follows.
advance_program ldy v_instrument,x
                ; A sequence resting on a last step that loops to itself has
                ; nothing left to count.
                lda v_step,x
                cmp ins_hold_step,y
                beq _vibrato
                inc v_step_calls,x
                lda v_step_calls,x
                cmp ins_calls_per_step,y
                bcc _vibrato
                lda #0
                sta v_step_calls,x
                lda v_step,x
                cmp ins_last_step,y
                beq _loop
                clc
                adc #STEP_SIZE
                bne _store_step
_loop           lda ins_loop_step,y
_store_step     sta v_step,x
                inc v_dirty,x

_vibrato        lda ins_vibrato_step,y
                beq advance_pulse
                sta zp_tmp
                lda v_vib_delay,x
                beq +
                dec v_vib_delay,x
                jmp advance_pulse
+               lda v_vib_falling,x
                bne _vibrato_down
                clc
                lda v_vib_lo,x
                adc zp_tmp
                sta v_vib_lo,x
                bcc _vibrato_leg
                inc v_vib_hi,x
                bcs _vibrato_leg
_vibrato_down   sec
                lda v_vib_lo,x
                sbc zp_tmp
                sta v_vib_lo,x
                bcs _vibrato_leg
                dec v_vib_hi,x
_vibrato_leg    inc v_dirty,x
                dec v_vib_calls,x
                bne advance_pulse
                lda v_vib_falling,x
                eor #1
                sta v_vib_falling,x
                lda ins_vibrato_half,y
                sta v_vib_calls,x

; X = voice. One call of the voice's pulse table: the row adds to the width
; for its calls or sets it in one, then hands over to the row it names. Row 0
; is the rest of a width that stays. The width wraps at twelve bits like the
; register.
advance_pulse
        .if SONG_PULSE_ROWS > 1
                ldy v_pt_row,x
                beq _done
                lda ptab_calls,y
                beq _set
                clc
                lda v_pw_lo,x
                adc ptab_lo,y
                sta v_pw_lo,x
                lda v_pw_hi,x
                adc ptab_hi,y
                and #$0f
                sta v_pw_hi,x
                dec v_pt_calls,x
                bne _done
_next           lda ptab_next,y
                sta v_pt_row,x
                tay
                lda ptab_calls,y
                sta v_pt_calls,x
_done           rts
_set            lda ptab_lo,y
                sta v_pw_lo,x
                lda ptab_hi,y
                sta v_pw_hi,x
                jmp _next
        .else
                rts
        .endif

; One call of the filter table, which works like a pulse table on the eleven
; bits of the cutoff. A row that sets brings resonance and mode with it.
        .if SONG_FILTER_ROWS > 1
advance_filter  ldy filter_row
                beq _done
                lda ftab_calls,y
                beq _set
                clc
                lda filter_cutoff
                adc ftab_lo,y
                sta filter_cutoff
                lda filter_cutoff + 1
                adc ftab_hi,y
                and #$07
                sta filter_cutoff + 1
                dec filter_calls
                bne _done
_next           lda ftab_next,y
                sta filter_row
                tay
                lda ftab_calls,y
                sta filter_calls
_done           rts
_set            lda ftab_lo,y
                sta filter_cutoff
                lda ftab_hi,y
                sta filter_cutoff + 1
                lda ftab_parameter,y
                and #$f0
                sta filter_resonance
                lda ftab_parameter,y
                asl a
                asl a
                asl a
                asl a
                sta filter_mode
                jmp _next
        .endif

; --- Register values --------------------------------------------------------

; Control of every sounding voice, and its frequency when the note, the step
; or the vibrato moved since the last call. A voice that never played keeps
; the zeros its state starts with.
compute_voices  ldx #2
_voice          lda v_sounding,x
                beq _next
                lda v_dirty,x
                bne _refresh
_control        lda v_control,x
                and v_gate_mask,x
                sta sh_control,x
_next           dex
                bpl _voice
                rts

_refresh        lda #0
                sta v_dirty,x
                ldy v_instrument,x
                lda ins_flags,y
                lsr a
                lda #0
                bcc +
                lda voice_bit,x
+               sta v_route,x
                lda ins_steps_lo,y
                sta zp_ptr
                lda ins_steps_hi,y
                sta zp_ptr + 1
                ldy v_step,x
                lda (zp_ptr),y
                sta v_control,x
                iny
                lda (zp_ptr),y
                sta zp_tmp
                iny
                lda (zp_ptr),y
                beq _relative
                ; An absolute step is a fixed pitch: it ignores the note and
                ; what slides and arpeggios did to it.
                lda #0
                beq _fraction
                ; The sum stays below 256, so no carry reaches the second
                ; addition.
_relative       clc
                lda zp_tmp
                adc v_note,x
                adc v_arp,x
                sta zp_tmp
                lda v_fine,x
                ; The step is read and its pointer free: it keeps the
                ; fraction of the pitch.
_fraction       sta zp_ptr
                ; Without fraction and bend the pitch is a whole note, whose
                ; frequency the song data holds ready. Every freshly triggered
                ; note takes this path, which keeps the most expensive calls
                ; short. Above the range the general path clamps.
                ora v_vib_lo,x
                ora v_vib_hi,x
                bne _bend
                ldy zp_tmp
                cpy #PITCH_BIAS
                bcs +
                ldy #PITCH_BIAS
+               cpy #MAXIMUM_NOTE + 1
                bcs _clamp_high
                lda song_note_frequency_lo - PITCH_BIAS,y
                sta sh_frequency_lo,x
                lda song_note_frequency_hi - PITCH_BIAS,y
                sta sh_frequency_hi,x
                jmp _control

                ; Pitch = note * 256 + fraction + bend. The carry of the
                ; note addition tells an overflow from an underflow only
                ; together with the bend's sign.
_bend           clc
                lda zp_ptr
                adc v_vib_lo,x
                sta zp_ptr
                lda zp_tmp
                adc v_vib_hi,x
                tay
                lda v_vib_hi,x
                bmi _negative
                bcs _clamp_high
                bcc _range
_negative       bcc _clamp_low
_range          cpy #PITCH_BIAS
                bcc _clamp_low
                cpy #MAXIMUM_NOTE
                bcc _in_range
                bne _clamp_high
                lda #<SONG_MAXIMUM_PITCH
                cmp zp_ptr
                bcc _clamp_high
_in_range       lda zp_ptr
                jmp _lookup
_clamp_low      ldy #PITCH_BIAS
                lda #0
                beq _lookup
_clamp_high     ldy #MAXIMUM_NOTE
                lda #<SONG_MAXIMUM_PITCH

                ; Y = biased note, A = fraction of a semitone in 1/256.
_lookup         lsr a
                lsr a
                lsr a
                lsr a
                ora note_entry - PITCH_BIAS,y
                pha
                lda note_shift - PITCH_BIAS,y
                sta zp_tmp + 1
                pla
                tay
                lda song_frequency_lo,y
                sta zp_tmp
                lda song_frequency_hi,y
                ldy zp_tmp + 1
                beq _store
                bmi _double
-               lsr a
                ror zp_tmp
                dey
                bne -
                ; The last bit shifted out rounds to nearest.
                bcc _store
                inc zp_tmp
                bne _store
                adc #0
                bcc _store
_double         asl zp_tmp
                rol a
_store          sta sh_frequency_hi,x
                lda zp_tmp
                sta sh_frequency_lo,x
                jmp _control

compute_shared  lda v_route
                ora v_route + 1
                ora v_route + 2
                sta routing
                ldx filter_owner
                bmi _idle
                lda filter_cutoff
                and #$07
                sta sh_cutoff_lo
                lda filter_cutoff + 1
                asl a
                asl a
                asl a
                asl a
                asl a
                sta zp_tmp
                lda filter_cutoff
                lsr a
                lsr a
                lsr a
                ora zp_tmp
                sta sh_cutoff_hi
                lda filter_resonance
                ora routing
                sta sh_resonance
                lda filter_mode
                ora #SONG_MASTER_VOLUME
                sta sh_mode_volume
                rts
_idle           lda #SONG_IDLE_CUTOFF & $07
                sta sh_cutoff_lo
                lda #SONG_IDLE_CUTOFF >> 3
                sta sh_cutoff_hi
                lda #SONG_IDLE_RESONANCE << 4
                ora routing
                sta sh_resonance
                lda #SONG_IDLE_FILTER_MODE | SONG_MASTER_VOLUME
                sta sh_mode_volume
                rts

; --- Transport --------------------------------------------------------------

advance_transport
                inc tick
                lda tick
                cmp row_ticks
                bcc _done
                lda #0
                sta tick
        .if SONG_GROOVE_LENGTH > 0
                ldx groove_index
                inx
                cpx #SONG_GROOVE_LENGTH
                bne +
                ldx #0
+               stx groove_index
        .endif
                ldx pending_jump
                ldy pending_break
                lda #$ff
                sta pending_jump
                sta pending_break
                cpx #$ff
                beq _no_jump
                cpy #$ff
                bne enter
                ldy #0
                beq enter
_no_jump        cpy #$ff
                bne enter_next
                ldx order
                ldy song_order_pattern,x
                lda row
                cmp song_pattern_last_row,y
                beq _pattern_end
                inc row
_done           rts
                ; Only a pattern that ends on its own is repeated.
_pattern_end    ldy repeats_done
                iny
                tya
                cmp song_order_repeat,x
                bcs _leave
                sty repeats_done
                lda #0
                sta row
                rts
_leave          ldy #0

; Y = row to start at.
enter_next      ldx order
                inx
                cpx #SONG_ORDER_COUNT
                bcc enter
                ldx #0

; X = order, Y = row to start at.
enter           stx order
                lda #0
                sta repeats_done
                lda song_order_pattern,x
                tax
                tya
                cmp song_pattern_last_row,x
                bcc +
                lda song_pattern_last_row,x
+               sta row
                rts

        .if SONG_SAMPLE_COUNT > 0
; --- Sample voice: the frame side -------------------------------------------

; The sample voice's cell, the last of a row: Y is at its fields in the row
; at (zp_ptr), and the two lowest bits of row_mask say which halves it has.
; Its note, cut and note off are done here, and so are the song's effects
; that stand in its column.
sample_cell     lda #$ff
                sta sample_cut
                lda #0
                sta zp_tmp
                lsr row_mask
                bcc +
                lda (zp_ptr),y
                sta zp_tmp + 1
                iny
                lda (zp_ptr),y
                sta zp_tmp
                iny
+               lsr row_mask
                bcc _effect
                lda (zp_ptr),y
                beq +
                sta sample_selected
+               iny
                lda (zp_ptr),y
                tax
                lda zp_tmp
                cmp #EFFECT_NOTE_OFF
                beq _stop
                cmp #FX_CUT
                bne _start
                lda zp_tmp + 1
                sta sample_cut
                ; A cut on the row's first call leaves nothing of the note.
                beq _done
_start          txa
                beq _song
                jsr sample_start
_song           ldy zp_tmp
                beq _done
                cpy #EFFECT_NOTE_OFF
                bcs _done
                lda zp_tmp + 1
                sta effect_targets - 1,y
_done           rts
_effect         lda zp_tmp
                cmp #EFFECT_NOTE_OFF
                beq _stop
                cmp #FX_CUT
                bne _song
                lda zp_tmp + 1
                sta sample_cut
                rts
_stop           jmp sample_stop

; A = note + 1. Starts the selected sample at the note's period; a note
; outside the latch table plays at the table's end.
sample_start    ldy sample_selected
                beq _none
                clc
                adc #SONG_SAMPLE_BELOW_ROOT - 1
                sec
                sbc smp_root - 1,y
                bcs +
                lda #0
+               cmp #SONG_SAMPLE_PERIODS
                bcc +
                lda #SONG_SAMPLE_PERIODS - 1
+               tax
                ; An underflow of the timer's last cycles is still served by
                ; the old sample's handler, one instruction after the stop at
                ; the latest. The handlers' state changes only after that.
                lda #0
                sta CIA2_CONTROL_A
                lda sample_latch_lo,x
                sta CIA2_TIMER_A
                lda sample_latch_hi,x
                sta CIA2_TIMER_A + 1
                lda smp_start_lo - 1,y
                sta nmi_data
                lda smp_start_hi - 1,y
                sta nmi_data + 1
                lda smp_end_lo - 1,y
                sta nmi_end_lo
                lda smp_end_hi - 1,y
                sta nmi_end_hi
                lda smp_loop_lo - 1,y
                sta nmi_loop_lo
                lda smp_loop_hi - 1,y
                sta nmi_loop_hi
                lda #<nmi_first
                sta PLAYER_NMI_VECTOR
                lda #>nmi_first
                sta PLAYER_NMI_VECTOR + 1
          .if TRACE
                sty SAMPLE_TAG
          .endif
                lda #1
                sta sample_active
                bit CIA2_INTERRUPTS
                lda #%00010001          ; load the latch, run on after an underflow
                sta CIA2_CONTROL_A
_none           rts

; Keeps X and Y, returns with A = 0. The volume nibble stays where the sample
; left it until the call's own write to the register.
sample_stop     lda #0
                sta CIA2_CONTROL_A
                sta sample_active
          .if TRACE
                sta SAMPLE_TAG
          .endif
                rts
        .endif

; --- Tables -----------------------------------------------------------------

voice_bit       .byte 1, 2, 4

; Position of a note inside its octave in the frequency table, and how far the
; table entry is shifted right for the note's octave. Notes above the table's
; octave are doubled instead.
note_entry
        .for note := 0, note < 128, note += 1
                .byte (note % 12) * 16
        .next
note_shift
        .for note := 0, note < 128, note += 1
                .byte note < 96 ? 7 - note / 12 : $ff
        .next

; --- State ------------------------------------------------------------------

state_begin
tick            .byte 0
row_ticks       .byte 0
order           .byte 0
repeats_done    .byte 0
row             .byte 0
groove_index    .byte 0
effect_targets
speed           .byte 0
pending_jump    .byte 0
pending_break   .byte 0
filter_owner    .byte 0
filter_cutoff   .word 0
; Resonance in the high nibble and the mode bits as the registers take them.
filter_resonance .byte 0
filter_mode     .byte 0
filter_row      .byte 0
filter_calls    .byte 0
; The instrument the filter state belongs to; a note of it can carry on.
filter_instrument .byte 0
filter_claimed  .byte 0
routing         .byte 0
cell_offset     .byte 0
row_mask        .byte 0
trigger_mask    .byte 0

v_selected      .fill 3
v_instrument    .fill 3
v_note          .fill 3
v_sounding      .fill 3
v_triggered     .fill 3
v_gate_mask     .fill 3
v_step          .fill 3
v_step_calls    .fill 3
v_pw_lo         .fill 3
v_pw_hi         .fill 3
v_pt_row        .fill 3
v_pt_calls      .fill 3
v_vib_delay     .fill 3
v_vib_calls     .fill 3
v_vib_lo        .fill 3
v_vib_hi        .fill 3
v_vib_falling   .fill 3
v_dirty         .fill 3
; v_note is the whole part of the voice's pitch and v_fine its fraction in
; 1/256 semitones; slides and the portamento move both.
v_fine          .fill 3
v_target        .fill 3
v_fx            .fill 3
v_fx_arg        .fill 3
v_arp           .fill 3
v_arp_phase     .fill 3
v_porta_rate    .fill 3
v_vib_memory    .fill 3
v_fxvib_phase   .fill 3
v_fxvib_lo      .fill 3
v_fxvib_hi      .fill 3
v_delay_note    .fill 3
v_control       .fill 3
v_route         .fill 3

sh_frequency_lo .fill 3
sh_frequency_hi .fill 3
sh_control      .fill 3
sh_cutoff_lo    .byte 0
sh_cutoff_hi    .byte 0
sh_resonance    .byte 0
sh_mode_volume  .byte 0
        .if SONG_SAMPLE_COUNT > 0
; Number of the sample the next note plays, 0 for none.
sample_selected .byte 0
sample_active   .byte 0
; Call of the row that cuts the sample, $ff for none.
sample_cut      .byte 0
        .endif
state_end

                ; `SIDTargetAnalyzer.playerReservedBytes` promises the song data
                ; the memory behind this much player.
                .cerror * - PLAYER_BASE > (SONG_SAMPLE_COUNT > 0 ? $0c80 : $0a80), "the player outgrew the memory the target check reserves for it"
