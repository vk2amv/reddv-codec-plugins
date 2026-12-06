#!/bin/bash
# SPDX-License-Identifier: MIT
# version.sh: which versions to build, from a git ref.
#
# Usage: ci/version.sh REF      e.g. refs/tags/v1.0.0, refs/heads/master
#
# Prints key=value lines (for $GITHUB_OUTPUT or eval):
#   release      true for a release tag, else false
#   tag          the tag (releases only)
#   version      version of both plugins, e.g. 1.0.1 or 1.0.1-staging (releases only)
#   deb_version  Debian version, e.g. 1.0.1-1 or 1.0.1~staging-1 (releases only)
#   prerelease   true for vX.Y.Z-staging tags
#   channel      production (vX.Y.Z) or staging (vX.Y.Z-staging), for the APT repository
#
# Both plugins share one version, kept in the VERSION file. There are two kinds of tag:
#   vX.Y.Z               a release: APT production, the Forgejo release and the GitHub Release
#   vX.Y.Z-staging[N]    a test build: APT staging and a Forgejo pre-release only (GitHub
#                        ignores these tags), e.g. v1.0.1-staging, then v1.0.1-staging2
# The tag's X.Y.Z must equal VERSION, so the version in the source and the released version
# can't drift apart. Debian versions follow the Harvey Labs APT rules: X.Y.Z-1 for a release,
# X.Y.Z~stagingN-1 for a test build, which sorts below the release.

set -euo pipefail
cd "$(dirname "$0")/.."

ref=${1:?usage: ci/version.sh REF}
tag=${ref#refs/tags/}

if [ "$tag" = "$ref" ]; then   # not a tag: build and test with the VERSION file's version
    echo "release=false"
    echo "prerelease=false"
    exit 0
fi

if [[ ! $tag =~ ^v([0-9]+\.[0-9]+\.[0-9]+)(-(staging[0-9]*))?$ ]]; then
    echo "version.sh: tag $tag must be vX.Y.Z (release) or vX.Y.Z-staging[N] (test build)" >&2; exit 4
fi
base=${BASH_REMATCH[1]}; pre=${BASH_REMATCH[3]}
version=${tag#v}

file_version=$(tr -d '[:space:]' < VERSION)
if [ "$base" != "$file_version" ]; then
    echo "version.sh: $tag is version $base, but the VERSION file says $file_version." >&2
    echo "version.sh: set VERSION to $base, commit, then tag that commit." >&2
    exit 4
fi

if [ -n "$pre" ]; then deb_version="$base~$pre-1"; prerelease=true; channel=staging
else deb_version="$base-1"; prerelease=false; channel=production
fi
if command -v dpkg >/dev/null && ! dpkg --validate-version "$deb_version" 2>/dev/null; then
    echo "version.sh: $deb_version is not a valid Debian version" >&2; exit 4
fi

echo "release=true"
echo "tag=$tag"
echo "version=$version"
echo "deb_version=$deb_version"
echo "prerelease=$prerelease"
echo "channel=$channel"
