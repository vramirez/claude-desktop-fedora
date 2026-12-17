#!/usr/bin/env bash
# Build a Fedora RPM from Anthropic's official Claude Desktop .deb.
#
# Usage: ./build.sh [--install] <path-or-URL-to-claude-desktop_amd64.deb>
#        ./build.sh [--install] --download [--dest DIR]
#
# --download fetches the latest .deb from Anthropic's apt repo into DIR
# (default /tmp) and checks its SHA256. The RPM is written to ./dist/.
# With --install it is then installed with `sudo dnf install`.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SPEC="$REPO_DIR/claude-desktop.spec"
DIST_DIR="$REPO_DIR/dist"
BUILD_TOOLS=(rpm-build binutils)
APT_REPO="https://downloads.claude.ai/claude-desktop/apt/stable"

die() { echo "build.sh: $*" >&2; exit 1; }

usage() {
    sed -n '2,9s/^# \{0,1\}//p' "${BASH_SOURCE[0]}"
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

# Prints "version filename sha256" for the newest amd64 .deb in the apt repo.
latest_deb_entry() {
    curl -fsSL --proto '=https' --tlsv1.2 \
        "$APT_REPO/dists/stable/main/binary-amd64/Packages" |
        awk '/^Package:/ { p = $2 } /^Version:/ { v = $2 }
             /^Filename:/ { f = $2 } /^SHA256:/ { h = $2 }
             /^$/ { if (p == "claude-desktop") print v, f, h; p = "" }
             END { if (p == "claude-desktop") print v, f, h }' |
        sort -V -k1,1 | tail -n1
}

# $1: destination dir. Downloads the latest .deb, skipping it if already
# there, and prints its path.
download_latest() {
    local version file sha256 out
    read -r version file sha256 < <(latest_deb_entry)
    [ -n "$sha256" ] || die "could not read the apt repo index"
    mkdir -p "$1"
    out="$1/$(basename "$file")"
    echo "Latest version: $version" >&2
    if ! echo "$sha256  $out" | sha256sum -c --status 2>/dev/null; then
        curl -fL --proto '=https' --tlsv1.2 -o "$out" "$APT_REPO/$file" >&2
        echo "$sha256  $out" | sha256sum -c --status || { rm -f "$out"; die "SHA256 mismatch, deleted: $out"; }
    fi
    echo "$out"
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
    local install=false download=false dest=/tmp deb=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --install) install=true ;;
            --download) download=true ;;
            --dest) [ $# -ge 2 ] || usage 1; dest="$2"; shift ;;
            -h|--help) usage ;;
            -*) usage 1 ;;
            *) [ -z "$deb" ] || usage 1; deb="$1" ;;
        esac
        shift
    done
    if $download; then
        [ -z "$deb" ] || die "give a .deb path or --download, not both"
        deb="$(download_latest "$dest")"
    fi
    [ -n "$deb" ] || usage 1

    need_tools
    WORK="$(mktemp -d)"
    trap 'rm -rf "$WORK"' EXIT

    deb="$(fetch_deb "$deb" "$WORK")"
    echo "Source: $deb"
    echo "SHA256: $(sha256sum "$deb" | cut -d' ' -f1)"
    extract_deb "$deb" "$WORK"
    check_control "$WORK"

    # RPM versions cannot contain '-'.
    local version; version="$(control_field "$WORK/control/control" Version | tr '-' '_')"
    local rpm; rpm="$(build_rpm "$WORK" "$version")"
    [ -n "$rpm" ] || die "rpmbuild produced no package"
    mkdir -p "$DIST_DIR"
    cp "$rpm" "$DIST_DIR/"
    echo "Built: $DIST_DIR/$(basename "$rpm")"

    if $install; then
        sudo dnf install -y "$DIST_DIR/$(basename "$rpm")"
    fi
}

main "$@"
