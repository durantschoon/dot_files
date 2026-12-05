#!/usr/bin/env bash
# install-grok.sh -- make sure grok (xAI's Grok Build CLI) is on PATH, on
# whatever this machine is.  The agent-* verbs accept it as ENGINE grok
# (.agent-jobs.zsh: `grok --continue', `grok --resume ID').
#
# grok ships as one statically linked binary per platform (checked 1.0.104:
# linux-x86_64 is static-pie, linux-aarch64 is static), so unlike Claude Code
# and agy it needs no loader wrapper on Guix System.
#
# Why not just `curl -fsSL https://x.ai/cli/install.sh | bash'?  Three reasons,
# each measured against that script as published on 2026-12-05:
#
#   * Its last step appends a PATH/fpath/compinit block to ~/.zshrc (after
#     following the symlink to its target), a file this repo owns and Guix
#     Home generates read-only.  ~/.local/bin is already on PATH here, so
#     this script links grok there and edits no shell profile.
#   * It picks the build from `uname -m'.  In orb-guix that says x86_64 (an
#     amd64 userland under Rosetta) while the kernel is aarch64, so it would
#     install the translated build.  The official script corrects this on
#     macOS only; here the Linux kernel is asked directly
#     (/proc/sys/kernel/arch).  The same mismatch broke Codex's sandbox in
#     that container on 2026-10-07.
#   * It verifies nothing but that the download runs.  The release bucket
#     publishes an MD5 for every object (the x-goog-hash header), so this
#     script compares the download against it.  That catches a truncated or
#     corrupted download; it is not a signature and proves nothing about the
#     publisher.
#
# Everything else is the official layout, so `grok update' keeps working:
#
#   ~/.grok/downloads/grok-<platform>   the binary
#   ~/.grok/bin/grok, ~/.grok/bin/agent relative symlinks to it
#   ~/.grok/completions/{bash,zsh}/     generated, best effort
#   ~/.grok/config.toml                 [cli] installer = "internal", when the
#                                       file has no [cli] table yet
#   ~/.local/bin/grok                   symlink to ~/.grok/bin/grok
#
# Not linked into ~/.local/bin: `agent', the binary's second name.  It is in
# ~/.grok/bin for anyone who wants it; on PATH it would sit beside this
# repo's agent-* commands under a name that says nothing about whose it is.
#
# The Cursor CLI can take over the names grok and agent, recording that in
# <cursor config dir>/grok-switch.json.  The official installer parses that
# record; this one only checks that it exists, and then stops and points at
# the official installer rather than guess.
#
# Safe to re-run at any time: if the right build of grok already runs, it
# exits without touching anything.  --force reinstalls the current stable
# release.  GROK_INSTALL_PLATFORM overrides the detected platform
# (linux-x86_64, linux-aarch64, macos-x86_64, macos-aarch64).

set -euo pipefail

BASE_URL_PRIMARY="https://x.ai/cli"
BASE_URL_BUCKET="https://storage.googleapis.com/grok-build-public-artifacts/cli"
GROK_HOME="$HOME/.grok"
DOWNLOAD_DIR="$GROK_HOME/downloads"
GROK_BIN_DIR="$GROK_HOME/bin"
BIN_DIR="$HOME/.local/bin"

# Logs go to stderr so functions can return values on stdout.
log() { printf '==> %s\n' "$*" >&2; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

# The platform name in the release file names, e.g. linux-aarch64.
release_platform() {
    local os machine
    if [ -n "${GROK_INSTALL_PLATFORM:-}" ]; then
        case "$GROK_INSTALL_PLATFORM" in
            linux-x86_64|linux-aarch64|macos-x86_64|macos-aarch64) ;;
            *) die "GROK_INSTALL_PLATFORM='$GROK_INSTALL_PLATFORM' is not one of linux-x86_64, linux-aarch64, macos-x86_64, macos-aarch64" ;;
        esac
        printf '%s\n' "$GROK_INSTALL_PLATFORM"
        return 0
    fi
    case "$(uname -s)" in
        Darwin) os=macos ;;
        Linux)  os=linux ;;
        *)      die "unhandled OS: $(uname -s) (native Windows: see 'make install-grok')" ;;
    esac
    machine="$(uname -m)"
    # uname answers for the userland it runs in, which under Rosetta is not
    # the machine.  Linux 6.1+ says what the kernel is; macOS says whether the
    # CPU is Apple Silicon.
    if [ "$os" = linux ] && [ -r /proc/sys/kernel/arch ]; then
        machine="$(cat /proc/sys/kernel/arch)"
    elif [ "$os" = macos ] && [ "$machine" = x86_64 ]; then
        local sysctl_bin
        sysctl_bin="$(command -v sysctl || echo /usr/sbin/sysctl)"
        [ "$("$sysctl_bin" -n hw.optional.arm64 2>/dev/null)" = 1 ] && machine=arm64
    fi
    case "$machine" in
        x86_64|amd64)  printf '%s-x86_64\n' "$os" ;;
        arm64|aarch64) printf '%s-aarch64\n' "$os" ;;
        *)             die "unsupported architecture: $machine" ;;
    esac
}

