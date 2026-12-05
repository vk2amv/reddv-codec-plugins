// Copyright (C) 2026 the RedDV IMBE plugin contributors. GPL-3.0-or-later.

#include "imbe_codec.h"

#include <cstring>

#include "typedef.h"  // the vocoder library's Word16 / UWord32

extern "C" Word16 __wrap__Z8rand_genv(void);

namespace imbe {

namespace {

// The vocoder library keeps one global random generator (rand_gen() in
// rand_gen.cc, used by v_synt.cc for the random phases of voiced synthesis),
// so every decoder would share it and one channel's output would depend on the
// others. The build links with -Wl,--wrap=_Z8rand_genv (the C++ name of
// rand_gen()), which sends the library's calls to __wrap__Z8rand_genv below
// instead. It is the same generator, but its state belongs to whichever
// channel is running, and starts at 1 as in a fresh process.
UWord32 gFallbackSeed = 1;
UWord32* gSeed = &gFallbackSeed;

struct SeedScope {
    explicit SeedScope(UWord32& seed) { gSeed = &seed; }
    ~SeedScope() { gSeed = &gFallbackSeed; }
};

// The decoder draws its starting phases from rand_gen() when it is constructed,
// so construction must run under the channel's own seed too.
imbe_vocoder* makeVocoder(UWord32& seed) {
    seed = 1;
    SeedScope scope(seed);
    return new imbe_vocoder();
}

// Erased-frame concealment. The first few erased frames repeat the last good
// parameters through the decoder, so the voice carries on smoothly. After that
// the repeated audio fades out, and then goes silent until a good frame comes.
constexpr int kRepeatFull = 3;   // erased frames played at full level
constexpr int kFadeFrames = 4;   // then this many frames fading to silence

}  // namespace

void pack(const int16_t vec[kVectors], uint8_t out[kFrameBytes]) {
    std::memset(out, 0, kFrameBytes);
    int bit = 0;
    for (int v = 0; v < kVectors; ++v) {
        for (int b = kVectorBits[v] - 1; b >= 0; --b, ++bit) {
            if ((vec[v] >> b) & 1) out[bit >> 3] |= (uint8_t)(0x80 >> (bit & 7));
        }
    }
}

void unpack(const uint8_t in[kFrameBytes], int16_t vec[kVectors]) {
    int bit = 0;
    for (int v = 0; v < kVectors; ++v) {
        int16_t x = 0;
        for (int b = 0; b < kVectorBits[v]; ++b, ++bit) {
            x = (int16_t)((x << 1) | ((in[bit >> 3] >> (7 - (bit & 7))) & 1));
        }
        vec[v] = x;
    }
}

Channel::Channel(bool encode, bool decode) {
    if (encode) enc_.reset(makeVocoder(encSeed_));
    if (decode) dec_.reset(makeVocoder(decSeed_));
    std::memset(lastVec_, 0, sizeof lastVec_);
}

void Channel::reset() {
    if (enc_) enc_.reset(makeVocoder(encSeed_));
    if (dec_) dec_.reset(makeVocoder(decSeed_));
    std::memset(lastVec_, 0, sizeof lastVec_);
    haveLast_ = false;
    erasedRun_ = 0;
}

void Channel::encode(const int16_t pcm[kSamples], uint8_t frame[kFrameBytes]) {
    int16_t in[kSamples];
    std::memcpy(in, pcm, sizeof in);  // the library takes a non-const pointer
    int16_t vec[kVectors];
    SeedScope scope(encSeed_);
    enc_->imbe_encode(vec, in);
    pack(vec, frame);
}

void Channel::decode(const uint8_t frame[kFrameBytes], bool erased, int16_t pcm[kSamples]) {
    SeedScope scope(decSeed_);
    if (!erased) {
        int16_t vec[kVectors];
        unpack(frame, vec);
        std::memcpy(lastVec_, vec, sizeof vec);
        haveLast_ = true;
        erasedRun_ = 0;
        dec_->imbe_decode(vec, pcm);
        return;
    }

    ++erasedRun_;
    if (!haveLast_ || erasedRun_ > kRepeatFull + kFadeFrames) {
        std::memset(pcm, 0, kSamples * sizeof(int16_t));
        return;
    }

    int16_t vec[kVectors];
    std::memcpy(vec, lastVec_, sizeof vec);
    dec_->imbe_decode(vec, pcm);

    if (erasedRun_ > kRepeatFull) {
        // Linear fade across the fade frames, sample by sample.
        const int fadeLen = kFadeFrames * kSamples;
        const int startPos = (erasedRun_ - kRepeatFull - 1) * kSamples;
        for (int i = 0; i < kSamples; ++i) {
            int remaining = fadeLen - (startPos + i);
            pcm[i] = (int16_t)((int32_t)pcm[i] * remaining / fadeLen);
        }
    }
}

}  // namespace imbe

// Same arithmetic as rand_gen() in the vocoder library's rand_gen.cc.
extern "C" Word16 __wrap__Z8rand_genv(void) {
    UWord32& seed = *imbe::gSeed;
    UWord32 hi, lo;
    lo = 16807 * (seed & 0xFFFF);
    hi = 16807 * (seed >> 16);
    lo += (Word32)(hi & 0x7FFF) << 16;
    lo += (hi >> 15);
    if (lo > 0x7FFFFFFF) lo -= 0x7FFFFFFF;
    seed = lo;
    return (Word16)lo;
}
