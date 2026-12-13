#!/usr/bin/env bash
# Check a built RPM against the .deb it came from.
#
# Usage: tests/check-rpm.sh <claude-desktop.rpm> <claude-desktop_amd64.deb>
#
# Exits non-zero on the first failed check.
set -euo pipefail

[ $# -eq 2 ] || { sed -n '4p' "$0" | sed 's/^# //'; exit 2; }
RPM="$1"
DEB="$2"
APP=/usr/lib/claude-desktop
# Read once: piping rpm straight into `grep -q` trips pipefail via SIGPIPE.
RPM_LIST="$(rpm -qlvp "$RPM")"
RPM_FILES="$(rpm -qlp "$RPM")"

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "ok   $*"; }

# Paths the RPM deliberately does not carry over from the .deb.
DROPPED='^/usr/share/lintian'

check_same_files() {
    local deb_files rpm_files missing
    deb_files="$(dpkg_list "$DEB" | grep -Ev "$DROPPED" | sort)"
    rpm_files="$(sort <<<"$RPM_FILES")"
    missing="$(comm -23 <(echo "$deb_files") <(echo "$rpm_files"))"
    [ -z "$missing" ] || fail "files in the .deb but not the RPM:"$'\n'"$missing"
    pass "all $(echo "$deb_files" | wc -l) .deb paths are in the RPM"
}

# Lists the files and symlinks (not directories) in a .deb, as absolute paths.
dpkg_list() {
    local work; work="$(mktemp -d)"
    (cd "$work" && ar x "$1" && tar -tvf data.tar.*) \
        | awk '$1 !~ /^d/ { print $6 }' | sed 's|^\./|/|'
    rm -rf "$work"
}

check_sandbox_setuid() {
    grep -q "^-rwsr-xr-x .* root  *root .*$APP/chrome-sandbox$" <<<"$RPM_LIST" \
        || fail "chrome-sandbox is not 4755 root:root"
    pass "chrome-sandbox is setuid root"
}

check_registrations() {
    local f
    for f in /usr/share/gnome-shell/search-providers/com.anthropic.Claude.search-provider.ini \
             /usr/share/dbus-1/services/com.anthropic.Claude.SearchProvider.service \
             /usr/share/mime/packages/com.anthropic.Claude.xml; do
        grep -qx "$f" <<<"$RPM_FILES" || fail "missing $f"
    done
    pass "search provider and MIME types are packaged"
}

check_requires_resolve() {
    local names unresolved
    names="$(rpm -qp --requires "$RPM" | grep -v '^rpmlib(' \
        | tr -d '()' | tr ' ' '\n' | grep -Ev '^(or|>=|[0-9.]+)?$' | sort -u)"
    unresolved="$(for n in $names; do
        dnf -q repoquery --whatprovides "$n" 2>/dev/null | grep -q . || echo "$n"
    done)"
    [ -z "$unresolved" ] || fail "requires nothing in the repos provides: $unresolved"
    pass "all $(echo "$names" | wc -l) required packages exist in the enabled repos"
}

check_same_files
check_sandbox_setuid
check_registrations
check_requires_resolve
echo "All checks passed."
