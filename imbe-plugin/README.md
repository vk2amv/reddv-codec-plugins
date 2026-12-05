# IMBE vocoder (G4KLX) — RedDV plugin

A RedDV vocoder plugin (protocol version 1) that gives RedDV P25 Phase 1 voice with no vocoder
hardware. It offers one codec, `imbe-p25`, in both directions, using Jonathan Naylor G4KLX's
fixed-point IMBE vocoder (<https://github.com/g4klx/imbe_vocoder>, originally by Pavel Yazev).

| | |
| --- | --- |
| Plugin id | `g4klx-imbe` |
| Codec | `imbe-p25`: 88 bits / 11 bytes per 20 ms, û0–û7 packed MSB first, no FEC |
| Channels | up to 16 at once (RedDV needs 2 for full duplex) |
| Licence | GPL-3.0-or-later |
| Platforms | Windows x64 (`reddv-imbe.exe`), Linux x86-64 (`reddv-imbe`) |

## Installing

On Windows, run `reddv-plugin-imbe-<version>-setup.exe`. It finds RedDV, installs the
plugin for every user of the PC, and adds it to *Apps & features* for uninstalling. Close RedDV
first and start it again afterwards. See `../installer/reddv-plugin.nsi` for exactly what it
does.

To install by hand instead, unpack `g4klx-imbe-<version>.zip` into the `plugins` folder of the RedDV install
(administrator rights needed), so that you have

```
C:\Program Files\RedDV\plugins\g4klx-imbe\reddv-plugin.json
C:\Program Files\RedDV\plugins\g4klx-imbe\reddv-imbe.exe
```

That makes it available to every user of the PC. To install it for yourself only, unpack it into
`%LOCALAPPDATA%\RedDV\plugins` instead; a copy there overrides the one in Program Files.
Close RedDV before replacing an existing copy, because Windows locks the running plugin.
Then start RedDV (or press *Rescan* on its Plugins tab). P25 appears as a mode once the plugin
is running.

On Debian/Ubuntu, install the package for every user of the PC:

```
sudo apt install ./reddv-plugin-imbe_<version>-1_amd64.deb
```

It puts the plugin in `/opt/reddv/plugins/g4klx-imbe`, the system-wide plugins folder beside
RedDV's own `/opt/reddv/reddv`. The program is statically linked, so the package has no
dependencies and works on any current Debian or Ubuntu release.

The Windows build is statically linked and needs only `KERNEL32.dll` and `msvcrt.dll`, so no
runtime has to be installed.

## Command-line use

Without `--reddv-plugin` the same program converts raw files, which is handy for testing:

```
reddv-imbe encode speech.raw speech.imbe    # 8 kHz s16le mono PCM -> 11-byte frames
reddv-imbe decode speech.imbe speech.raw    # 11-byte frames -> 8 kHz s16le mono PCM
reddv-imbe --version
```

## Behaviour

- **Frame format.** The 11 bytes are the 88 bits of û0–û7 (12, 12, 12, 12, 11, 11, 11 and 7
  bits), packed MSB first in vector order: the voice parameters a P25 network voice record
  carries. RedDV does the Golay/Hamming FEC and interleaving. The packing matches the G4KLX test
  data for the word "one" from the P25Gateway voice files bit for bit (`tests/test_pack.cpp`).
- **Levels.** PCM passes straight to and from the vocoder with no gain change. Voice-like
  signals come back within about ±3 dB.
- **Erased frames** (DECODE flag bit 0). The last good frame is repeated for 3 frames, faded
  to silence over the next 4, and then silence follows until a good frame arrives. An erasure
  before any good frame gives silence. An erased DECODE may send just the flag byte.
- **Threading.** The upstream library keeps some global state (overflow flags and a noise
  seed), so the plugin handles every request in order on one thread. Encode takes about 0.1–3 ms
  per frame on a desktop CPU. Even with every channel busy, that is well inside 20 ms.
- **Independent channels.** The vocoder library has one global random generator
  (`rand_gen()`), used for the random phases of voiced synthesis. Left alone, every decoder
  would share it, so one channel's audio would depend on what the others had decoded. The
  plugin is linked with `-Wl,--wrap=_Z8rand_genv`, which gives each channel's encoder and
  decoder its own copy of that generator, starting where a fresh process starts. The library
  itself is unmodified.
- **RESET** rebuilds the channel's encoder and decoder, so the output after a reset is
  identical to that of a freshly opened channel.
- **PONG** reports `channels`, `framesEncoded`, `framesDecoded`, `framesErased` and
  `avgCodecMs` (time spent in the vocoder per frame).
- **stderr** gets a start-up line, the host name and version, and the reason for exiting.
  stdout carries protocol frames only.

### Choices where the protocol leaves a gap

- `ENCODE` on a channel opened for `"decode"` only, or `DECODE` on one opened for `"encode"`
  only, is answered with `ERROR` code `unsupported_codec`. The channel stays open.
- `ENCODE` or `DECODE` on a channel that is not open is answered with `no_channel`.
- `OPEN` on channel 0 is answered with `bad_payload`.
- A malformed frame length makes the plugin exit with code 2, as §2.1 says it should.

### Tone quality

IMBE models speech as a pitch with harmonics, so a pure sine is a hard signal for it. A 600 Hz
tone at −12 dBFS scores 0.68 on the `plugin_check` measure. The pass mark is 0.6, and AMBE
hardware scores about 0.8. Higher single tones (1–2 kHz) don't survive well, because the pitch
estimator takes them for a harmonic of a lower pitch. That is how the algorithm works, not a
fault in the plugin, and speech is unaffected.

## Building

You need g++ for Linux, and MinGW-w64 (`g++-mingw-w64-x86-64-posix`) for the Windows
cross-build. The vocoder is built from `../vendor/imbe_vocoder`, an unaltered copy of G4KLX's
repository kept in this one (see `../vendor/README.md`), so nothing is downloaded.

```
make                 # both builds, assembled in dist/g4klx-imbe/
make test            # packing test + protocol checks on the Linux build
make test-windows    # protocol checks on the Windows build under wine
make zip             # dist/g4klx-imbe-<ver>.zip and dist/g4klx-imbe-<ver>-src.zip
make deb             # dist/reddv-plugin-imbe_<ver>-1_amd64.deb (Linux, needs dpkg-deb)
make installer       # dist/reddv-plugin-imbe-<ver>-setup.exe (needs makensis)
make test-installer  # install/upgrade/uninstall tests of the installer, under wine
```

`VERSION`, `VENDOR` and `SOURCE_URL` can be set on the `make` command line. They feed the
`version`, `vendor` and `source` fields of the handshake, and `SOURCE_URL` is also the
package's `Homepage`. It defaults to this repository,
<https://github.com/vk2amv/reddv-codec-plugins>. `MAINTAINER`, `DEB_REV` (the packaging
revision, default 1) and `DEB_VERSION` set the Debian package's fields.

## Tests

`tests/check_plugin.py` runs the `plugin_check` sequence from PLUGIN-PROTOCOL.md §7:

1. Handshake.
2. Encode and decode of 50 frames of a 600 Hz tone.
3. `RESET`, erased frames and `CLOSE`.
4. An unknown message type.
5. `SHUTDOWN`.

It also checks every error code, a version mismatch, 16 pipelined requests across two
channels, channel independence and `RESET`, exit on end of stdin, and exit on a bad frame
length. It drives the plugin through its manifest (`--manifest`) or directly (`--exe`). Use
`--runner wine` for the Windows build.

The `--hardware` cross-check against AMBE hardware does not apply here: the AMBE-3000 chip in
the ThumbDV and AMBEserver does not do IMBE.

## Licence

This plugin is GPL-3.0-or-later, the same as the G4KLX IMBE vocoder it contains; see `LICENSE`.
RedDV starts it as a separate program and exchanges audio with it over pipes, so RedDV's own
licence is unaffected (PLUGIN-PROTOCOL.md §9). The complete corresponding source is
`g4klx-imbe-<version>-src.zip`, published with each release, and is also available at the
`source` URL the plugin reports to RedDV.
