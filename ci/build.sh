#!/bin/bash
# build.sh: builds, tests and packages plugins for CI, in the Debian 13 build container.
#
# Usage: ci/build.sh PLUGIN_DIR...            e.g. ci/build.sh imbe-plugin codec2-plugin
#   VERSION=1.1.0-rc1 DEB_VERSION=1.1.0~rc1-1 ci/build.sh codec2-plugin   (a release)
#
# For each plugin: runs the Linux tests, then builds the Debian package, the Windows zip,
# the complete-source zip and the Windows installer. Results:
#   out/release/<plugin>/   the files to publish, plus SHA256SUMS
#   out/windows-test/       the Windows executables, installers and Codec2 reference tools,
#                           laid out as in the repository, for the tests on a Windows runner
#
# Needs: build-essential cmake g++-mingw-w64-x86-64-posix python3 zip dpkg-dev nsis git

set -euo pipefail
cd "$(dirname "$0")/.."
[ $# -gt 0 ] || { sed -n '2,13s/^# \{0,1\}//p' "$0"; exit 2; }

# The workflow passes empty values for non-release builds. An empty VERSION in the environment
# would override the Makefiles' "VERSION ?= ..." defaults, so drop empty ones.
[ -n "${VERSION:-}" ] || unset VERSION
[ -n "${DEB_VERSION:-}" ] || unset DEB_VERSION
vars=()
[ -n "${VERSION:-}" ] && vars+=("VERSION=$VERSION")
[ -n "${DEB_VERSION:-}" ] && vars+=("DEB_VERSION=$DEB_VERSION")

rm -rf out
for p in "$@"; do
    rm -rf "${p:?}/dist"   # only this build's files get published
    echo "::group::$p: build and test (Linux)"
    make -C "$p" test "${vars[@]}"
    echo "::endgroup::"

    echo "::group::$p: packages"
    make -C "$p" deb zip installer "${vars[@]}"
    echo "::endgroup::"

    mkdir -p "out/release/$p"
    cp "$p"/dist/*.deb "$p"/dist/*.zip "$p"/dist/*-setup.exe "out/release/$p/"
    (cd "out/release/$p" && sha256sum -- * > SHA256SUMS && cat SHA256SUMS)

    mkdir -p "out/windows-test/$p/build/windows" "out/windows-test/$p/dist"
    cp "$p"/build/windows/*.exe "out/windows-test/$p/build/windows/"
    cp "$p"/dist/*-setup.exe "out/windows-test/$p/dist/"
    if [ "$p" = codec2-plugin ]; then
        cmake --build codec2-plugin/build/codec2-windows --target c2enc c2dec -j >/dev/null
        mkdir -p out/windows-test/codec2-plugin/build/codec2-windows/src
        cp codec2-plugin/build/codec2-windows/src/c2enc.exe codec2-plugin/build/codec2-windows/src/c2dec.exe \
           out/windows-test/codec2-plugin/build/codec2-windows/src/
    fi
done
