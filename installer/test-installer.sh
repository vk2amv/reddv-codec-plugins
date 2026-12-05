#!/bin/bash
# SPDX-License-Identifier: MIT
# test-installer.sh: tests a plugin's Windows installer against a stand-in RedDV install,
# following RedDV's plugin-installer rules: install, upgrade, plugin in use, uninstall,
# registry fallback, Apps & features entry.
#
# Usage: test-installer.sh INSTALLER.exe PLUGIN_ID PLUGIN_EXE
#   e.g. test-installer.sh dist/reddv-plugin-imbe-1.0.0-setup.exe g4klx-imbe reddv-imbe.exe
#
# On Linux it runs under wine (64-bit) in a throwaway prefix, unless WINEPREFIX is set.
# On Windows (Git Bash) it runs natively, and only when CI=true, because it writes to
# C:\Program Files\RedDV and HKLM: it is meant for throwaway CI machines, never a real PC.
# Exit code: 0 all checks passed, 1 a check failed, 2 usage.

set -uo pipefail

[ $# -eq 3 ] || { sed -n '3,14s/^# \{0,1\}//p' "$0"; exit 2; }
[ -f "$1" ] || { echo "no such installer: $1" >&2; exit 2; }
ID=$2; EXE=$3

case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*) NATIVE=1 ;;
    *) NATIVE=0 ;;
esac

if [ $NATIVE = 1 ]; then
    [ "${CI:-}" = true ] || { echo "native Windows run refused: set CI=true (CI machines only)" >&2; exit 2; }
    export MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*'   # keep /S, /v, /reg:64 as they are
    INSTALLER=$(cygpath -w "$(realpath "$1")")
    C=/c
    win()      { "$@"; }
    settle()   { sleep 2; }
    stop_all() { taskkill /F /IM "$EXE" >/dev/null 2>&1; sleep 2; }
    winpath()  { cygpath -w "$1"; }
else
    INSTALLER=$(realpath "$1")
    if [ -z "${WINEPREFIX:-}" ]; then
        export WINEPREFIX; WINEPREFIX=$(mktemp -d)/wine
        trap 'wineserver -k 2>/dev/null; rm -rf "$(dirname "$WINEPREFIX")"' EXIT
    fi
    export WINEDEBUG=-all WINEDLLOVERRIDES="mscoree,mshtml="
    C="$WINEPREFIX/drive_c"
    win()      { wine "$@"; }
    settle()   { wineserver -w; }
    stop_all() { wineserver -k 2>/dev/null; wineserver -w 2>/dev/null; }
    winpath()  { winepath -w "$1" 2>/dev/null; }
fi

UNINST='HKLM\Software\Microsoft\Windows\CurrentVersion\Uninstall\RedDV-plugin-'"$ID"
failed=0

pass() { echo "PASS  $*"; }
fail() { echo "FAIL  $*"; failed=$((failed + 1)); }
check() { local what=$1; shift; if "$@" >/dev/null 2>&1; then pass "$what"; else fail "$what"; fi; }
run_installer() { win "$INSTALLER" /S >/dev/null 2>&1; local rc=$?; settle; return $rc; }
reg_value() { win reg query "$1" /v "$2" /reg:64 2>/dev/null | tr -d '\r' | awk -v v="$2" '$1 == v { $1 = ""; $2 = ""; sub(/^  /, ""); print }'; }
reg_absent() { ! win reg query "$1" /reg:64 >/dev/null 2>&1; }
gone_within() {  # gone_within <path> <seconds>: the uninstaller finishes in the background
    local i; for ((i = 0; i < $2; i++)); do [ -e "$1" ] || return 0; sleep 1; done; return 1
}
uninstall() {  # uninstall <plugin folder>: run its uninstaller silently and wait for it
    win "$1/uninstall.exe" /S >/dev/null 2>&1; settle; gone_within "$1" 30
}
fake_reddv() {  # fake_reddv <dir>: a folder that looks like a RedDV install
    mkdir -p "$1/plugins/other-plugin"
    echo "not really RedDV" > "$1/reddv.exe"
    echo '{"id":"other-plugin"}' > "$1/plugins/other-plugin/reddv-plugin.json"
}

if [ $NATIVE = 1 ]; then echo "== $(basename "$INSTALLER") ($ID), native Windows"
else echo "== $(basename "$INSTALLER") ($ID), $(wine --version 2>/dev/null)"; win wineboot -i >/dev/null 2>&1; settle
fi

# A clean start: no RedDV registry entry, no stand-in folders.
win reg delete 'HKLM\Software\RedDV' /reg:64 /f >/dev/null 2>&1
rm -rf "$C/Program Files/RedDV" "$C/Ham" "$C/elsewhere"

# 1. No RedDV anywhere: silent install refuses with exit code 3 and creates nothing.
run_installer; rc=$?
check "no RedDV: exit code 3 (got $rc)" test "$rc" = 3
check "no RedDV: nothing created" test ! -e "$C/Program Files/RedDV"

