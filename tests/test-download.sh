#!/usr/bin/env bash
# Tests for build.sh --download: GPG check of the apt index, and SHA256 checks
# of Packages and the .deb. Needs network access to downloads.claude.ai.
#
# Usage: tests/test-download.sh [DEST]
#
# DEST is where the .deb is kept between runs (default /tmp), so only the
# first run downloads it (~145 MB). Tampering is simulated with a curl wrapper
# that changes bytes in one downloaded file, so nothing here needs a forged signature.
set -uo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="${1:-/tmp}"
FAILS=0

# shellcheck source=build.sh
source "$REPO_DIR/build.sh"
set +e  # build.sh turns on -e; each test checks its own exit code.

# Corrupts the downloaded file named in $TAMPER, if any, by shifting every
# letter on line 3. Changing bytes inside the file (not appending) matters:
# gpgv ignores junk after an armored signature.
curl() {
    command curl "$@" || return
    local out="" prev=""
    for a in "$@"; do [ "$prev" = -o ] && out="$a"; prev="$a"; done
    if [ -n "${TAMPER:-}" ] && [ "$(basename "$out")" = "$TAMPER" ]; then
        sed -i '3y/abcdefghijklmnopqrstuvwxyz/bcdefghijklmnopqrstuvwxyza/' "$out"
    fi
}

# $1: name, $2: expected exit (0 or 1), $3: expected text in output, rest: command.
expect() {
    local name="$1" want_rc="$2" want_text="$3" out rc
    shift 3
    out="$( (set -e; "$@") 2>&1)"; rc=$?
    [ "$rc" -ne 0 ] && rc=1
    if [ "$rc" = "$want_rc" ] && grep -q -- "$want_text" <<<"$out"; then
        echo "ok   $name"
    else
        echo "FAIL $name (exit $rc)"; printf '%s\n' "$out"
        FAILS=$((FAILS + 1))
    fi
}

BASE="$(mktemp -d)"
trap 'rm -rf "$BASE"' EXIT
work() { mktemp -d -p "$BASE"; }

download_with() {  # $1: TAMPER value ("" for none)
    TAMPER="$1" download_latest "$DEST" "$(work)"
}

wrong_key() {
    local tmp; tmp="$(work)"
    gpg --homedir "$tmp" --batch --passphrase '' --quick-gen-key test@example.invalid \
        rsa2048 sign never 2>/dev/null
    gpg --homedir "$tmp" --armor --export > "$tmp/other.asc"
    KEY_FILE="$tmp/other.asc" download_latest "$DEST" "$(work)"
}

expired_index() {
    # shellcheck disable=SC2329  # called by verify_release
    date() { if [ "${1:-}" = +%s ]; then echo 99999999999; else command date "$@"; fi; }
    download_latest "$DEST" "$(work)"
}

expect "good index and .deb are accepted"   0 "GPG-verified"       download_with ""
expect "tampered Release is rejected"       1 "bad GPG signature"  download_with Release
expect "tampered signature is rejected"     1 "bad GPG signature"  download_with Release.gpg
expect "tampered Packages is rejected"      1 "does not match"     download_with Packages
expect "a different key file is rejected"   1 "unexpected key"     wrong_key
expect "an expired index is rejected"       1 "expired"            expired_index

if [ "$FAILS" -ne 0 ]; then echo "$FAILS failed."; exit 1; fi
echo "All download tests passed."
