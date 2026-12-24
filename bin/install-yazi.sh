#!/usr/bin/env bash
# install-yazi.sh -- make sure yazi (terminal file manager) and its `ya'
# helper are on PATH, on whatever this machine is, and say which of the
# preview helpers it uses are missing.
#
# Per platform:
#
#   * macOS: Homebrew (bin/brew-ensure), formula plus the media stack yazi
#     previews with.  brew-ensure skips what is installed and records what
#     it cannot install for another account's Homebrew.
#   * Linux (Guix System, Guix Home on foreign distros, Ubuntu/Debian, WSL):
#     Guix does not package yazi (checked 2026-12-24), so this downloads the
#     static musl release from GitHub into ~/.local/bin.  The architecture is
#     asked of the kernel (/proc/sys/kernel/arch), not `uname -m', for the
#     same Rosetta reason as bin/install-grok.sh.  The zip is checked against
#     the sha256 digest the GitHub API publishes for the release asset; that
#     catches a truncated or corrupted download, it is not a signature.
#     The preview helpers come from %base-packages in home/common.scm.
#     resvg (SVG previews) is not in Guix either; its Linux release is
#     dynamically linked against glibc, so it is installed only where the
#     standard loader (/lib64/ld-linux-x86-64.so.2, /lib/ld-linux-aarch64.so.1)
#     exists: foreign distros yes, Guix System no (there it is reported as
#     missing and SVGs show no preview).
#   * Termux: `pkg install yazi'.
#
# Safe to re-run: if yazi already runs it only reports the helpers.  --force
# reinstalls the latest release.  YAZI_INSTALL_TARGET overrides the detected
# target triple (e.g. aarch64-unknown-linux-musl); YAZI_RELEASE_API overrides
# the release metadata URL (tests); RESVG_RELEASE_API and RESVG_LOADER the
# same for resvg.

set -euo pipefail

RELEASE_API="${YAZI_RELEASE_API:-https://api.github.com/repos/sxyazi/yazi/releases/latest}"
BIN_DIR="$HOME/.local/bin"
RESVG_RELEASE_API="${RESVG_RELEASE_API:-https://api.github.com/repos/linebender/resvg/releases/latest}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# The commands yazi's default previewers and openers shell out to.  Missing
# ones only cost the matching preview (no video thumbnails without ffmpeg).
# A|B means either name will do (yazi tries 7zz, then 7z; Guix ships 7z).
HELPERS="file ffmpeg 7zz|7z jq pdftoppm fd rg fzf zoxide chafa resvg"

log() { printf '==> %s\n' "$*" >&2; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

yazi_already_works() {
    local candidate
    for candidate in "$(command -v yazi 2>/dev/null || true)" "$BIN_DIR/yazi"; do
        [ -n "$candidate" ] || continue
        [ -x "$candidate" ] || continue
        "$candidate" --version >/dev/null 2>&1 && return 0
    done
    return 1
}

# The Rust target triple of the release to download.
release_target() {
    if [ -n "${YAZI_INSTALL_TARGET:-}" ]; then
        printf '%s\n' "$YAZI_INSTALL_TARGET"
        return 0
    fi
    local machine
    machine="$(uname -m)"
    [ -r /proc/sys/kernel/arch ] && machine="$(cat /proc/sys/kernel/arch)"
    case "$machine" in
        x86_64|amd64)  echo x86_64-unknown-linux-musl ;;
        arm64|aarch64) echo aarch64-unknown-linux-musl ;;
        *)             die "unsupported architecture: $machine" ;;
    esac
}

# From release JSON on stdin, print "URL SHA256" for the asset named $1.
asset_url_and_digest() {
    local name="$1"
    if command -v jq >/dev/null 2>&1; then
        jq -r --arg n "$name" \
            '.assets[] | select(.name == $n) | "\(.browser_download_url) \(.digest // "" | sub("^sha256:"; ""))"'
    elif command -v python3 >/dev/null 2>&1; then
        python3 -I -c '
import json, sys
for a in json.load(sys.stdin)["assets"]:
    if a["name"] == sys.argv[1]:
        print(a["browser_download_url"], (a.get("digest") or "").removeprefix("sha256:"))
' "$name"
    else
        die "jq or python3 is needed to read the release metadata"
    fi
}

sha256_hex() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | cut -d' ' -f1
    else
        shasum -a 256 "$1" | cut -d' ' -f1
    fi
}

# Extract zip $1 into directory $2.
unzip_to() {
    if command -v unzip >/dev/null 2>&1; then
        unzip -q -o "$1" -d "$2"
    elif command -v python3 >/dev/null 2>&1; then
        python3 -I -m zipfile -e "$1" "$2"
    else
        die "unzip or python3 is needed to unpack the release"
    fi
}

# The machine name in resvg's release files (resvg-linux-x86_64.tar.gz).
kernel_machine() {
    local machine
    machine="$(uname -m)"
    [ -r /proc/sys/kernel/arch ] && machine="$(cat /proc/sys/kernel/arch)"
    case "$machine" in
        amd64) echo x86_64 ;;
        arm64) echo aarch64 ;;
        *)     echo "$machine" ;;
    esac
}

# The FHS glibc loader the resvg release needs, or nothing.
fhs_loader() {
    if [ -n "${RESVG_LOADER+set}" ]; then
        [ -n "$RESVG_LOADER" ] && [ -e "$RESVG_LOADER" ] && echo "$RESVG_LOADER"
        return 0
    fi
    case "$1" in
        x86_64)  [ -e /lib64/ld-linux-x86-64.so.2 ] && echo /lib64/ld-linux-x86-64.so.2 ;;
        aarch64) [ -e /lib/ld-linux-aarch64.so.1 ] && echo /lib/ld-linux-aarch64.so.1 ;;
    esac
    return 0
}

