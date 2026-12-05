#!/bin/bash
# version.sh: what to build and which versions to use, from a git ref.
#
# Usage: ci/version.sh REF      e.g. refs/tags/codec2-v1.0.0, refs/heads/master
#
# Prints key=value lines (for $GITHUB_OUTPUT or eval):
#   plugins      plugin folders to build, space-separated
#   release      true for a release or pre-release tag, else false
#   tag          the tag (releases only)
#   version      plugin version, e.g. 1.0.0 or 1.1.0-rc1 (releases only; else the Makefile's)
#   deb_version  Debian version, e.g. 1.0.0-1 or 1.1.0~rc1-1 (releases only)
#   prerelease   true for X.Y.Z-<pre> tags
#
# Tags: imbe-vX.Y.Z[-pre] releases the IMBE plugin, codec2-vX.Y.Z[-pre] the Codec2 plugin.
# Debian versions follow the Harvey Labs APT rules: X.Y.Z-1, pre-releases X.Y.Z~pre-1.
# A release tag's X.Y.Z must equal the plugin Makefile's VERSION, so the version in the
# source and the released version can't drift apart.

set -euo pipefail
cd "$(dirname "$0")/.."

ref=${1:?usage: ci/version.sh REF}
tag=${ref#refs/tags/}

if [ "$tag" = "$ref" ]; then   # not a tag: CI check of both plugins with their default versions
    echo "plugins=imbe-plugin codec2-plugin"
    echo "release=false"
    echo "prerelease=false"
    exit 0
fi

case "$tag" in
    imbe-v*)   plugin=imbe-plugin;   version=${tag#imbe-v} ;;
    codec2-v*) plugin=codec2-plugin; version=${tag#codec2-v} ;;
    *) echo "version.sh: tag $tag is not imbe-vX.Y.Z or codec2-vX.Y.Z" >&2; exit 4 ;;
esac

if [[ ! $version =~ ^([0-9]+\.[0-9]+\.[0-9]+)(-([0-9A-Za-z][0-9A-Za-z.]*))?$ ]]; then
    echo "version.sh: $tag: version must be X.Y.Z or X.Y.Z-<pre> (e.g. -rc1)" >&2; exit 4
fi
base=${BASH_REMATCH[1]}; pre=${BASH_REMATCH[3]}

makefile_version=$(sed -n 's/^VERSION *?= *//p' "$plugin/Makefile")
if [ "$base" != "$makefile_version" ]; then
    echo "version.sh: $tag is version $base, but $plugin/Makefile has VERSION ?= $makefile_version." >&2
    echo "version.sh: bump VERSION in the Makefile (and the README table), commit, then tag that commit." >&2
    exit 4
fi

if [ -n "$pre" ]; then deb_version="$base~$pre-1"; prerelease=true
else deb_version="$base-1"; prerelease=false
fi
if command -v dpkg >/dev/null && ! dpkg --validate-version "$deb_version" 2>/dev/null; then
    echo "version.sh: $deb_version is not a valid Debian version" >&2; exit 4
fi

echo "plugins=$plugin"
echo "release=true"
echo "tag=$tag"
echo "version=$version"
echo "deb_version=$deb_version"
echo "prerelease=$prerelease"
