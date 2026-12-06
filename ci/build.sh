#!/bin/bash
# SPDX-License-Identifier: MIT
# build.sh: builds, tests and packages both plugins for CI, in the Debian 13 build container.
#
# Usage: ci/build.sh                                        (version from the VERSION file)
#        VERSION=1.0.1-staging DEB_VERSION=1.0.1~staging-1 ci/build.sh   (a tag; see ci/version.sh)
#
# For each plugin: runs the Linux tests, then builds the Debian package, the Windows installer
# and the complete-source zip. Results:
#   out/release/           every file to publish, for both plugins, plus one SHA256SUMS
#   out/release-notes.md   the release text (ci/release-notes.sh)
#   out/windows-test/      the Windows executables, installers and Codec2 reference tools,
#                          laid out as in the repository, for the tests on a Windows runner
#
# Needs: build-essential cmake g++-mingw-w64-x86-64-posix python3 zip dpkg-dev nsis git

set -euo pipefail
cd "$(dirname "$0")/.."
PLUGINS="imbe-plugin codec2-plugin"

# The workflow passes empty values for non-release builds. An empty VERSION in the environment
# would override the Makefiles' default (the VERSION file), so drop empty ones.
[ -n "${VERSION:-}" ] || unset VERSION
[ -n "${DEB_VERSION:-}" ] || unset DEB_VERSION
vars=()
[ -n "${VERSION:-}" ] && vars+=("VERSION=$VERSION")
[ -n "${DEB_VERSION:-}" ] && vars+=("DEB_VERSION=$DEB_VERSION")

rm -rf out
mkdir -p out/release
for p in $PLUGINS; do
    rm -rf "${p:?}/dist"   # only this build's files get published
    echo "::group::$p: build and test (Linux)"
    make -C "$p" test "${vars[@]}"
    echo "::endgroup::"

    echo "::group::$p: packages"
    make -C "$p" deb zip installer "${vars[@]}"
    echo "::endgroup::"

    cp "$p"/dist/*.deb "$p"/dist/*-setup.exe "$p"/dist/*-src.zip out/release/

    mkdir -p "out/windows-test/$p/build/windows" "out/windows-test/$p/dist"
    cp "$p"/build/windows/*.exe "out/windows-test/$p/build/windows/"
    cp "$p"/dist/*-setup.exe "out/windows-test/$p/dist/"
done

cmake --build codec2-plugin/build/codec2-windows --target c2enc c2dec -j >/dev/null
mkdir -p out/windows-test/codec2-plugin/build/codec2-windows/src
cp codec2-plugin/build/codec2-windows/src/c2enc.exe codec2-plugin/build/codec2-windows/src/c2dec.exe \
   out/windows-test/codec2-plugin/build/codec2-windows/src/

(cd out/release && sha256sum -- * > SHA256SUMS && cat SHA256SUMS)
ci/release-notes.sh "${VERSION:-$(tr -d '[:space:]' < VERSION)}" > out/release-notes.md