# Install resvg into BIN_DIR.  Never fatal: SVG previews are optional.
install_resvg() {
    local machine name staging line url want got
    machine="$(kernel_machine)"
    case "$machine" in x86_64|aarch64) ;; *) log "resvg: no release for $machine; skipped"; return 0 ;; esac
    if [ -z "$(fhs_loader "$machine")" ]; then
        log "resvg: skipped -- its release needs the glibc loader at /lib64 or /lib, which this system (Guix System?) lacks; SVGs get no preview"
        return 0
    fi
    name="resvg-linux-$machine.tar.gz"
    staging="$(mktemp -d)"
    line="$(curl -fsSL "$RESVG_RELEASE_API" | asset_url_and_digest "$name")" || line=""
    if [ -z "$line" ]; then
        log "warning: could not find $name in $RESVG_RELEASE_API; resvg not installed"
        rm -rf "$staging"; return 0
    fi
    url="${line%% *}"; want="${line#* }"
    log "downloading $url"
    if ! curl -fsSL -o "$staging/$name" "$url"; then
        log "warning: download failed: $url; resvg not installed"
        rm -rf "$staging"; return 0
    fi
    if [ -n "$want" ]; then
        got="$(sha256_hex "$staging/$name")"
        if [ "$got" != "$want" ]; then
            log "warning: sha256 mismatch for $name (got $got, release says $want); resvg not installed"
            rm -rf "$staging"; return 0
        fi
    fi
    if ! tar -xzf "$staging/$name" -C "$staging" resvg 2>/dev/null; then
        log "warning: $name has no resvg binary; not installed"
        rm -rf "$staging"; return 0
    fi
    mkdir -p "$BIN_DIR"
    install -m 0755 "$staging/resvg" "$BIN_DIR/resvg"
    rm -rf "$staging"
    log "resvg $("$BIN_DIR/resvg" --version 2>/dev/null || echo '(installed, but does not run)') in $BIN_DIR"
}

install_linux_release() {
    command -v curl >/dev/null 2>&1 || die "curl is required"
    local target name staging line url want got dir
    target="$(release_target)"
    name="yazi-$target.zip"
    staging="$(mktemp -d)"
    # Expanded now: $staging is local.
    # shellcheck disable=SC2064
    trap "rm -rf '$staging'" EXIT

    log "reading the latest yazi release ($RELEASE_API)"
    line="$(curl -fsSL "$RELEASE_API" | asset_url_and_digest "$name")" \
        || die "could not read release metadata from $RELEASE_API"
    [ -n "$line" ] || die "the latest release has no asset named $name"
    url="${line%% *}"
    want="${line#* }"

    log "downloading $url"
    curl -fsSL -o "$staging/$name" "$url" || die "download failed: $url"
    if [ -n "$want" ]; then
        got="$(sha256_hex "$staging/$name")"
        [ "$got" = "$want" ] || die "sha256 mismatch for $name: got $got, release says $want"
        log "sha256 matches the release digest"
    else
        log "warning: the release publishes no digest for $name; not verified"
    fi

    unzip_to "$staging/$name" "$staging/x"
    dir="$staging/x/yazi-$target"
    [ -x "$dir/yazi" ] || die "$name does not contain yazi"
    [ -x "$dir/ya" ] || die "$name does not contain ya"
    mkdir -p "$BIN_DIR"
    install -m 0755 "$dir/yazi" "$BIN_DIR/yazi"
    install -m 0755 "$dir/ya" "$BIN_DIR/ya"
    "$BIN_DIR/yazi" --version >&2 || die "yazi installed but does not run"
}

report_helpers() {
    local missing="" h
    local alt found
    for h in $HELPERS; do
        found=""
        for alt in ${h//|/ }; do
            command -v "$alt" >/dev/null 2>&1 && found=1
        done
        [ -n "$found" ] || missing="$missing ${h%%|*}"
    done
    if [ -z "$missing" ]; then
        log "yazi preview helpers: all present"
        return 0
    fi
    log "yazi preview helpers missing:$missing"
    if [ -d "$HOME/.guix-home" ] || command -v guix >/dev/null 2>&1; then
        log "  they are in %base-packages; run 'make apply-guix-packages'"
    elif command -v apt-get >/dev/null 2>&1; then
        log "  e.g. sudo apt-get install ffmpeg 7zip jq poppler-utils fd-find ripgrep fzf zoxide chafa file"
    fi
}

main() {
    if [ -n "${TERMUX_VERSION:-}" ] || [ "$(uname -o 2>/dev/null || true)" = Android ]; then
        command -v yazi >/dev/null 2>&1 || pkg install -y yazi ffmpeg 7zip jq poppler fd ripgrep fzf zoxide chafa
        return 0
    fi

    if [ "$(uname -s)" = Darwin ]; then
        "$HERE/brew-ensure" yazi ffmpeg sevenzip jq poppler fd ripgrep fzf zoxide imagemagick chafa resvg
        return 0
    fi

    if [ "${1:-}" != --force ] && yazi_already_works; then
        log "yazi already installed: $(PATH="$BIN_DIR:$PATH" yazi --version 2>&1 | head -n1)"
    else
        install_linux_release
    fi
    if [ "${1:-}" = --force ]; then
        install_resvg
    elif ! command -v resvg >/dev/null 2>&1 && [ ! -x "$BIN_DIR/resvg" ]; then
        install_resvg
    fi
    report_helpers

    case ":$PATH:" in
        *":$BIN_DIR:"*) ;;
        *) log "reminder: open a new shell (.zshrc puts ~/.local/bin on PATH)" ;;
    esac
}

main "$@"
