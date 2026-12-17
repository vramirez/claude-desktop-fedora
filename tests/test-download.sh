#!/usr/bin/env bash
# Tests for build.sh --download and --check: GPG check of the apt index,
# SHA256 checks of Packages and the .deb, and the update check.
# Needs network access to downloads.claude.ai.
#
# Usage: tests/test-download.sh [DEST]
#
# DEST is where the .deb is kept between runs (default /tmp), so only the
# first run downloads it (~145 MB). Tampering is simulated with a curl wrapper
# that changes bytes in one downloaded file, so nothing here needs a forged signature.
# The installed version is faked with an rpm wrapper.
set -uo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="${1:-/tmp}"
FAILS=0

# shellcheck source=build.sh
source "$REPO_DIR/build.sh"
set +e  # build.sh turns on -e; each test checks its own exit code.

# Corrupts the downloaded file named in $TAMPER, if any, by shifting every
# letter on line 3. Changing bytes inside the file (not appending) matters:
# gpgv ignores junk after an armored signature. TAMPER=deb writes junk in
# place of the .deb without downloading it. With $RESIGN_HOME set, Release.gpg
# is replaced by a signature from the key in that gpg home.
curl() {
    local out="" prev=""
    for a in "$@"; do [ "$prev" = -o ] && out="$a"; prev="$a"; done
    if [ "${TAMPER:-}" = deb ] && [[ "$out" == *.deb ]]; then
        echo junk > "$out"; return
    fi
    command curl "$@" || return
    if [ -n "${TAMPER:-}" ] && [ "$(basename "$out")" = "$TAMPER" ]; then
        sed -i '3y/abcdefghijklmnopqrstuvwxyz/bcdefghijklmnopqrstuvwxyza/' "$out"
    fi
    if [ -n "${RESIGN_HOME:-}" ] && [ "$(basename "$out")" = Release.gpg ]; then
        gpg --homedir "$RESIGN_HOME" --batch --yes --armor --detach-sign \
            -o "$out" "$(dirname "$out")/Release"
    fi
}

# $1: name, $2: expected exit code, $3: expected text in output, rest: command.
expect() {
    local name="$1" want_rc="$2" want_text="$3" out rc
    shift 3
    out="$( (set -e; "$@") 2>&1)"; rc=$?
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

# Prints a gpg home holding a new throwaway signing key.
new_key_home() {
    local home; home="$(work)"
    gpg --homedir "$home" --batch --passphrase '' --quick-gen-key test@example.invalid \
        rsa2048 sign never 2>/dev/null
    echo "$home"
}

wrong_key() {
    local home; home="$(new_key_home)"
    gpg --homedir "$home" --armor --export > "$home/other.asc"
    KEY_FILE="$home/other.asc" download_latest "$DEST" "$(work)"
}

# The key file holds Anthropic's key plus an attacker's key, and the index is
# signed by the attacker's key.
extra_key() {
    local home; home="$(new_key_home)"
    { cat "$KEY_FILE"; gpg --homedir "$home" --armor --export; } > "$home/both.asc"
    RESIGN_HOME="$home" KEY_FILE="$home/both.asc" download_latest "$DEST" "$(work)"
}

bad_deb() {
    TAMPER=deb download_latest "$(work)" "$(work)"
}

expired_index() {
    # shellcheck disable=SC2329  # called by verify_release
    date() { if [ "${1:-}" = +%s ]; then echo 99999999999; else command date "$@"; fi; }
    download_latest "$DEST" "$(work)"
}

# $1: installed version to fake, or "none".
check_with() {
    # shellcheck disable=SC2329  # called by check_update
    rpm() { [ "$FAKE_VERSION" = none ] && return 1; printf '%s' "$FAKE_VERSION"; }
    FAKE_VERSION="$1" check_update "$(work)"
}

expect "good index and .deb are accepted"   0 "GPG-verified"       download_with ""
expect "tampered Release is rejected"       1 "bad GPG signature"  download_with Release
expect "tampered signature is rejected"     1 "bad GPG signature"  download_with Release.gpg
expect "tampered Packages is rejected"      1 "does not match"     download_with Packages
expect "a different key file is rejected"   1 "bad GPG signature"  wrong_key
expect "an extra key in the key file fails" 1 "not signed by"      extra_key
expect "a bad .deb download is deleted"     1 "SHA256 mismatch"    bad_deb
expect "an expired index is rejected"       1 "expired"            expired_index
expect "--check: old version needs update"  100 "Update available"  check_with 1.0.0
expect "--check: not installed"             100 "Not installed"     check_with none
expect "--check: newer than repo is fine"   0   "Up to date"        check_with 999.0.0

if [ "$FAILS" -ne 0 ]; then echo "$FAILS failed."; exit 1; fi
echo "All download and check tests passed."