# The MD5 of a file, in hex.
md5_hex() {
    if command -v md5sum >/dev/null 2>&1; then
        md5sum "$1" | cut -d' ' -f1
    elif command -v md5 >/dev/null 2>&1; then
        md5 -q "$1"
    else
        openssl md5 "$1" | sed 's/^.*= *//'
    fi
}

# The MD5 the release bucket publishes for URL, in hex; empty when it
# publishes none (the header is base64 of the 16 raw bytes).
published_md5_hex() {
    local b64
    b64="$(curl -fsSL --head "$1" 2>/dev/null | tr -d '\r' \
        | sed -n 's/^[Xx]-[Gg]oog-[Hh]ash: md5=//p' | head -n1)" || true
    [ -n "$b64" ] || return 0
    { printf '%s' "$b64" | base64 -d 2>/dev/null || printf '%s' "$b64" | base64 -D 2>/dev/null; } \
        | od -An -v -tx1 | tr -d ' \n'
}

# Download the stable release for PLATFORM, verify it, and put it at
# DOWNLOAD_DIR/grok-PLATFORM.  Prints the version on stdout.
download_release() {
    local platform="$1" base version name ext url staging want got
    base="$BASE_URL_PRIMARY"
    version="$(curl -fsSL "$base/stable" 2>/dev/null | tr -d '\r' | head -n1 | tr -d '[:space:]')" || true
    if [ -z "$version" ]; then
        base="$BASE_URL_BUCKET"
        version="$(curl -fsSL "$base/stable" 2>/dev/null | tr -d '\r' | head -n1 | tr -d '[:space:]')" || true
    fi
    [ -n "$version" ] || die "could not fetch the stable version from $BASE_URL_PRIMARY/stable or $BASE_URL_BUCKET/stable"
    [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9._]+)?$ ]] || die "unexpected version string: '$version'"

    name="grok-$version-$platform"
    ext=""
    command -v gzip >/dev/null 2>&1 && ext=".gz"
    url="$base/$name$ext"

    staging="$(mktemp -d)"
    # Expanded now, not at exit: $staging is local to this function.
    # shellcheck disable=SC2064
    trap "rm -rf '$staging'" EXIT

    log "downloading Grok Build CLI $version ($platform)"
    curl -fsSL -o "$staging/payload" "$url" \
        || die "download failed: $url (is grok published for $platform?)"

    # The published hash is always asked of the bucket itself, also when the
    # download came through x.ai, which fronts the same objects.
    want="$(published_md5_hex "$BASE_URL_BUCKET/$name$ext")"
    if [ -n "$want" ]; then
        got="$(md5_hex "$staging/payload")"
        [ "$got" = "$want" ] \
            || die "checksum mismatch for $name$ext (published $want, downloaded $got) -- not installing"
        log "checksum verified against the release bucket"
    else
        log "warning: the release bucket published no MD5 for $name$ext; installing unverified, as the official installer does"
    fi

    if [ -n "$ext" ]; then
        gzip -dc "$staging/payload" > "$staging/grok" || die "could not decompress $name$ext"
    else
        mv "$staging/payload" "$staging/grok"
    fi
    chmod 755 "$staging/grok"
    # An empty or truncated file must not replace a working install.
    if ! { [ -s "$staging/grok" ] && "$staging/grok" --version </dev/null >/dev/null 2>&1; }; then
        die "the downloaded grok does not run on this machine; keeping whatever was installed"
    fi

    mkdir -p "$DOWNLOAD_DIR"
    mv -f "$staging/grok" "$DOWNLOAD_DIR/grok-$platform.tmp.$$"
    mv -f "$DOWNLOAD_DIR/grok-$platform.tmp.$$" "$DOWNLOAD_DIR/grok-$platform"
    printf '%s\n' "$version"
}

