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
;   Interrupts        none taken, none masked.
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
STEP_SIZE       = 3
; Step pitches are stored with this offset so a note plus a negative relative
; step stays an unsigned byte.
PITCH_BIAS      = 64
MAXIMUM_NOTE    = PITCH_BIAS + (SONG_MAXIMUM_PITCH >> 8)

zp_ptr          = PLAYER_ZP
zp_tmp          = PLAYER_ZP + 2

                * = PLAYER_BASE

player_init     jmp init
player_play     jmp play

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
                lda sh_mode_volume
                sta SID + $18
                rts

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

init            ldx #state_end - state_begin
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
                ldx #2
-               lda v_sounding,x
                beq +
                lda v_triggered,x
                bne +
                jsr advance_program
+               dex
                bpl -

                ldx filter_owner
                bmi +
                lda filter_claimed
                bne +
                jsr advance_filter
+
                jsr compute_voices
                jsr compute_shared
                jsr emit
                jmp advance_transport

; --- Row decoding -----------------------------------------------------------

decode_row      ldx order
                ldy song_order_pattern,x
                lda row
                lsr a
                lsr a
                lsr a
                lsr a
                sta zp_tmp
                lda row
                asl a
                asl a
                asl a
                asl a
                clc
                adc song_pattern_lo,y
                sta zp_ptr
                lda zp_tmp
                adc song_pattern_hi,y
                sta zp_ptr + 1

                ldx #0
                ldy #0
_cell           cpx #SAMPLE_CHANNEL
                beq _sample
                lda (zp_ptr),y
                beq +
                sta v_selected,x
+               iny
                lda (zp_ptr),y
                beq _effect
                sty cell_offset
                ldy v_selected,x
                beq +
                jsr trigger
+               ldy cell_offset
_effect         iny
                lda (zp_ptr),y
                beq _next
                cmp #EFFECT_NOTE_OFF
                bne _global
                cpx #SAMPLE_CHANNEL
                beq _next
                lda #$fe
                sta v_gate_mask,x
                cpx filter_owner
                bne _next
                lda #$ff
                sta filter_owner
                bne _next
                ; The sample voice has no driver yet: its notes are skipped,
                ; its effects still steer the song.
_sample         iny
                bne _effect
_global         sta zp_tmp
                iny
                lda (zp_ptr),y
                sty cell_offset
                ldy zp_tmp
                ; Opcodes 1 to 3 store their argument into the three bytes
                ; that follow each other at effect_targets.
                sta effect_targets - 1,y
                ldy cell_offset
                dey
_next           iny
                iny
                inx
                cpx #4
                bne _cell

        .if SONG_GROOVE_LENGTH > 0
                ldx groove_index
                lda song_groove,x
        .else
                lda speed
        .endif
                sta row_ticks
                rts

; A = note + 1, X = voice, Y = instrument number.
trigger         sec
                sbc #1
                sta v_note,x
                tya
                sta v_instrument,x
                lda #1
                sta v_sounding,x
                sta v_triggered,x
                sta v_dirty,x
                lda trigger_mask
                ora voice_bit,x
                sta trigger_mask
                lda #$ff
                sta v_gate_mask,x
                lda #0
                sta v_step,x
                sta v_step_calls,x
                sta v_pw_falling,x
                sta v_vib_lo,x
                sta v_vib_hi,x
                sta v_vib_falling,x
                lda ins_pulse_lo,y
                sta v_pw_lo,x
                lda ins_pulse_hi,y
                sta v_pw_hi,x
                lda ins_vibrato_delay,y
                sta v_vib_delay,x
                ; The triangle starts at its centre: the first leg is half one.
                lda ins_vibrato_half,y
                lsr a
                sta v_vib_calls,x
                lda ins_flags,y
                bpl _no_claim
                stx filter_owner
                lda ins_cutoff_lo,y
                sta filter_cutoff
                lda ins_cutoff_hi,y
                sta filter_cutoff + 1
                inc filter_claimed
                rts
_no_claim       cpx filter_owner
                bne +
                lda #$ff
                sta filter_owner
+               rts

; --- Instrument programs ----------------------------------------------------

; X = voice.
advance_program ldy v_instrument,x
                ; A sequence resting on a last step that loops to itself has
                ; nothing left to count.
                lda v_step,x
                cmp ins_hold_step,y
                beq _pulse
                inc v_step_calls,x
                lda v_step_calls,x
                cmp ins_calls_per_step,y
                bcc _pulse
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

