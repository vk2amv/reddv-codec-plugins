// reddv-codec2: RedDV vocoder plugin (protocol version 1) offering Codec2
// 3200 ("codec2-3200", M17 voice) and 1600 ("codec2-1600") using David Rowe's
// libcodec2.
//
// This library is free software; you can redistribute it and/or modify it
// under the terms of the GNU Lesser General Public License as published by the
// Free Software Foundation; either version 2.1 of the License, or (at your
// option) any later version. See LICENSE.

#include <cerrno>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <memory>
#include <string>
#include <vector>

#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#else
#include <csignal>
#endif

#include "c2_codec.h"
#include "json.h"

#ifndef PLUGIN_VERSION
#define PLUGIN_VERSION "1.0.0"
#endif
#ifndef PLUGIN_VENDOR
#define PLUGIN_VENDOR "VK2AMV"
#endif
#ifndef PLUGIN_SOURCE
#define PLUGIN_SOURCE "https://github.com/drowe67/codec2"
#endif

namespace {

constexpr const char* kPluginName = "Codec2 (David Rowe)";
constexpr int kProtocol = 1;
constexpr int kMaxChannels = 16;
constexpr uint32_t kMaxLength = 8 + 65536;
constexpr uint32_t kHeaderAfterLength = 8;

enum MsgType : uint8_t {
    HELLO = 0x01, HELLO_ACK = 0x81,
    OPEN = 0x02, OPENED = 0x82,
    CLOSE = 0x03, CLOSED = 0x83,
    RESET = 0x04, RESET_DONE = 0x84,
    ENCODE = 0x10, ENCODED = 0x90,
    DECODE = 0x11, DECODED = 0x91,
    PING = 0x20, PONG = 0xA0,
    SHUTDOWN = 0x0F,
    LOG = 0x30,
    ERROR_MSG = 0x7F,
};

void le32(uint8_t* p, uint32_t v) {
    p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); p[2] = (uint8_t)(v >> 16); p[3] = (uint8_t)(v >> 24);
}
uint32_t rd32(const uint8_t* p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}
uint16_t rd16(const uint8_t* p) { return (uint16_t)(p[0] | (p[1] << 8)); }

// Reads exactly n bytes. Returns false on end of file or error.
bool readAll(uint8_t* buf, size_t n) {
    size_t got = 0;
    while (got < n) {
        size_t r = fread(buf + got, 1, n - got, stdin);
        if (r == 0) return false;
        got += r;
    }
    return true;
}

[[noreturn]] void quit(int code) {
    fflush(stdout);
    fflush(stderr);
    exit(code);
}

void send(uint8_t type, uint16_t channel, uint32_t seq, const void* payload, size_t len) {
    uint8_t hdr[12];
    le32(hdr, (uint32_t)(kHeaderAfterLength + len));
    hdr[4] = type;
    hdr[5] = 0;
    hdr[6] = (uint8_t)channel;
    hdr[7] = (uint8_t)(channel >> 8);
    le32(hdr + 8, seq);
    if (fwrite(hdr, 1, sizeof hdr, stdout) != sizeof hdr ||
        (len && fwrite(payload, 1, len, stdout) != len) || fflush(stdout) != 0) {
        fprintf(stderr, "reddv-codec2: write to host failed, exiting\n");
        quit(0);
    }
}

void sendJson(uint8_t type, uint16_t channel, uint32_t seq, const std::string& text) {
    send(type, channel, seq, text.data(), text.size());
}

void sendError(uint16_t channel, uint32_t seq, const char* code, const std::string& message) {
    sendJson(ERROR_MSG, channel, seq,
             std::string("{\"code\":") + json::quote(code) + ",\"message\":" + json::quote(message) + "}");
}

void sendLog(const char* level, const std::string& message) {
    sendJson(LOG, 0, 0, std::string("{\"level\":") + json::quote(level) + ",\"message\":" + json::quote(message) + "}");
}

bool parseJson(const std::vector<uint8_t>& payload, json::Value& out) {
    json::Parser p((const char*)payload.data(), payload.size());
    return p.parse(out) && out.type == json::Value::Object;
}

struct Stats {
    uint64_t framesEncoded = 0;
    uint64_t framesDecoded = 0;
    uint64_t framesErased = 0;
    double busySeconds = 0.0;
};

class Plugin {
public:
    explicit Plugin(std::string selfCheckError) : selfCheckError_(std::move(selfCheckError)) {}

