# Codec2 (David Rowe) — RedDV plugin

A RedDV vocoder plugin (protocol version 1) offering the two Codec2 modes in RedDV's codec
registry. It uses David Rowe VK5DGR's libcodec2 (<https://github.com/drowe67/codec2>, release
1.2.0).

| | |
| --- | --- |
| Plugin id | `codec2` |
| Codecs | `codec2-3200`: 64 bits / 8 bytes per 20 ms (M17 voice) |
| | `codec2-1600`: 64 bits / 8 bytes per 40 ms (`frameMs` 40, 320 PCM samples) |
| Channels | up to 16 at once |
| Licence | LGPL-2.1 (the plugin's own code is LGPL-2.1-or-later; libcodec2 is LGPL-2.1) |
| Platforms | Windows x64 (`reddv-codec2.exe`), Linux x86-64 (`reddv-codec2`) |

**Status in RedDV:** RedDV is adding M17, which carries `codec2-3200` voice (two frames per
40 ms M17 stream frame) or `codec2-1600` voice plus data. This plugin supplies the codec for it.
PLUGIN-PROTOCOL.md §5 still lists both ids as *reserved for future modes*.

## Installing

On Windows, run `reddv-plugin-codec2-<version>-setup.exe`. It finds RedDV, installs the
plugin for every user of the PC, and adds it to *Apps & features* for uninstalling. Close RedDV
first and start it again afterwards. See `../installer/reddv-plugin.nsi` for exactly what it
does.

To install by hand instead, unpack `codec2-<version>.zip` into the `plugins` folder of the RedDV install
(administrator rights needed), so that you have

```
C:\Program Files\RedDV\plugins\codec2\reddv-plugin.json
C:\Program Files\RedDV\plugins\codec2\reddv-codec2.exe
```

That makes it available to every user of the PC. To install it for yourself only, unpack it into
`%LOCALAPPDATA%\RedDV\plugins` instead; a copy there overrides the one in Program Files.
Close RedDV before replacing an existing copy, because Windows locks the running plugin.
Then start RedDV (or press *Rescan* on its Plugins tab). The Windows build is statically
linked and needs only `KERNEL32.dll` and `msvcrt.dll`.

On Debian/Ubuntu, install the package for every user of the PC:

```
sudo apt install ./reddv-plugin-codec2_<version>-1_amd64.deb
```

It puts the plugin in `/opt/reddv/plugins/codec2`, the system-wide plugins folder beside
RedDV's own `/opt/reddv/reddv`. A copy of the same id in a user's own plugins folder (in their
RedDV data folder) overrides it for that user. The program is statically linked, so the package
has no dependencies and works on any current Debian or Ubuntu release.

## Command-line use

Without `--reddv-plugin` the same program converts raw files:

```
reddv-codec2 encode 3200 speech.raw speech.c2   # 8 kHz s16le mono PCM -> 8-byte frames
reddv-codec2 decode 1600 speech.c2 speech.raw   # frames -> 8 kHz s16le mono PCM
reddv-codec2 --version
```

The frames are bare, without the 7-byte header that Codec2's own `c2enc` writes.

## Behaviour

- **Frame format.** The frames are exactly the bytes `codec2_encode` produces for the mode,
  which M17 carries as-is. The plugin's encoder output is bit-identical to `c2enc`, and its
  decoder output is sample-identical to `c2dec` built for the same platform. The tests check
  this on Codec2's own speech samples.
- **Levels.** PCM passes straight through with no gain change. Speech keeps its level to within
  1 dB.
- **Erased frames** (DECODE flag bit 0). The last good frame is repeated for 60 ms, faded to
  silence over the next 80 ms, and then silence follows until a good frame arrives. These are
  counted in milliseconds, so both modes behave alike. An erasure before any good frame gives
  silence. An erased DECODE may send just the flag byte.
- **Independent channels.** libcodec2 has one global random generator (`codec2_rand`), used for
  the phases of unvoiced sound. Left alone, every decoder would share it, so one channel's
  audio would depend on what the others had decoded, and `RESET` wouldn't give a fresh decoder.
  The plugin is linked with `-Wl,--wrap=codec2_rand`, which gives each channel's encoder and
  decoder its own copy of that generator, starting where a fresh `c2dec` starts. libcodec2
  itself is unmodified.
- **Threading.** Requests are handled in order on one thread. A frame takes well under 1 ms.
- **HELLO_ACK** also carries `codec2Version` (the libcodec2 version). If the library's frame
  sizes ever stopped matching the registry, the plugin would offer no codecs and send a `LOG`
  error saying why, rather than produce frames RedDV can't use.
- **PONG** reports `channels`, `framesEncoded`, `framesDecoded`, `framesErased` and
  `avgCodecMs`.
- The same gap-filling choices as the IMBE plugin:
  - `ENCODE` on a decode-only channel, or `DECODE` on an encode-only one, gets
    `unsupported_codec`.
  - `ENCODE` or `DECODE` on a channel that isn't open gets `no_channel`.
  - `OPEN` on channel 0 gets `bad_payload`.

### The 600 Hz tone check

Codec2 returns the 600 Hz test tone as a clean tone: about 90% of the power lands in 550–650 Hz.
But it comes back at about **614 Hz**, not 600 Hz, because Codec2 quantises pitch coarsely.
`plugin_check`'s measure takes the power at exactly 600 Hz over 40 ms, so a 14 Hz offset costs
it about two-thirds of the power. The result is about 0.29 for 3200 and 0.28 for 1600, against
the 0.6 pass mark. Codec2's own `c2enc`/`c2dec` score the same, so this comes from the codec,
not the plugin. Expect RedDV's `plugin_check` to report a tone-quality failure for these two
codecs until the check measures a band, such as 550–650 Hz, rather than the exact frequency.
`tests/check_plugin.py` reports both numbers. It passes on the band share (> 0.6) and on the
tone coming back within 25 Hz of 600 Hz.

## Building

You need g++, CMake, and MinGW-w64 (`g++-mingw-w64-x86-64-posix`) for the Windows cross-build.
libcodec2 is built from `../vendor/codec2`, an unaltered copy of Codec2 release 1.2.0 kept in
this repository (see `../vendor/README.md`), so nothing is downloaded.

```
make                 # libcodec2 + both builds, assembled in dist/codec2/
make test            # protocol checks + bit-exact comparison with c2enc/c2dec (Linux)
make test-windows    # the same for the Windows build, under wine
make zip             # dist/codec2-<ver>.zip and dist/codec2-<ver>-src.zip
make deb             # dist/reddv-plugin-codec2_<ver>-1_amd64.deb (Linux, needs dpkg-deb)
make installer       # dist/reddv-plugin-codec2-<ver>-setup.exe (needs makensis)
make test-installer  # install/upgrade/uninstall tests of the installer, under wine
```

`VERSION`, `VENDOR` and `SOURCE_URL` can be set on the `make` command line. They feed the
`version`, `vendor` and `source` fields of the handshake, and `SOURCE_URL` is also the
package's `Homepage`. It defaults to this repository,
<https://github.com/vk2amv/reddv-codec-plugins>. `MAINTAINER`, `DEB_REV` (the packaging
revision, default 1) and `DEB_VERSION` set the Debian package's fields.

## Licence

libcodec2 is LGPL-2.1 and is linked statically, so the plugin as distributed is under LGPL-2.1;
see `LICENSE`. To meet LGPL-2.1 §6, every release ships with `codec2-<version>-src.zip`. It holds
the complete source of the plugin and of libcodec2, plus the build files, so anyone can change
libcodec2 and relink the plugin. RedDV starts the plugin as a separate program and exchanges audio
with it over pipes, so RedDV's own licence is unaffected.