_pulse          lda ins_pulse_speed,y
                beq _vibrato
                sta zp_tmp
                lda v_pw_falling,x
                bne _pulse_down
                clc
                lda v_pw_lo,x
                adc zp_tmp
                sta v_pw_lo,x
                bcc +
                inc v_pw_hi,x
+               lda v_pw_lo,x
                cmp ins_pulse_max_lo,y
                lda v_pw_hi,x
                sbc ins_pulse_max_hi,y
                bcc _vibrato
                lda ins_pulse_max_lo,y
                sta v_pw_lo,x
                lda ins_pulse_max_hi,y
                sta v_pw_hi,x
                inc v_pw_falling,x
                bne _vibrato
_pulse_down     sec
                lda v_pw_lo,x
                sbc zp_tmp
                sta v_pw_lo,x
                lda v_pw_hi,x
                sbc #0
                sta v_pw_hi,x
                bcc _pulse_floor
                lda ins_pulse_min_lo,y
                cmp v_pw_lo,x
                lda ins_pulse_min_hi,y
                sbc v_pw_hi,x
                bcc _vibrato
_pulse_floor    lda ins_pulse_min_lo,y
                sta v_pw_lo,x
                lda ins_pulse_min_hi,y
                sta v_pw_hi,x
                lda #0
                sta v_pw_falling,x

_vibrato        lda ins_vibrato_step,y
                beq _done
                sta zp_tmp
                lda v_vib_delay,x
                beq +
                dec v_vib_delay,x
                rts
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
                bne _done
                lda v_vib_falling,x
                eor #1
                sta v_vib_falling,x
                lda ins_vibrato_half,y
                sta v_vib_calls,x
_done           rts

; X = filter-owning voice.
advance_filter  ldy v_instrument,x
                lda ins_sweep_speed,y
                beq _done
                sta zp_tmp
                lda filter_cutoff
                cmp ins_sweep_target_lo,y
                lda filter_cutoff + 1
                sbc ins_sweep_target_hi,y
                bcs _down
                clc
                lda filter_cutoff
                adc zp_tmp
                sta filter_cutoff
                bcc +
                inc filter_cutoff + 1
+               lda filter_cutoff
                cmp ins_sweep_target_lo,y
                lda filter_cutoff + 1
                sbc ins_sweep_target_hi,y
                bcc _done
                bcs _arrive
_down           sec
                lda filter_cutoff
                sbc zp_tmp
                sta filter_cutoff
                lda filter_cutoff + 1
                sbc #0
                sta filter_cutoff + 1
                bcc _arrive
                lda filter_cutoff
                cmp ins_sweep_target_lo,y
                lda filter_cutoff + 1
                sbc ins_sweep_target_hi,y
                bcs _done
_arrive         lda ins_sweep_target_lo,y
                sta filter_cutoff
                lda ins_sweep_target_hi,y
                sta filter_cutoff + 1
_done           rts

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
                bne +
                clc
                lda zp_tmp
                adc v_note,x
                sta zp_tmp
+
                ; Without a vibrato offset the pitch is a whole note, whose
                ; frequency the song data holds ready. Every freshly triggered
                ; note takes this path, which keeps the most expensive calls
                ; short. Above the range the general path clamps.
                lda v_vib_lo,x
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

                ; Pitch = note * 256 + vibrato offset, so the offset's high
                ; byte moves the note and its low byte is the fraction. The
                ; carry of the note addition tells an overflow from an
                ; underflow only together with the offset's sign.
_bend           clc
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
                cmp v_vib_lo,x
                bcc _clamp_high
_in_range       lda v_vib_lo,x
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
                ldy v_instrument,x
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
                lda ins_resonance,y
                ora routing
                sta sh_resonance
                lda ins_filter_mode,y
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
filter_claimed  .byte 0
routing         .byte 0
cell_offset     .byte 0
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
v_pw_falling    .fill 3
v_vib_delay     .fill 3
v_vib_calls     .fill 3
v_vib_lo        .fill 3
v_vib_hi        .fill 3
v_vib_falling   .fill 3
v_dirty         .fill 3
v_control       .fill 3
v_route         .fill 3

sh_frequency_lo .fill 3
sh_frequency_hi .fill 3
sh_control      .fill 3
sh_cutoff_lo    .byte 0
sh_cutoff_hi    .byte 0
sh_resonance    .byte 0
sh_mode_volume  .byte 0
state_end
