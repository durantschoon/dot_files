#!/bin/bash

PROTON_APP="Proton Drive"
ESPANSO_APP="Espanso"

log() {
  echo "$(date '+%Y-%m-%d %H:%M:%S') $*"
}

# Force-hydrate a possibly-dataless Proton Drive file and echo its contents.
#
# Proton Drive (like iCloud) can leave a synced file as a metadata-only
# placeholder whose reads return empty until the FileProvider downloads it on
# demand. Reading the file is what triggers materialization, so retry a few
# times to give the download a chance to complete before giving up. Returns
# non-zero (and echoes nothing) if the file is still empty after retries.
#
# When cat itself fails, the reason is left in READ_ERROR and retrying stops:
# a permission denial does not clear by waiting. Under launchd the most likely
# one is "Operation not permitted", macOS privacy (TCC) refusing the agent's
# bash access to ~/ProtonDrive. That once hid behind the "empty or dataless"
# message for days (2026-12-03 to 12-04) because stderr went to /dev/null.
READ_ERROR=""
read_hydrated() {
    local file="$1" content _
    local sleep_secs="${ESPANSO_HYDRATE_SLEEP:-2}"
    READ_ERROR=""
    for _ in 1 2 3 4 5; do
        if ! content="$(cat "$file" 2>&1)"; then
            READ_ERROR="$content"
            return 1
        fi
        if [[ -n "$content" ]]; then
            printf '%s' "$content"
            return 0
        fi
        sleep "$sleep_secs"
    done
    return 1
}

# Convert ps -o etime= ([[DD-]HH:]MM:SS) to integer seconds.
etime_to_seconds() {
    local raw="$1" days=0 rest a b c hours=0 mins=0 secs=0
    raw="${raw#"${raw%%[![:space:]]*}"}"
    raw="${raw%"${raw##*[![:space:]]}"}"
    [[ -n "$raw" ]] || return 1
    if [[ "$raw" == *-* ]]; then
        days="${raw%%-*}"
        rest="${raw#*-}"
    else
        rest="$raw"
    fi
    IFS=':' read -r a b c <<< "$rest"
    if [[ -n "$c" ]]; then
        hours="$a"; mins="$b"; secs="$c"
    elif [[ -n "$b" ]]; then
        mins="$a"; secs="$b"
    else
        return 1
    fi
    case "$days$hours$mins$secs" in
        ''|*[!0-9]*) return 1 ;;
    esac
    echo $(( 10#$days * 86400 + 10#$hours * 3600 + 10#$mins * 60 + 10#$secs ))
}

# Inspect this user's Espanso service processes and the current GUI session
# anchors (WindowServer, loginwindow, MenuBarAgent) from one ps snapshot.
#
# Sets:
#   ESPANSO_PIDS          space-separated PIDs of this user's Espanso service
#   ESPANSO_HAS_DAEMON    1 if `espanso daemon` is running for this user
#   ESPANSO_HAS_WORKER    1 if `espanso worker` is running for this user
#   ESPANSO_OLDEST_AGE    age in seconds of the oldest Espanso service process
#   ESPANSO_YOUNGEST_AGE  age in seconds of the youngest Espanso service process
#   SESSION_ANCHOR_NAME   youngest active GUI session anchor
#   SESSION_ANCHOR_AGE    age in seconds of that anchor
inspect_espanso_and_session() {
    local my_uid="${ESPANSO_UID:-$(id -u)}"
    local pid uid etime cmd age anchor matched

    ESPANSO_PIDS=""
    ESPANSO_HAS_DAEMON=0
    ESPANSO_HAS_WORKER=0
    ESPANSO_OLDEST_AGE=""
    ESPANSO_YOUNGEST_AGE=""
    SESSION_ANCHOR_NAME=""
    SESSION_ANCHOR_AGE=""

    while read -r pid uid etime cmd; do
        [[ -n "$pid" && -n "$uid" && -n "$etime" && -n "$cmd" ]] || continue
        age="$(etime_to_seconds "$etime")" || continue

        anchor=""
        case "$cmd" in
            */WindowServer|*/WindowServer\ *|WindowServer|WindowServer\ *)
                anchor="WindowServer" ;;
            */loginwindow|*/loginwindow\ *|loginwindow|loginwindow\ *)
                [[ "$uid" == "$my_uid" ]] && anchor="loginwindow" ;;
            */MenuBarAgent|*/MenuBarAgent\ *|MenuBarAgent|MenuBarAgent\ *)
                [[ "$uid" == "$my_uid" ]] && anchor="MenuBarAgent" ;;
        esac
        if [[ -n "$anchor" ]]; then
            if [[ -z "$SESSION_ANCHOR_AGE" || "$age" -lt "$SESSION_ANCHOR_AGE" ]]; then
                SESSION_ANCHOR_AGE="$age"
                SESSION_ANCHOR_NAME="$anchor"
            fi
            continue
        fi

        # Match only this user's Espanso service processes (not other users
        # under Fast User Switching, and not short-lived CLI invocations like
        # `espanso status` or `espanso log`).
        [[ "$uid" == "$my_uid" ]] || continue
        matched=0
        case "$cmd" in
            */espanso\ daemon|*/espanso\ daemon\ *|espanso\ daemon|espanso\ daemon\ *)
                ESPANSO_HAS_DAEMON=1
                matched=1 ;;
            */espanso\ worker|*/espanso\ worker\ *|espanso\ worker|espanso\ worker\ *)
                ESPANSO_HAS_WORKER=1
                matched=1 ;;
            */Espanso.app/Contents/MacOS/espanso|*/espanso\ launcher|*/espanso\ launcher\ *|espanso\ launcher|espanso\ launcher\ *)
                matched=1 ;;
        esac
        if [[ "$matched" -eq 1 ]]; then
            ESPANSO_PIDS="${ESPANSO_PIDS:+$ESPANSO_PIDS }$pid"
            if [[ -z "$ESPANSO_OLDEST_AGE" || "$age" -gt "$ESPANSO_OLDEST_AGE" ]]; then
                ESPANSO_OLDEST_AGE="$age"
            fi
            if [[ -z "$ESPANSO_YOUNGEST_AGE" || "$age" -lt "$ESPANSO_YOUNGEST_AGE" ]]; then
                ESPANSO_YOUNGEST_AGE="$age"
            fi
        fi
    done < <(ps -ax -o pid=,uid=,etime=,command= 2>/dev/null)
}

