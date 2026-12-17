#!/usr/bin/env bash
# Build a Fedora RPM from Anthropic's official Claude Desktop .deb.
#
# Usage: ./build.sh [--install] <path-or-URL-to-claude-desktop_amd64.deb>
#        ./build.sh [--install] --download [--dest DIR]
#        ./build.sh --check
#
# --download fetches the latest .deb from Anthropic's apt repo into DIR
# (default /tmp). The repo index is GPG-verified and the .deb's SHA256 is
# checked against it. The RPM is written to ./dist/.
# With --install it is then installed with `sudo dnf install`.
# --check only compares the installed version with the latest one. It exits
# 100 if an update is available (like `dnf check-update`), else 0.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SPEC="$REPO_DIR/claude-desktop.spec"
DIST_DIR="$REPO_DIR/dist"
BUILD_TOOLS=(rpm-build binutils)
APT_REPO="https://downloads.claude.ai/claude-desktop/apt/stable"
KEY_FILE="$REPO_DIR/keys/claude-desktop-archive.asc"
KEY_FPR="31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE"

die() { echo "build.sh: $*" >&2; exit 1; }

usage() {
    sed -n '2,13s/^# \{0,1\}//p' "${BASH_SOURCE[0]}"
    exit "${1:-0}"
}

need_tools() {
    command -v rpmbuild >/dev/null && command -v ar >/dev/null && return 0
    echo "Installing build tools: ${BUILD_TOOLS[*]}"
    sudo dnf install -y "${BUILD_TOOLS[@]}"
}

# $1: path or URL, $2: work dir. Prints the local path of the .deb.
fetch_deb() {
    case "$1" in
        http://*|https://*)
            curl -fL --proto '=https' --tlsv1.2 -o "$2/claude-desktop.deb" "$1" >&2
            echo "$2/claude-desktop.deb" ;;
        *)
            [ -f "$1" ] || die "no such file: $1"
            realpath "$1" ;;
    esac
}

# $1: index dir. Checks Release is signed by Anthropic's key (taken from the
# official .deb) and has not expired.
verify_release() {
    local gnupg="$1/gnupg" status signers valid_until
    mkdir -m 700 "$gnupg"
    gpg --homedir "$gnupg" --quiet --batch --dearmor < "$KEY_FILE" > "$1/key.gpg"
    status="$(gpgv --homedir "$gnupg" --status-fd 1 --keyring "$1/key.gpg" \
        "$1/Release.gpg" "$1/Release" 2>/dev/null)" || die "bad GPG signature on the apt repo index"
    # Pin the signer, not the key file: gpgv trusts every key in that file.
    signers="$(awk '$2 == "VALIDSIG" { print $NF }' <<<"$status" | sort -u)"
    [ "$signers" = "$KEY_FPR" ] || die "apt repo index is not signed by $KEY_FPR"
    valid_until="$(sed -n 's/^Valid-Until: //p' "$1/Release")"
    [ -n "$valid_until" ] && [ "$(date -d "$valid_until" +%s)" -gt "$(date +%s)" ] ||
        die "apt repo index has expired (Valid-Until: $valid_until)"
}

# $1: work dir. Downloads and verifies the apt index. Prints the path of the
# verified Packages file.
fetch_index() {
    local dir="$1/index" path="main/binary-amd64/Packages" want
    mkdir -p "$dir"
    for f in Release Release.gpg "$path"; do
        curl -fsSL --proto '=https' --tlsv1.2 -o "$dir/$(basename "$f")" \
            "$APT_REPO/dists/stable/$f" || die "could not download $f"
    done
    verify_release "$dir"
    want="$(awk -v p="$path" '/^SHA256:/ { s = 1; next } /^[^ ]/ { s = 0 }
        s && $3 == p { print $1 }' "$dir/Release")"
    echo "$want  $dir/Packages" | sha256sum -c --status || die "Packages does not match Release"
    echo "$dir/Packages"
}

# $1: Packages file. Prints "version filename sha256" of the newest .deb.
latest_deb_entry() {
    awk '/^Package:/ { p = $2 } /^Version:/ { v = $2 }
         /^Filename:/ { f = $2 } /^SHA256:/ { h = $2 }
         /^$/ { if (p == "claude-desktop") print v, f, h; p = "" }
         END { if (p == "claude-desktop") print v, f, h }' "$1" |
        sort -V -k1,1 | tail -n1
}

# RPM versions cannot contain '-'. Reads a .deb version on stdin.
rpm_version() { tr '-' '_'; }