# The Cursor CLI's switch record, where its getConfigDir() would put it.
cursor_switch_record() {
    local dir
    if [ -n "${CURSOR_CONFIG_DIR:-}" ]; then
        dir="$CURSOR_CONFIG_DIR"
    elif [ -n "${XDG_CONFIG_HOME:-}" ]; then
        dir="$XDG_CONFIG_HOME/cursor"
    else
        dir="$HOME/.cursor"
    fi
    printf '%s/grok-switch.json\n' "$dir"
}

# Record how grok was installed, as the official installer does, so that
# `grok update' treats this as an install it may update.  A config that
# already has a [cli] table is the user's and is left alone.
record_installer() {
    local config="$GROK_HOME/config.toml"
    if [ ! -f "$config" ]; then
        printf '[cli]\ninstaller = "internal"\n' > "$config"
    elif ! grep -q '^\[cli\]' "$config"; then
        printf '\n[cli]\ninstaller = "internal"\n' >> "$config"
    fi
}

# True when the build for PLATFORM is installed, runs, and is what both
# names on PATH lead to.  A grok that runs but is another build (the
# official installer's Rosetta pick, or a self-update that re-detected the
# architecture) is not "already installed".
grok_already_works() {
    local platform="$1" binary="$DOWNLOAD_DIR/grok-$1"
    [ -x "$binary" ] || return 1
    [ "$GROK_BIN_DIR/grok" -ef "$binary" ] || return 1
    [ "$BIN_DIR/grok" -ef "$binary" ] || return 1
    "$BIN_DIR/grok" --version </dev/null >/dev/null 2>&1
}

main() {
    local platform version record
    platform="$(release_platform)"
    if [ "${1:-}" != --force ] && grok_already_works "$platform"; then
        log "grok already installed: $("$BIN_DIR/grok" --version </dev/null 2>&1 | head -n1) ($platform)"
        return 0
    fi
    command -v curl >/dev/null 2>&1 || die "curl is required (guix/brew/apt install curl)"

    record="$(cursor_switch_record)"
    [ ! -e "$record" ] || die "the Cursor CLI's switch record $record exists, so the Cursor CLI may own the names grok and agent. The official installer reads that record: curl -fsSL https://x.ai/cli/install.sh | bash (it also edits your shell profile). Delete the record if the Cursor CLI is no longer installed."

    if [ -e "$BIN_DIR/grok" ] && [ ! "$BIN_DIR/grok" -ef "$DOWNLOAD_DIR/grok-$platform" ]; then
        log "replacing the grok on PATH, which is not the $platform build"
    fi

    version="$(download_release "$platform")"

    mkdir -p "$GROK_BIN_DIR" "$BIN_DIR"
    # Relative, as the official installer makes them: they survive a bind
    # mount of ~/.grok under another $HOME.
    ln -sf "../downloads/grok-$platform" "$GROK_BIN_DIR/grok"
    ln -sf "../downloads/grok-$platform" "$GROK_BIN_DIR/agent"
    ln -sf "$GROK_BIN_DIR/grok" "$BIN_DIR/grok"

    mkdir -p "$GROK_HOME/completions/bash" "$GROK_HOME/completions/zsh"
    "$GROK_BIN_DIR/grok" completions bash > "$GROK_HOME/completions/bash/grok.bash" 2>/dev/null || true
    "$GROK_BIN_DIR/grok" completions zsh  > "$GROK_HOME/completions/zsh/_grok"     2>/dev/null || true
    record_installer

    log "verifying: grok --version"
    "$BIN_DIR/grok" --version </dev/null >&2 || die "grok $version installed but does not run"

    case ":$PATH:" in
        *":$BIN_DIR:"*) ;;
        *) log "reminder: open a new shell (.zshrc puts ~/.local/bin on PATH)" ;;
    esac
    log "run 'grok login' once to sign in; 'grok update' updates it in place"
}

main "$@"