    // Handles one message. Returns false when the plugin should exit.
    bool handle(uint8_t type, uint16_t channel, uint32_t seq, const std::vector<uint8_t>& payload) {
        switch (type) {
        case HELLO: hello(channel, seq, payload); break;
        case OPEN: open(channel, seq, payload); break;
        case CLOSE: close(channel, seq); break;
        case RESET: reset(channel, seq); break;
        case ENCODE: encode(channel, seq, payload); break;
        case DECODE: decode(channel, seq, payload); break;
        case PING: ping(channel, seq); break;
        case SHUTDOWN: return false;
        default: {
            char msg[64];
            snprintf(msg, sizeof msg, "unknown message type 0x%02X", type);
            sendError(channel, seq, "unsupported", msg);
        }
        }
        return true;
    }

private:
    std::map<uint16_t, std::unique_ptr<c2::Channel>> channels_;
    Stats stats_;
    std::string selfCheckError_;

    void hello(uint16_t channel, uint32_t seq, const std::vector<uint8_t>& payload) {
        json::Value v;
        if (!parseJson(payload, v)) {
            sendError(channel, seq, "bad_payload", "HELLO payload is not a JSON object");
            return;
        }
        int lo, hi;
        const json::Value* range = v.get("protocol");
        if (range && range->type == json::Value::Array && range->arr.size() == 2 &&
            range->arr[0].type == json::Value::Number && range->arr[1].type == json::Value::Number) {
            lo = (int)range->arr[0].n;
            hi = (int)range->arr[1].n;
        } else if (range && range->type == json::Value::Number) {
            lo = hi = (int)range->n;
        } else {
            sendError(channel, seq, "bad_payload", "HELLO has no protocol range");
            return;
        }
        if (kProtocol < lo || kProtocol > hi) {
            sendError(channel, seq, "version",
                      "this plugin speaks protocol 1 only; host offered " + std::to_string(lo) + "-" +
                          std::to_string(hi));
            return;
        }
        if (const json::Value* host = v.get("host"); host && host->type == json::Value::String) {
            const json::Value* hv = v.get("hostVersion");
            fprintf(stderr, "reddv-codec2: connected to %s %s\n", host->s.c_str(),
                    hv && hv->type == json::Value::String ? hv->s.c_str() : "");
        }
        // A library whose frame sizes don't match the registry would produce
        // frames RedDV can't use, so offer nothing and say why.
        std::string list;
        if (selfCheckError_.empty()) {
            for (const c2::CodecInfo& c : c2::codecs()) {
                if (!list.empty()) list += ",";
                list += std::string("{\"id\":") + json::quote(c.id) + ",\"encode\":true,\"decode\":true}";
            }
        }
        std::string ack = "{\"protocol\":1,\"name\":" + json::quote(kPluginName) +
                          ",\"version\":" + json::quote(PLUGIN_VERSION) +
                          ",\"vendor\":" + json::quote(PLUGIN_VENDOR) +
                          ",\"license\":\"LGPL-2.1-only\",\"source\":" + json::quote(PLUGIN_SOURCE) +
                          ",\"maxChannels\":" + std::to_string(kMaxChannels) +
                          ",\"codec2Version\":" + json::quote(c2::libraryVersion()) +
                          ",\"codecs\":[" + list + "]}";
        sendJson(HELLO_ACK, channel, seq, ack);
        if (!selfCheckError_.empty()) sendLog("error", selfCheckError_);
    }

    void open(uint16_t channel, uint32_t seq, const std::vector<uint8_t>& payload) {
        json::Value v;
        if (!parseJson(payload, v)) {
            sendError(channel, seq, "bad_payload", "OPEN payload is not a JSON object");
            return;
        }
        if (channel == 0) {
            sendError(channel, seq, "bad_payload", "OPEN on channel 0; channels are 1-65535");
            return;
        }
        const json::Value* codec = v.get("codec");
        const json::Value* dir = v.get("direction");
        if (!codec || codec->type != json::Value::String || !dir || dir->type != json::Value::String) {
            sendError(channel, seq, "bad_payload", "OPEN needs string fields codec and direction");
            return;
        }
        const c2::CodecInfo* info = selfCheckError_.empty() ? c2::findCodec(codec->s.c_str()) : nullptr;
        if (!info) {
            sendError(channel, seq, "unsupported_codec", "this plugin does not offer " + codec->s);
            return;
        }
        bool enc = dir->s == "encode" || dir->s == "both";
        bool dec = dir->s == "decode" || dir->s == "both";
        if (!enc && !dec) {
            sendError(channel, seq, "unsupported_codec", "unknown direction " + dir->s);
            return;
        }
        // Re-opening an open channel replaces it and so does not use another slot.
        if (!channels_.count(channel) && channels_.size() >= (size_t)kMaxChannels) {
            sendError(channel, seq, "no_channels",
                      "all " + std::to_string(kMaxChannels) + " channels are in use");
            return;
        }
        channels_[channel].reset(new c2::Channel(*info, enc, dec));
        sendJson(OPENED, channel, seq,
                 std::string("{\"codec\":") + json::quote(info->id) + ",\"frameBytes\":" +
                     std::to_string(info->frameBytes) + ",\"frameMs\":" + std::to_string(info->frameMs) + "}");
    }

