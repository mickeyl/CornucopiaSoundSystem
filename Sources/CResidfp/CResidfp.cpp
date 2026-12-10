#include "CResidfp.h"

#include <cmath>
#include <new>

#include "residfp/residfp.h"
#include "siddefs-fp.h"

struct CResidfpChip {
    reSIDfp::residfp sid;
    double samplesPerCycle;
};

CResidfpChip *cresidfp_create(CResidfpModel model, double clockHz, double sampleRate) {
    if (!(clockHz > 0) || !(sampleRate > 0)) { return nullptr; }
    try {
        CResidfpChip *chip = new CResidfpChip();
        chip->samplesPerCycle = sampleRate / clockHz;
        const auto chipModel = model == CResidfpModel8580 ? reSIDfp::CSG8580 : reSIDfp::MOS6581;
        if (!chip->sid.setChipModel(chipModel)
            || !chip->sid.setSamplingParameters(clockHz, reSIDfp::RESAMPLE, sampleRate)) {
            delete chip;
            return nullptr;
        }
        chip->sid.reset();
        return chip;
    } catch (...) {
        return nullptr;
    }
}

void cresidfp_destroy(CResidfpChip *chip) {
    delete chip;
}

void cresidfp_reset(CResidfpChip *chip) {
    try {
        chip->sid.reset();
    } catch (...) {
    }
}

void cresidfp_write(CResidfpChip *chip, uint8_t reg, uint8_t value) {
    try {
        chip->sid.write(reg, value);
    } catch (...) {
    }
}

int32_t cresidfp_max_samples(const CResidfpChip *chip, uint32_t cycles) {
    // The resampler carries a fraction of a sample from one call to the next
    // and runs a little faster than the nominal ratio (measured: 0.03 %), so
    // the bound leaves room for both.
    return static_cast<int32_t>(std::ceil(static_cast<double>(cycles) * chip->samplesPerCycle * 1.001)) + 2;
}

int32_t cresidfp_clock(CResidfpChip *chip, uint32_t cycles, int16_t *buffer, int32_t capacity) {
    if (cresidfp_max_samples(chip, cycles) > capacity) { return -1; }
    try {
        return chip->sid.clock(cycles, buffer);
    } catch (...) {
        return 0;
    }
}

const char *cresidfp_version(void) {
    return residfp_version_string;
}
