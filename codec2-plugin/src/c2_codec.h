// Codec2 codec layer for the RedDV plugin: the codec table and one codec
// channel (encoder and/or decoder) with erased-frame concealment.
// Copyright (C) 2026 the RedDV Codec2 plugin contributors. LGPL-2.1-or-later.

#ifndef REDDV_C2_CODEC_H
#define REDDV_C2_CODEC_H

#include <cstdint>
#include <vector>

struct CODEC2;

namespace c2 {

struct CodecInfo {
    const char* id;      // RedDV codec id (PLUGIN-PROTOCOL.md section 5)
    int mode;            // CODEC2_MODE_*
    int frameMs;         // 20 or 40
    int samples;         // frameMs * 8
    int frameBytes;      // bytes per codec frame
};

// The codecs this plugin offers, in HELLO_ACK order.
const std::vector<CodecInfo>& codecs();
const CodecInfo* findCodec(const char* id);

// libcodec2 version, e.g. "1.2.0".
const char* libraryVersion();

// Checks each mode's sizes against libcodec2. Returns an error text, or empty.
const char* selfCheck();

class Channel {
public:
    Channel(const CodecInfo& info, bool encode, bool decode);
    ~Channel();
    Channel(const Channel&) = delete;
    Channel& operator=(const Channel&) = delete;

    const CodecInfo& info() const { return info_; }
    bool canEncode() const { return enc_ != nullptr; }
    bool canDecode() const { return dec_ != nullptr; }

    // Clears all codec state, as at the start of a new call.
    void reset();

    // info().samples samples in, info().frameBytes bytes out.
    void encode(const int16_t* pcm, uint8_t* frame);

    // info().frameBytes bytes in (ignored when erased), info().samples samples out.
    void decode(const uint8_t* frame, bool erased, int16_t* pcm);

private:
    void create();
    void destroy();

    CodecInfo info_;
    bool wantEnc_, wantDec_;
    CODEC2* enc_ = nullptr;
    CODEC2* dec_ = nullptr;
    std::vector<uint8_t> last_;
    unsigned long encSeed_ = 1;  // per-channel codec2_rand state (see c2_codec.cpp)
    unsigned long decSeed_ = 1;
    bool haveLast_ = false;
    int erasedMs_ = 0;
};

}  // namespace c2

#endif
