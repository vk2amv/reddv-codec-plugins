# RedDV open-source vocoder plugins

Vocoder plugins for [RedDV](https://reddv.harveylabs.net), the amateur radio digital voice application,
built on open-source codecs. Each plugin is a small stand-alone program that RedDV starts and
talks to over stdin/stdout, as described in [PLUGIN-PROTOCOL.md](PLUGIN-PROTOCOL.md). They
give RedDV modes that need no vocoder hardware.

| Plugin | Gives RedDV | Codecs | Based on | Licence |
| --- | --- | --- | --- | --- |
| [`imbe-plugin/`](imbe-plugin/README.md) (id `g4klx-imbe`) | P25 Phase 1 voice | `imbe-p25` | Jonathan Naylor G4KLX's [IMBE vocoder](https://github.com/g4klx/imbe_vocoder) | GPL-3.0-or-later |
| [`codec2-plugin/`](codec2-plugin/README.md) (id `codec2`) | M17 voice | `codec2-3200`, `codec2-1600` | David Rowe VK5DGR's [Codec2](https://github.com/drowe67/codec2) 1.2.0 | LGPL-2.1 |

The two plugins are separate programs with separate licences. They share one version and are
released together.

## Installing

Each plugin goes in its own folder, named after its id, inside RedDV's `plugins` folder.
RedDV picks it up when it starts.

Downloads are on the [Releases](https://github.com/vk2amv/reddv-codec-plugins/releases) page:
each release has both plugins.

**Windows.** Run the plugin's installer, `reddv-plugin-<name>-<version>-setup.exe`. It finds
RedDV, installs the plugin into RedDV's `plugins` folder for every user of the PC, and adds it
to *Apps & features* so you can uninstall it there. Close RedDV first, and start it again
afterwards. Upgrading is the same: run the newer installer. The installers aren't code-signed
yet, so Windows SmartScreen may warn about an unknown publisher; choose *More info*, then
*Run anyway*.

**Debian and Ubuntu.** Install the plugin's `.deb`, which puts it in `/opt/reddv/plugins/<id>/`
for every user:

```
sudo apt install ./reddv-plugin-imbe_<version>-1_amd64.deb
sudo apt install ./reddv-plugin-codec2_<version>-1_amd64.deb
```

The programs are statically linked, so the same package works on every current Debian and
Ubuntu release, with no dependencies.

Each plugin's README has the details: frame formats, how erased frames are handled, and test
results.

## Repository layout

| Path | Contents |
| --- | --- |
| `imbe-plugin/` | the IMBE plugin: source, tests, Makefile, Debian packaging, licence |
| `codec2-plugin/` | the Codec2 plugin: source, tests, Makefile, Debian packaging, licence |
| `installer/` | the Windows installer script (NSIS) shared by both plugins, and its test |
| `ci/`, `.github/workflows/`, `.forgejo/workflows/` | CI: what a tag releases (`ci/version.sh`), the build (`ci/build.sh`), the GitHub and Forgejo workflows |
| `vendor/` | unaltered copies of the upstream IMBE vocoder and Codec2 repositories (see [vendor/README.md](vendor/README.md)) |
| `PLUGIN-PROTOCOL.md` | RedDV's plugin protocol, version 1 (a copy of the specification in the RedDV repository) |

The upstream code is included in full rather than fetched at build time, so the plugins can be
rebuilt even if an upstream repository goes away. It is never edited. Where a plugin needs
different behaviour, it does that in its own code.

## Building

Builds run on Linux. Windows executables are cross-compiled with MinGW-w64 and statically
linked, so they need no runtime on the Windows PC. On Debian 13:

```
sudo apt install build-essential cmake g++-mingw-w64-x86-64-posix python3 zip dpkg-dev nsis
sudo apt install wine          # only for make test-windows and make test-installer
```

```
make                 # Linux and Windows builds of both plugins
make test            # protocol and codec tests of both Linux builds
make test-windows    # the same tests of both Windows builds, under wine
make zip             # each plugin's complete-source zip (and plugin-folder zip), in <plugin>/dist/
make deb             # each plugin's Debian package, in <plugin>/dist/
make installer       # each plugin's Windows installer, in <plugin>/dist/
make test-installer  # install, upgrade, in-use and uninstall tests of both installers, under wine
make clean
```

Or build one plugin with `make -C imbe-plugin ...` or `make -C codec2-plugin ...`.

The Debian packages are reproducible: the same commit gives byte-identical `.deb` files
wherever it is built. Their file times come from the last commit (`SOURCE_DATE_EPOCH`).

## Versions and releases

Both plugins share one version, kept in the `VERSION` file (currently 1.0.0), and are released
together: each GitHub Release holds both plugins' Windows installers, both `.deb` packages, both
complete-source zips and one `SHA256SUMS`. The release notes say which upstream codec versions
the release was built from (from `vendor/README.md`).

| Plugin | Package | Windows installer |
| --- | --- | --- |
| IMBE | `reddv-plugin-imbe_<version>-1_amd64.deb` | `reddv-plugin-imbe-<version>-setup.exe` |
| Codec2 | `reddv-plugin-codec2_<version>-1_amd64.deb` | `reddv-plugin-codec2-<version>-setup.exe` |

The version is the plugins' own, independent of the upstream codecs (G4KLX's IMBE vocoder has no
releases). There are two kinds of tag:

| Tag | Debian version | What it does |
| --- | --- | --- |
| `v1.0.1` | `1.0.1-1` | a release: the APT repository's production channel, a Forgejo release and the GitHub Release |
| `v1.0.1-staging` (then `-staging2`, ...) | `1.0.1~staging-1` | a test build: the APT repository's staging channel and a Forgejo pre-release only |

A test build's version sorts below the release, so installing `1.0.1-1` upgrades it.

To make a release:

1. Set the new version in `VERSION` and commit to `master`.
2. Optionally tag `v1.0.1-staging` first and test what it published.
3. Tag the release, `git tag v1.0.1`, and push it: `git push origin v1.0.1`.

A tag that doesn't match `VERSION` fails the build, as does any other kind of tag. Tag only
commits on `master`.

Development happens on a private Forgejo. Its `master` branch and the tags are mirrored to
this GitHub repository. Both build from the same script (`ci/build.sh`) in the same Debian 13
image, and neither runs anything for ordinary pushes:

- **Forgejo** (`.forgejo/workflows/packages.yml`) builds and tests everything, including the
  Windows installers under Wine. It publishes the `.deb` files to the staging channel of the
  [Harvey Labs APT repository](https://packages.harveylabs.net) and test-installs them from
  there on every supported Debian and Ubuntu release. For a release it then promotes those
  exact files to the production channel. It also creates a Forgejo release with the same files
  as the GitHub one.
- **GitHub** (`.github/workflows/build.yml`) builds a release tag, tests it on Linux and
  natively on Windows (including the installers), and publishes the GitHub Release. It ignores
  `-staging` tags. To test a branch there without releasing, start the *Build* workflow by hand
  (Actions → Build → Run workflow).

The builds are reproducible, so both produce byte-identical `.deb` files from the same tag.

## Licences

Each plugin is licensed separately, the same as the codec it contains. See its `LICENSE` file:

- the IMBE plugin (`imbe-plugin/`) is GPL-3.0-or-later;
- the Codec2 plugin (`codec2-plugin/`) is LGPL-2.1. Its own code is LGPL-2.1-or-later, and
  libcodec2 is LGPL-2.1.

The vendored upstream code in `vendor/` keeps its own licence files. Everything else in this
repository (the build and CI scripts, the installer script, the top-level Makefile and
documentation) is under the MIT licence in [`LICENSE`](LICENSE); those files carry an
`SPDX-License-Identifier: MIT` line. The MIT licence does not apply to the plugins themselves.

Each release includes a complete-source zip for each plugin, with the upstream code it was built
from. RedDV runs a plugin as a separate program and exchanges audio with it over pipes, so a
plugin's licence does not extend to RedDV (PLUGIN-PROTOCOL.md §9).

## Status

- Both plugins work with RedDV and pass their test suites on Linux, and on Windows under Wine.
- The Windows installers follow RedDV's plugin-installer rules and pass their install, upgrade,
  in-use and uninstall tests.
- Planned: code signing of the Windows files. Until then, Windows warns that the files come
  from an unknown publisher.