    c2::Channel* find(uint16_t channel, uint32_t seq) {
        auto it = channels_.find(channel);
        if (it == channels_.end()) {
            sendError(channel, seq, "no_channel", "channel " + std::to_string(channel) + " is not open");
            return nullptr;
        }
        return it->second.get();
    }

    void close(uint16_t channel, uint32_t seq) {
        if (!find(channel, seq)) return;
        channels_.erase(channel);
        send(CLOSED, channel, seq, nullptr, 0);
    }

    void reset(uint16_t channel, uint32_t seq) {
        c2::Channel* ch = find(channel, seq);
        if (!ch) return;
        ch->reset();
        send(RESET_DONE, channel, seq, nullptr, 0);
    }

    void encode(uint16_t channel, uint32_t seq, const std::vector<uint8_t>& payload) {
        c2::Channel* ch = find(channel, seq);
        if (!ch) return;
        const c2::CodecInfo& info = ch->info();
        if (!ch->canEncode()) {
            sendError(channel, seq, "unsupported_codec",
                      "channel " + std::to_string(channel) + " was opened for decode only");
            return;
        }
        if (payload.size() != (size_t)info.samples * 2) {
            sendError(channel, seq, "bad_payload",
                      std::string("ENCODE for ") + info.id + " needs " + std::to_string(info.samples * 2) +
                          " bytes of PCM, got " + std::to_string(payload.size()));
            return;
        }
        std::vector<int16_t> pcm(info.samples);
        for (int i = 0; i < info.samples; ++i) pcm[i] = (int16_t)rd16(&payload[2 * i]);
        std::vector<uint8_t> frame(info.frameBytes);
        auto t0 = std::chrono::steady_clock::now();
        ch->encode(pcm.data(), frame.data());
        stats_.busySeconds += std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
        ++stats_.framesEncoded;
        send(ENCODED, channel, seq, frame.data(), frame.size());
    }

    void decode(uint16_t channel, uint32_t seq, const std::vector<uint8_t>& payload) {
        c2::Channel* ch = find(channel, seq);
        if (!ch) return;
        const c2::CodecInfo& info = ch->info();
        if (!ch->canDecode()) {
            sendError(channel, seq, "unsupported_codec",
                      "channel " + std::to_string(channel) + " was opened for encode only");
            return;
        }
        bool erased = !payload.empty() && (payload[0] & 0x01);
        // An erased frame's bytes are ignored, so accept it with or without them.
        if (payload.size() != 1 + (size_t)info.frameBytes && !(erased && payload.size() == 1)) {
            sendError(channel, seq, "bad_payload",
                      std::string("DECODE for ") + info.id + " needs " + std::to_string(1 + info.frameBytes) +
                          " bytes (flags + frame), got " + std::to_string(payload.size()));
            return;
        }
        std::vector<uint8_t> frame(info.frameBytes, 0);
        if (payload.size() > 1) std::memcpy(frame.data(), &payload[1], info.frameBytes);
        std::vector<int16_t> pcm(info.samples);
        auto t0 = std::chrono::steady_clock::now();
        ch->decode(frame.data(), erased, pcm.data());
        stats_.busySeconds += std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
        ++stats_.framesDecoded;
        if (erased) ++stats_.framesErased;
        std::vector<uint8_t> out(info.samples * 2);
        for (int i = 0; i < info.samples; ++i) {
            out[2 * i] = (uint8_t)pcm[i];
            out[2 * i + 1] = (uint8_t)((uint16_t)pcm[i] >> 8);
        }
        send(DECODED, channel, seq, out.data(), out.size());
    }

    void ping(uint16_t channel, uint32_t seq) {
        uint64_t frames = stats_.framesEncoded + stats_.framesDecoded;
        char avg[32];
        snprintf(avg, sizeof avg, "%.3f", frames ? stats_.busySeconds * 1000.0 / (double)frames : 0.0);
        sendJson(PONG, channel, seq,
                 "{\"channels\":" + std::to_string(channels_.size()) +
                     ",\"framesEncoded\":" + std::to_string(stats_.framesEncoded) +
                     ",\"framesDecoded\":" + std::to_string(stats_.framesDecoded) +
                     ",\"framesErased\":" + std::to_string(stats_.framesErased) +
                     ",\"avgCodecMs\":" + avg + "}");
    }
};