# $1: work dir. Prints installed and latest versions. Returns 100 if an
# update is available, else 0.
check_update() {
    local packages latest installed newest
    packages="$(fetch_index "$1")" || exit 1
    read -r latest _ < <(latest_deb_entry "$packages")
    [ -n "$latest" ] || die "no claude-desktop package in the apt repo index"
    latest="$(rpm_version <<<"$latest")"
    echo "Latest:    $latest (GPG-verified index)"
    if ! installed="$(rpm -q --qf '%{VERSION}' claude-desktop 2>/dev/null)"; then
        echo "Installed: none"
        echo "Not installed. Run: ./build.sh --download --install"
        return 100
    fi
    echo "Installed: $installed"
    newest="$(printf '%s\n' "$installed" "$latest" | sort -V | tail -n1)"
    if [ "$installed" = "$latest" ] || [ "$newest" = "$installed" ]; then
        echo "Up to date."
        return 0
    fi
    echo "Update available. Run: ./build.sh --download --install"
    return 100
}

# $1: destination dir, $2: work dir. Downloads the latest .deb to $1, skipping
# it if a verified copy is already there. Prints the path of a private copy in
# $2, verified after copying, since $1 may be shared (like /tmp).
download_latest() {
    local packages version file sha256 out copy="$2/claude-desktop.deb"
    packages="$(fetch_index "$2")" || exit 1
    read -r version file sha256 < <(latest_deb_entry "$packages")
    [ -n "$sha256" ] || die "no claude-desktop package in the apt repo index"
    mkdir -p "$1"
    out="$1/$(basename "$file")"
    echo "Latest version: $version (GPG-verified index)" >&2
    if ! echo "$sha256  $out" | sha256sum -c --status 2>/dev/null; then
        curl -fL --proto '=https' --tlsv1.2 -o "$out" "$APT_REPO/$file" >&2
    fi
    cp "$out" "$copy"
    echo "$sha256  $copy" | sha256sum -c --status || { rm -f "$out"; die "SHA256 mismatch, deleted: $out"; }
    echo "Saved: $out" >&2
    echo "$copy"
}

# $1: .deb, $2: work dir. Fills $2/control and $2/stage.
extract_deb() {
    mkdir -p "$2/control" "$2/stage"
    (cd "$2" && ar x "$1") || die "not a .deb archive: $1"
    tar -xf "$2"/control.tar.* -C "$2/control"
    tar -xf "$2"/data.tar.* -C "$2/stage"
}

# $1: control file, $2: field name.
control_field() {
    sed -n "s/^$2: *//p" "$1" | head -n1
}

# $1: work dir. Checks this is the package the spec expects.
check_control() {
    local ctl="$1/control/control"
    [ "$(control_field "$ctl" Package)" = claude-desktop ] || die "not a claude-desktop package"
    [ "$(control_field "$ctl" Architecture)" = amd64 ] || die "only the amd64 .deb is supported"
}

# $1: work dir, $2: version. Prints the path of the built RPM.
build_rpm() {
    local with_ccd=0
    [ -x "$1/stage/usr/lib/claude-desktop/resources/bin/ccd" ] && with_ccd=1
    rpmbuild -bb "$SPEC" \
        --define "_topdir $1/rpmbuild" \
        --define "stagedir $1/stage" \
        --define "deb_version $2" \
        --define "with_ccd $with_ccd" >&2
    find "$1/rpmbuild/RPMS" -name '*.rpm' -print -quit
}

main() {
    local install=false download=false check=false dest="" deb=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --install) install=true ;;
            --download) download=true ;;
            --check) check=true ;;
            --dest) [ $# -ge 2 ] || usage 1; dest="$2"; shift ;;
            -h|--help) usage ;;
            -*) usage 1 ;;
            *) [ -z "$deb" ] || usage 1; deb="$1" ;;
        esac
        shift
    done
    [ -z "$dest" ] || $download || die "--dest only works with --download"
    if $check; then
        $install || $download || [ -n "$deb" ] && die "--check cannot be combined with other options"
        WORK="$(mktemp -d)"
        trap 'rm -rf "$WORK"' EXIT
        local rc=0
        check_update "$WORK" || rc=$?
        exit "$rc"
    fi
    $download && [ -n "$deb" ] && die "give a .deb path or --download, not both"
    $download || [ -n "$deb" ] || usage 1

    need_tools
    WORK="$(mktemp -d)"
    trap 'rm -rf "$WORK"' EXIT
    if $download; then deb="$(download_latest "${dest:-/tmp}" "$WORK")" || exit 1; fi

    deb="$(fetch_deb "$deb" "$WORK")"
    echo "Source: $deb"
    echo "SHA256: $(sha256sum "$deb" | cut -d' ' -f1)"
    extract_deb "$deb" "$WORK"
    check_control "$WORK"

    local version; version="$(control_field "$WORK/control/control" Version | rpm_version)"
    local rpm; rpm="$(build_rpm "$WORK" "$version")"
    [ -n "$rpm" ] || die "rpmbuild produced no package"
    mkdir -p "$DIST_DIR"
    cp "$rpm" "$DIST_DIR/"
    echo "Built: $DIST_DIR/$(basename "$rpm")"

    if $install; then
        sudo dnf install -y "$DIST_DIR/$(basename "$rpm")"
    fi
}

# Run main only when executed, so tests can source the functions.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then main "$@"; fi