# Terminate stale or broken Espanso processes directly rather than via
# `espanso stop`, which can hang talking to an orphaned pre-WindowServer daemon.
kill_espanso_pids() {
    local kill_bin="${ESPANSO_KILL_BIN:-kill}"
    local wait_secs="${ESPANSO_KILL_WAIT:-3}"
    local pids=("$@")
    local i=0 pid alive

    [[ "${#pids[@]}" -gt 0 ]] || return 0
    "$kill_bin" "${pids[@]}" 2>/dev/null || true

    while [[ "$i" -lt "$wait_secs" ]]; do
        alive=0
        for pid in "${pids[@]}"; do
            if "$kill_bin" -0 "$pid" 2>/dev/null; then
                alive=1
                break
            fi
        done
        [[ "$alive" -eq 0 ]] && return 0
        sleep 1
        i=$((i + 1))
    done

    alive=0
    for pid in "${pids[@]}"; do
        if "$kill_bin" -0 "$pid" 2>/dev/null; then
            alive=1
            break
        fi
    done
    if [[ "$alive" -eq 1 ]]; then
        log "Stale Espanso did not exit on SIGTERM; sending SIGKILL (${pids[*]})"
        "$kill_bin" -9 "${pids[@]}" 2>/dev/null || true
        sleep 1
    fi
}

# Lightweight YAML sanity check. Prints nothing and returns 0 when the file
# parses cleanly; prints the parser's error and returns non-zero otherwise.
# Uses the system Ruby, which is always present and independent of the user's
# PATH (important under launchd); passes silently if no parser is available.
validate_yaml() {
    local file="$1"
    if [[ -x /usr/bin/ruby ]]; then
        /usr/bin/ruby -ryaml -e 'begin; YAML.load_file(ARGV[0]); rescue => e; STDERR.puts e.message; exit 1; end' "$file" 2>&1
        return $?
    fi
    return 0
}

