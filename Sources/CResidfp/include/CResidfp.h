// C interface to the vendored libresidfp, shaped for Swift ownership: one
// opaque chip, created and destroyed by the caller. No C++ exception leaves
// these functions.

#ifndef CRESIDFP_H
#define CRESIDFP_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct CResidfpChip CResidfpChip;

typedef enum {
    CResidfpModel6581 = 0,
    CResidfpModel8580 = 1,
} CResidfpModel;

// Builds a chip that resamples from `clockHz` to `sampleRate`. This computes
// filter and resampler tables and takes milliseconds: call it off the audio
// thread. Returns NULL when the model or the rates are not usable.
CResidfpChip *_Nullable cresidfp_create(CResidfpModel model, double clockHz, double sampleRate);

void cresidfp_destroy(CResidfpChip *_Nullable chip);

void cresidfp_reset(CResidfpChip *_Nonnull chip);

// `reg` is the offset from $D400.
void cresidfp_write(CResidfpChip *_Nonnull chip, uint8_t reg, uint8_t value);

// Runs the chip for `cycles` chip cycles and stores the samples this
// produces. Returns their number, or -1 when `capacity` cannot be guaranteed
// to hold them; the chip has not advanced in that case.
int32_t cresidfp_clock(CResidfpChip *_Nonnull chip, uint32_t cycles, int16_t *_Nonnull buffer, int32_t capacity);

// The largest number of samples `cycles` chip cycles can produce.
int32_t cresidfp_max_samples(const CResidfpChip *_Nonnull chip, uint32_t cycles);

const char *_Nonnull cresidfp_version(void);

#ifdef __cplusplus
}
#endif

#endif