int runPlugin() {
#ifdef _WIN32
    _setmode(_fileno(stdin), _O_BINARY);
    _setmode(_fileno(stdout), _O_BINARY);
#else
    signal(SIGPIPE, SIG_IGN);  // a vanished host shows up as a write error instead
#endif
    static char outbuf[1 << 17];
    setvbuf(stdout, outbuf, _IOFBF, sizeof outbuf);

    std::string check = c2::selfCheck();
    fprintf(stderr, "reddv-codec2 %s (libcodec2 %s): started, protocol %d\n", PLUGIN_VERSION,
            c2::libraryVersion(), kProtocol);
    if (!check.empty()) fprintf(stderr, "reddv-codec2: %s\n", check.c_str());

    Plugin plugin(check);
    std::vector<uint8_t> payload;
    for (;;) {
        uint8_t lenBuf[4];
        if (!readAll(lenBuf, 4)) break;  // end of stdin: exit promptly
        uint32_t len = rd32(lenBuf);
        if (len < kHeaderAfterLength || len > kMaxLength) {
            fprintf(stderr, "reddv-codec2: bad frame length %u, exiting\n", len);
            quit(2);
        }
        uint8_t hdr[8];
        if (!readAll(hdr, 8)) break;
        payload.resize(len - kHeaderAfterLength);
        if (!payload.empty() && !readAll(payload.data(), payload.size())) break;
        uint8_t type = hdr[0];
        uint16_t channel = rd16(hdr + 2);
        uint32_t seq = rd32(hdr + 4);
        if (!plugin.handle(type, channel, seq, payload)) {
            fprintf(stderr, "reddv-codec2: shutdown requested\n");
            break;
        }
    }
    quit(0);
}

// Command-line use without --reddv-plugin: convert raw files.
int runCli(int argc, char** argv) {
    auto usage = [&]() {
        fprintf(stderr,
                "reddv-codec2 %s - Codec2 vocoder plugin for RedDV (libcodec2 %s)\n"
                "\n"
                "  reddv-codec2 --reddv-plugin                 run as a RedDV plugin (stdin/stdout)\n"
                "  reddv-codec2 encode MODE IN.raw OUT.c2      8 kHz s16le mono PCM -> Codec2 frames\n"
                "  reddv-codec2 decode MODE IN.c2 OUT.raw      Codec2 frames -> 8 kHz s16le mono PCM\n"
                "  reddv-codec2 --version\n"
                "\n"
                "  MODE is 3200 or 1600 (or codec2-3200 / codec2-1600).\n",
                PLUGIN_VERSION, c2::libraryVersion());
        return 1;
    };
    if (argc == 2 && (std::string(argv[1]) == "--version" || std::string(argv[1]) == "-v")) {
        printf("reddv-codec2 %s (libcodec2 %s)\n", PLUGIN_VERSION, c2::libraryVersion());
        return 0;
    }
    if (argc != 5) return usage();
    std::string mode = argv[1];
    if (mode != "encode" && mode != "decode") return usage();
    std::string id = argv[2];
    if (id.rfind("codec2-", 0) != 0) id = "codec2-" + id;
    const c2::CodecInfo* info = c2::findCodec(id.c_str());
    if (!info) return usage();

    FILE* in = fopen(argv[3], "rb");
    if (!in) { fprintf(stderr, "cannot open %s: %s\n", argv[3], strerror(errno)); return 1; }
    FILE* out = fopen(argv[4], "wb");
    if (!out) { fprintf(stderr, "cannot create %s: %s\n", argv[4], strerror(errno)); fclose(in); return 1; }

    c2::Channel ch(*info, mode == "encode", mode == "decode");
    std::vector<uint8_t> pcmBytes(info->samples * 2);
    std::vector<int16_t> pcm(info->samples);
    std::vector<uint8_t> frame(info->frameBytes);
    long frames = 0;
    if (mode == "encode") {
        size_t got;
        while ((got = fread(pcmBytes.data(), 1, pcmBytes.size(), in)) > 0) {
            if (got < pcmBytes.size()) std::memset(pcmBytes.data() + got, 0, pcmBytes.size() - got);
            for (int i = 0; i < info->samples; ++i) pcm[i] = (int16_t)rd16(&pcmBytes[2 * i]);
            ch.encode(pcm.data(), frame.data());
            fwrite(frame.data(), 1, frame.size(), out);
            ++frames;
        }
    } else {
        while (fread(frame.data(), 1, frame.size(), in) == frame.size()) {
            ch.decode(frame.data(), false, pcm.data());
            for (int i = 0; i < info->samples; ++i) {
                pcmBytes[2 * i] = (uint8_t)pcm[i];
                pcmBytes[2 * i + 1] = (uint8_t)((uint16_t)pcm[i] >> 8);
            }
            fwrite(pcmBytes.data(), 1, pcmBytes.size(), out);
            ++frames;
        }
    }
    fclose(in);
    fclose(out);
    fprintf(stderr, "%s %s: %ld frames\n", mode.c_str(), info->id, frames);
    return 0;
}

}  // namespace

int main(int argc, char** argv) {
    for (int i = 1; i < argc; ++i)
        if (std::string(argv[i]) == "--reddv-plugin") return runPlugin();
    return runCli(argc, argv);
}
