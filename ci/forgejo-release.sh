#!/bin/bash
# SPDX-License-Identifier: MIT
# forgejo-release.sh: creates the Forgejo release for a tag, or updates the files of an existing
# one, through the Forgejo API (no Node needed, unlike the release actions).
#
# Usage: ci/forgejo-release.sh TAG TITLE NOTES_FILE PRERELEASE FILE...
#   PRERELEASE  true or false
# Environment:
#   FORGEJO_API    the API base, e.g. https://forgejo.example.net/api/v1
#   FORGEJO_REPO   owner/name
#   FORGEJO_TOKEN  a token that may write releases (in a workflow: forgejo.token)
#
# A new release gets TITLE and the notes. For an existing release (a re-run, or one created by
# hand) only the files are replaced, the same as the GitHub workflow does.
# Needs: curl, python3.

set -euo pipefail
[ $# -ge 5 ] || { sed -n '3,15s/^# \{0,1\}//p' "$0"; exit 2; }
tag=$1 title=$2 notes=$3 pre=$4; shift 4
: "${FORGEJO_API:?}" "${FORGEJO_REPO:?}" "${FORGEJO_TOKEN:?}"
api="$FORGEJO_API/repos/$FORGEJO_REPO"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

call() {  # call METHOD URL [curl args...]: prints the body, fails on HTTP errors
    local method=$1 url=$2; shift 2
    curl -sS --fail-with-body --retry 3 -X "$method" -H "Authorization: token $FORGEJO_TOKEN" \
        -H 'Accept: application/json' "$@" "$url"
}
field() { python3 -c 'import json,sys; print(json.load(sys.stdin)[sys.argv[1]])' "$1"; }

code=$(curl -sS -o "$tmp/release.json" -w '%{http_code}' -H "Authorization: token $FORGEJO_TOKEN" \
    "$api/releases/tags/$(python3 -c 'import sys,urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$tag")")
case $code in
    200) echo "forgejo-release.sh: release $tag exists: replacing its files" ;;
    404)
        python3 - "$tag" "$title" "$notes" "$pre" > "$tmp/new.json" <<'EOF'
import json, sys
tag, title, notes, pre = sys.argv[1:5]
print(json.dumps({"tag_name": tag, "name": title, "body": open(notes, encoding="utf-8").read(),
                  "draft": False, "prerelease": pre == "true"}))
EOF
        call POST "$api/releases" -H 'Content-Type: application/json' --data-binary "@$tmp/new.json" > "$tmp/release.json"
        echo "forgejo-release.sh: created release $tag" ;;
    *) echo "forgejo-release.sh: looking up release $tag: HTTP $code" >&2; cat "$tmp/release.json" >&2; exit 1 ;;
esac
id=$(field id < "$tmp/release.json")

for f in "$@"; do
    name=$(basename -- "$f")
    # An attachment of the same name (from an earlier run) is replaced
    old=$(python3 -c '
import json, sys
for a in json.load(open(sys.argv[1])).get("assets") or []:
    if a["name"] == sys.argv[2]: print(a["id"])' "$tmp/release.json" "$name")
    for a in $old; do call DELETE "$api/releases/$id/assets/$a" > /dev/null; done
    q=$(python3 -c 'import sys,urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$name")
    call POST "$api/releases/$id/assets?name=$q" -F "attachment=@$f" > /dev/null
    echo "forgejo-release.sh: attached $name"
done
echo "forgejo-release.sh: $(field html_url < "$tmp/release.json")"