# Proton-backed Espanso config path.
#
# The CloudStorage mount is named ProtonDrive-<account address>-folder, so it
# is discovered by glob rather than hardcoded -- this repo is public and the
# account address does not belong in it. Override either of:
#
#   ESPANSO_CONFIG_PATH  full path to the espanso config dir
#   PROTON_DRIVE_DIR     the ProtonDrive-<account>-folder mount root
#
# (set them in ~/.shared.zshenv, which is not tracked here).
find_proton_dir() {
  local candidate
  for candidate in "$HOME"/Library/CloudStorage/ProtonDrive-*-folder; do
    if [[ -d "$candidate" ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

if [[ -z "${ESPANSO_CONFIG_PATH:-}" ]]; then
  PROTON_DRIVE_DIR="${PROTON_DRIVE_DIR:-$(find_proton_dir)}"
  # Empty if no mount was found; handled by the dir check below.
  ESPANSO_CONFIG_PATH="${PROTON_DRIVE_DIR:+$PROTON_DRIVE_DIR/espanso}"
fi
SENTINEL_FILE="${ESPANSO_CONFIG_PATH:+$ESPANSO_CONFIG_PATH/match/base.yml}"

gui_app_running() {
  local app_name="$1"
  osascript -e "tell application \"System Events\" to (name of processes) contains \"$app_name\"" 2>/dev/null
}

if [[ "$(gui_app_running "$PROTON_APP")" != "true" ]]; then
  log "Launching Proton Drive"
  open -a "$PROTON_APP"
  exit 0
fi

# 1. Directory exists
if [[ -z "$ESPANSO_CONFIG_PATH" ]]; then
    log "No ProtonDrive-*-folder mount found (set PROTON_DRIVE_DIR to override)"
    exit 0
fi

if [[ ! -d "$ESPANSO_CONFIG_PATH" ]]; then
    log "Config dir not available yet"
    exit 0
fi

# 2. Directory readable
if [[ ! -r "$ESPANSO_CONFIG_PATH" ]]; then
    log "Config dir not readable yet"
    exit 0
fi

# 3. Sentinel file exists
if [[ ! -e "$SENTINEL_FILE" ]]; then
    log "Sentinel file not ready yet"
    exit 0
fi

# 4. Sentinel file readable
if [[ ! -r "$SENTINEL_FILE" ]]; then
    log "Sentinel file not readable yet"
    exit 0
fi

# 5. Ensure Espanso is running and attached to the current GUI session
STALE_GRACE_SECONDS="${ESPANSO_STALE_GRACE_SECONDS:-60}"
STARTUP_GRACE_SECONDS="${ESPANSO_STARTUP_GRACE_SECONDS:-30}"

inspect_espanso_and_session

need_launch=0
if [[ -z "$ESPANSO_PIDS" ]]; then
    need_launch=1
elif [[ -n "$SESSION_ANCHOR_AGE" && "$ESPANSO_OLDEST_AGE" -gt $(( SESSION_ANCHOR_AGE + STALE_GRACE_SECONDS )) ]]; then
    # An Espanso process older than WindowServer/loginwindow/MenuBarAgent survived
    # a GUI session restart: its menu bar icon and keyboard event tap belong to
    # the dead session, and its socket blocks a new instance from starting.
    log "Espanso (pids: ${ESPANSO_PIDS}, age ${ESPANSO_OLDEST_AGE}s) predates current ${SESSION_ANCHOR_NAME} (age ${SESSION_ANCHOR_AGE}s); restarting"
    read -r -a espanso_pid_arr <<< "$ESPANSO_PIDS"
    kill_espanso_pids "${espanso_pid_arr[@]}"
    need_launch=1
elif [[ "$ESPANSO_HAS_DAEMON" -eq 0 || "$ESPANSO_HAS_WORKER" -eq 0 ]]; then
    if [[ "$ESPANSO_YOUNGEST_AGE" -lt "$STARTUP_GRACE_SECONDS" ]]; then
        log "Espanso is starting up (daemon=${ESPANSO_HAS_DAEMON}, worker=${ESPANSO_HAS_WORKER}, age ${ESPANSO_YOUNGEST_AGE}s); waiting"
        exit 0
    fi
    log "Espanso is unhealthy (daemon=${ESPANSO_HAS_DAEMON}, worker=${ESPANSO_HAS_WORKER}, pids: ${ESPANSO_PIDS}, age ${ESPANSO_YOUNGEST_AGE}s); restarting"
    read -r -a espanso_pid_arr <<< "$ESPANSO_PIDS"
    kill_espanso_pids "${espanso_pid_arr[@]}"
    need_launch=1
else
    log "Espanso already running"
    exit 0
fi

if [[ "$need_launch" -eq 1 ]]; then
    config_link_base="$HOME/.espanso_config_link/match/base.yml"
    skip_yaml_check=0

    # Force-hydrate the config before trusting the readiness check: a dataless
    # Proton placeholder reads as empty and would otherwise block startup forever.
    if ! read_hydrated "$config_link_base" >/dev/null; then
        if [[ -n "$READ_ERROR" ]]; then
            case "$READ_ERROR" in
                *"Operation not permitted"*)
                    # Under launchd, /bin/bash may lack Full Disk Access to the
                    # Proton Drive folder even though Espanso.app itself can read
                    # it. Warn, skip the bash-side pre-checks, and still launch
                    # Espanso so it stays running.
                    log "WARNING: cannot read $config_link_base: $READ_ERROR"
                    log "  macOS privacy (TCC) is denying this agent's bash access to the Proton Drive folder."
                    log "  Skipping bash-side hydration/YAML pre-check and launching Espanso anyway (grant Full Disk"
                    log "  Access to /bin/bash in System Settings > Privacy & Security to enable pre-launch checks)."
                    skip_yaml_check=1 ;;
                *)
                    log "ERROR: cannot read $config_link_base: $READ_ERROR"
                    exit 0 ;;
            esac
        else
            log "Config link base.yml not ready yet (empty or dataless placeholder)"
            exit 0
        fi
    fi

    # Catch a bad edit early: a YAML error makes espanso silently skip the whole
    # match group (0 matches). Warn loudly but still launch so any other valid
    # configs continue to load.
    if [[ "$skip_yaml_check" -eq 0 ]]; then
        if ! yaml_error="$(validate_yaml "$config_link_base")"; then
            log "WARNING: base.yml has invalid YAML; espanso will skip it (0 matches from it):"
            log "  ${yaml_error}"
        fi
    fi

    log "Launching Espanso"
    open -a "$ESPANSO_APP"
fi
