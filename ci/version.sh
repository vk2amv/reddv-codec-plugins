#!/bin/bash
# SPDX-License-Identifier: MIT
# version.sh: which versions to build, from a git ref.
#
# Usage: ci/version.sh REF      e.g. refs/tags/v1.0.0, refs/heads/master
#
# Prints key=value lines (for $GITHUB_OUTPUT or eval):
#   release      true for a release or pre-release tag, else false
#   tag          the tag (releases only)
#   version      version of both plugins, e.g. 1.0.0 or 1.1.0-rc1 (releases only; else ../VERSION)
#   deb_version  Debian version, e.g. 1.0.0-1 or 1.1.0~rc1-1 (releases only)
#   prerelease   true for vX.Y.Z-<pre> tags
#
# Both plugins share one version, kept in the VERSION file. A tag vX.Y.Z (or vX.Y.Z-<pre>)
# releases both. Its X.Y.Z must equal VERSION, so the version in the source and the released
# version can't drift apart. Debian versions follow the Harvey Labs APT rules: X.Y.Z-1,
# pre-releases X.Y.Z~pre-1.

set -euo pipefail
cd "$(dirname "$0")/.."

ref=${1:?usage: ci/version.sh REF}
tag=${ref#refs/tags/}

if [ "$tag" = "$ref" ]; then   # not a tag: build and test with the VERSION file's version
    echo "release=false"
    echo "prerelease=false"
    exit 0
fi

if [[ ! $tag =~ ^v([0-9]+\.[0-9]+\.[0-9]+)(-([0-9A-Za-z][0-9A-Za-z.]*))?$ ]]; then
    echo "version.sh: tag $tag must be vX.Y.Z or vX.Y.Z-<pre> (e.g. v1.1.0-rc1)" >&2; exit 4
fi
base=${BASH_REMATCH[1]}; pre=${BASH_REMATCH[3]}
version=${tag#v}

file_version=$(tr -d '[:space:]' < VERSION)
if [ "$base" != "$file_version" ]; then
    echo "version.sh: $tag is version $base, but the VERSION file says $file_version." >&2
    echo "version.sh: set VERSION to $base, commit, then tag that commit." >&2
    exit 4
fi

if [ -n "$pre" ]; then deb_version="$base~$pre-1"; prerelease=true
else deb_version="$base-1"; prerelease=false
fi
if command -v dpkg >/dev/null && ! dpkg --validate-version "$deb_version" 2>/dev/null; then
    echo "version.sh: $deb_version is not a valid Debian version" >&2; exit 4
fi

echo "release=true"
echo "tag=$tag"
echo "version=$version"
echo "deb_version=$deb_version"
echo "prerelease=$prerelease"