# 2. RedDV somewhere else, recorded in HKLM\Software\RedDV\InstallDir (64-bit view).
fake_reddv "$C/Ham/RedDV"
win reg add 'HKLM\Software\RedDV' /v InstallDir /t REG_SZ /d 'C:\Ham\RedDV' /reg:64 /f >/dev/null 2>&1
run_installer; rc=$?
P="$C/Ham/RedDV/plugins/$ID"
check "registry InstallDir: exit code 0 (got $rc)" test "$rc" = 0
check "installed in <InstallDir>\\plugins\\$ID" test -f "$P/reddv-plugin.json" -a -f "$P/$EXE" -a -f "$P/uninstall.exe"
check "manifest id matches the folder" grep -q "\"id\": *\"$ID\"" "$P/reddv-plugin.json"
check "licence installed" test -f "$P/LICENSE.txt"
check "nothing in Program Files" test ! -e "$C/Program Files/RedDV"
check "nothing in Program Files (x86)" test ! -e "$C/Program Files (x86)/RedDV"
check "RedDV's own files untouched" grep -q "not really RedDV" "$C/Ham/RedDV/reddv.exe"
check "other plugin untouched" test -f "$C/Ham/RedDV/plugins/other-plugin/reddv-plugin.json"
check "installed plugin runs" sh -c "$(declare -f win); win '$P/$EXE' --version 2>/dev/null | grep -q ."
for v in DisplayName DisplayVersion Publisher UninstallString InstallLocation; do
    val=$(reg_value "$UNINST" "$v")
    check "Apps & features $v = ${val:-<missing>}" test -n "$val"
done
check "InstallLocation is the plugin folder" test "$(reg_value "$UNINST" InstallLocation)" = "C:\\Ham\\RedDV\\plugins\\$ID"
check "entry is in the 64-bit registry view only" reg_absent "HKLM\\Software\\WOW6432Node\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\RedDV-plugin-$ID"

# 3. Upgrade in place: run again over the existing install.
echo stale > "$P/$EXE"
run_installer; rc=$?
check "upgrade: exit code 0 (got $rc)" test "$rc" = 0
check "upgrade: executable replaced" sh -c "! grep -q '^stale\$' '$P/$EXE'"

# 4. Plugin in use (RedDV running it): the installer must not replace it, and say so.
sleep 30 | win "$P/$EXE" --reddv-plugin >/dev/null 2>&1 &
sleep 4
win "$INSTALLER" /S >/dev/null 2>&1; rc=$?
check "plugin in use: install refused with exit code 2 (got $rc)" test "$rc" = 2
win "$P/uninstall.exe" /S "_?=$(winpath "$P")" >/dev/null 2>&1; rc=$?
check "plugin in use: uninstall refused with exit code 2 (got $rc)" test "$rc" = 2
check "plugin in use: files still there" test -f "$P/$EXE"
stop_all; wait 2>/dev/null
run_installer; rc=$?
check "after RedDV closes: install succeeds (got $rc)" test "$rc" = 0

# 5. Uninstall: removes plugins\<id> only, and the Apps & features entry.
uninstall "$P"
check "uninstall: plugin folder removed" test ! -e "$P"
check "uninstall: plugins folder kept" test -d "$C/Ham/RedDV/plugins"
check "uninstall: other plugin kept" test -f "$C/Ham/RedDV/plugins/other-plugin/reddv-plugin.json"
check "uninstall: RedDV kept" test -f "$C/Ham/RedDV/reddv.exe"
check "uninstall: Apps & features entry removed" reg_absent "$UNINST"

# 6. No registry entry: falls back to Program Files\RedDV (64-bit), creating plugins\ if missing.
win reg delete 'HKLM\Software\RedDV' /reg:64 /f >/dev/null 2>&1
mkdir -p "$C/Program Files/RedDV"; echo "not really RedDV" > "$C/Program Files/RedDV/reddv.exe"
run_installer; rc=$?
check "fallback to Program Files\\RedDV: exit code 0 (got $rc)" test "$rc" = 0
check "fallback: installed, plugins\\ created" test -f "$C/Program Files/RedDV/plugins/$ID/reddv-plugin.json"
uninstall "$C/Program Files/RedDV/plugins/$ID"
check "fallback: uninstalled" test ! -e "$C/Program Files/RedDV/plugins/$ID"

# 7. A copied uninstaller outside a plugin folder refuses to remove anything.
run_installer >/dev/null
mkdir -p "$C/elsewhere"; cp "$C/Program Files/RedDV/plugins/$ID/uninstall.exe" "$C/elsewhere/"
echo keep > "$C/elsewhere/keep.txt"
win "$C/elsewhere/uninstall.exe" /S "_?=$(winpath "$C/elsewhere")" >/dev/null 2>&1; rc=$?
check "stray uninstaller refuses (exit code 2, got $rc)" test "$rc" = 2
check "stray uninstaller removed nothing" test -f "$C/elsewhere/keep.txt"
uninstall "$C/Program Files/RedDV/plugins/$ID"

echo
if [ $failed -eq 0 ]; then echo "all checks passed"; else echo "$failed check(s) failed"; fi
[ $failed -eq 0 ]
