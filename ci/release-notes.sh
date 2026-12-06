#!/bin/bash
# SPDX-License-Identifier: MIT
# release-notes.sh: the GitHub Release text for a version, with the upstream codec versions
# taken from vendor/README.md, so the notes always say what the release was built from.
#
# Usage: ci/release-notes.sh VERSION > notes.md      e.g. ci/release-notes.sh 1.0.0

set -euo pipefail
cd "$(dirname "$0")/.."
v=${1:?usage: ci/release-notes.sh VERSION}
deb=${v/-/\~}-1   # 1.0.1-staging -> 1.0.1~staging-1, as the releases name it: 1.0.1.staging-1
deb=${deb//\~/.}

# The vendor/README.md table row for a folder: "| `folder/` | <url> | version | `commit` | licence |"
upstream() {
    awk -F'|' -v f="\`$1/\`" '$2 ~ f {
        gsub(/^ +| +$/, "", $4); gsub(/^ +| +$/, "", $5); gsub(/`/, "", $5)
        printf "%s, commit %s", $4, substr($5, 1, 12) }' vendor/README.md
}
imbe=$(upstream imbe_vocoder)
codec2=$(upstream codec2)
if [ -z "$imbe" ] || [ -z "$codec2" ]; then
    echo "release-notes.sh: upstream rows not found in vendor/README.md" >&2; exit 1
fi

cat <<EOF
Open-source vocoder plugins for [RedDV](https://reddv.harveylabs.net), version $v.

| Plugin | Gives RedDV | Windows | Debian / Ubuntu |
| --- | --- | --- | --- |
| IMBE | P25 voice (\`imbe-p25\`) | \`reddv-plugin-imbe-$v-setup.exe\` | \`reddv-plugin-imbe_${deb}_amd64.deb\` |
| Codec2 | M17 voice (\`codec2-3200\`, \`codec2-1600\`) | \`reddv-plugin-codec2-$v-setup.exe\` | \`reddv-plugin-codec2_${deb}_amd64.deb\` |

**Windows:** run the installer for each plugin you want. It installs into RedDV's plugins folder
for every user and adds an entry to *Apps & features*; restart RedDV afterwards. The installers
aren't code-signed yet, so Windows SmartScreen may warn about an unknown publisher: choose
*More info*, then *Run anyway*.

**Debian / Ubuntu:** \`sudo apt install ./reddv-plugin-imbe_*_amd64.deb ./reddv-plugin-codec2_*_amd64.deb\`.
One package per plugin for every supported release (statically linked, no dependencies).

**Built from these upstream codecs**, included unaltered:

- IMBE: G4KLX's [imbe_vocoder](https://github.com/g4klx/imbe_vocoder), $imbe (GPL-3.0-or-later)
- Codec2: David Rowe's [codec2](https://github.com/drowe67/codec2), $codec2 (LGPL-2.1)

The \`*-src.zip\` files are the complete corresponding source of each plugin, including that
upstream code. \`SHA256SUMS\` lists every file's checksum.
EOF
