// IMBE codec layer for the RedDV plugin: packing of the P25 û vectors and one
// codec channel (encoder and/or decoder) with erased-frame concealment.
// Copyright (C) 2026 the RedDV IMBE plugin contributors. GPL-3.0-or-later.

#ifndef REDDV_IMBE_CODEC_H
#define REDDV_IMBE_CODEC_H

#include <cstdint>
#include <memory>

#include "imbe_vocoder.h"
#include "typedef.h"

namespace imbe {

constexpr int kSamples = 160;      // 20 ms at 8 kHz
constexpr int kFrameBytes = 11;    // 88 bits
constexpr int kVectors = 8;        // û0..û7

// Bit widths of û0..û7 for P25 Phase 1 full-rate voice (TIA-102.BABA).
constexpr int kVectorBits[kVectors] = {12, 12, 12, 12, 11, 11, 11, 7};

// Packs û0..û7 into 11 bytes, MSB first, in vector order.
void pack(const int16_t vec[kVectors], uint8_t out[kFrameBytes]);

// Unpacks 11 bytes into û0..û7.
void unpack(const uint8_t in[kFrameBytes], int16_t vec[kVectors]);

class Channel {
public:
    Channel(bool encode, bool decode);

    bool canEncode() const { return enc_ != nullptr; }
    bool canDecode() const { return dec_ != nullptr; }

    // Clears all codec state, as at the start of a new call.
    void reset();

    // 160 samples in, 11 bytes out.
    void encode(const int16_t pcm[kSamples], uint8_t frame[kFrameBytes]);

    // 11 bytes in (ignored when erased), 160 samples out.
    void decode(const uint8_t frame[kFrameBytes], bool erased, int16_t pcm[kSamples]);

private:
    std::unique_ptr<imbe_vocoder> enc_;
    std::unique_ptr<imbe_vocoder> dec_;
    int16_t lastVec_[kVectors];
    UWord32 encSeed_ = 1;  // per-channel rand_gen() state (see imbe_codec.cpp)
    UWord32 decSeed_ = 1;
    bool haveLast_ = false;
    int erasedRun_ = 0;
};

}  // namespace imbe

#endif
