// Copyright (C) 2026 the RedDV Codec2 plugin contributors. LGPL-2.1-or-later.

#include "c2_codec.h"

#include <algorithm>
#include <cstring>

extern "C" {
#include "codec2.h"
}

extern "C" int __wrap_codec2_rand(void);

namespace c2 {

namespace {

// Erased-frame concealment, in milliseconds so that 20 ms and 40 ms modes
// behave alike. The last good frame is decoded again at full level for
// kRepeatMs, then faded to silence over kFadeMs, then silence follows until a
// good frame arrives.
constexpr int kRepeatMs = 60;
constexpr int kFadeMs = 80;

// libcodec2 keeps one global random generator (codec2_rand in sine.c) for the
// random phases of unvoiced speech, so every decoder would share it and one
// channel's output would depend on the others. The build links with
// -Wl,--wrap=codec2_rand, which sends the library's calls (from phase.c and
// postfilter.c) to __wrap_codec2_rand below instead. It is the same generator,
// but its state belongs to whichever channel is running, and starts at 1 as in
// a fresh c2dec process. unsigned long is kept so that the sequence matches
// libcodec2 on each platform (64-bit on Linux, 32-bit on Windows).
unsigned long gFallbackSeed = 1;
unsigned long* gSeed = &gFallbackSeed;

struct SeedScope {
    explicit SeedScope(unsigned long& seed) { gSeed = &seed; }
    ~SeedScope() { gSeed = &gFallbackSeed; }
};

}  // namespace

const std::vector<CodecInfo>& codecs() {
    static const std::vector<CodecInfo> table = {
        {"codec2-3200", CODEC2_MODE_3200, 20, 160, 8},
        {"codec2-1600", CODEC2_MODE_1600, 40, 320, 8},
    };
    return table;
}

const CodecInfo* findCodec(const char* id) {
    for (const CodecInfo& c : codecs())
        if (std::strcmp(c.id, id) == 0) return &c;
    return nullptr;
}

const char* libraryVersion() { return CODEC2_VERSION; }

const char* selfCheck() {
    for (const CodecInfo& c : codecs()) {
        CODEC2* s = codec2_create(c.mode);
        if (!s) return "libcodec2 could not create a mode this plugin needs";
        bool ok = codec2_samples_per_frame(s) == c.samples && codec2_bytes_per_frame(s) == c.frameBytes &&
                  codec2_bits_per_frame(s) == 64;
        codec2_destroy(s);
        if (!ok) return "libcodec2 frame sizes differ from the RedDV codec registry";
    }
    return "";
}

Channel::Channel(const CodecInfo& info, bool encode, bool decode)
    : info_(info), wantEnc_(encode), wantDec_(decode), last_(info.frameBytes, 0) {
    create();
}

Channel::~Channel() { destroy(); }

void Channel::create() {
    if (wantEnc_) enc_ = codec2_create(info_.mode);
    if (wantDec_) dec_ = codec2_create(info_.mode);
}

void Channel::destroy() {
    if (enc_) codec2_destroy(enc_);
    if (dec_) codec2_destroy(dec_);
    enc_ = dec_ = nullptr;
}

void Channel::reset() {
    destroy();
    create();
    std::fill(last_.begin(), last_.end(), 0);
    encSeed_ = decSeed_ = 1;
    haveLast_ = false;
    erasedMs_ = 0;
}

void Channel::encode(const int16_t* pcm, uint8_t* frame) {
    std::vector<short> in(pcm, pcm + info_.samples);  // the library takes a non-const pointer
    SeedScope scope(encSeed_);
    codec2_encode(enc_, frame, in.data());
}

void Channel::decode(const uint8_t* frame, bool erased, int16_t* pcm) {
    SeedScope scope(decSeed_);
    if (!erased) {
        std::memcpy(last_.data(), frame, info_.frameBytes);
        haveLast_ = true;
        erasedMs_ = 0;
        codec2_decode(dec_, pcm, frame);
        return;
    }

    const int startMs = erasedMs_;
    erasedMs_ += info_.frameMs;
    if (!haveLast_ || startMs >= kRepeatMs + kFadeMs) {
        std::memset(pcm, 0, info_.samples * sizeof(int16_t));
        return;
    }

    codec2_decode(dec_, pcm, last_.data());

    // Fade, sample by sample, over the part of this frame past kRepeatMs.
    const int fadeLen = kFadeMs * 8;
    for (int i = 0; i < info_.samples; ++i) {
        int pos = startMs * 8 + i - kRepeatMs * 8;  // samples into the fade
        if (pos < 0) continue;
        int remaining = fadeLen - pos;
        if (remaining < 0) remaining = 0;
        pcm[i] = (int16_t)((int32_t)pcm[i] * remaining / fadeLen);
    }
}

}  // namespace c2

extern "C" int __wrap_codec2_rand(void) {
    unsigned long& next = *c2::gSeed;
    next = next * 1103515245 + 12345;
    return (int)((unsigned)(next / 65536) % 32768);
}
