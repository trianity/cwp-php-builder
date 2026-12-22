# Logging: run id and the line format "ISO-time level phase message".
# shellcheck shell=bash
#
# Contract (architecture §6, AC-35): every line is
#   <UTC time, ISO 8601, seconds> <DEBUG|INFO|WARN|ERROR> <phase> <message>
# on a single line, with control characters escaped and credentials
# redacted. External command output goes to the log file only, through the
# same filter before it is written; on failure its last 40 (filtered) lines
# are echoed to stderr.
#
# A persistent log file is opened only by authorized mutating operations,
# after they hold the operation lock (lib/lock.sh). The read-only check
# never opens one: its report goes to stdout and its diagnostics to stderr.

CPB_LOG_FILE=''
readonly CPB_LOG_TAIL_LINES=40
readonly CPB_LOG_PHASE_RE="^[${CPB_LOWER}${CPB_DIGIT}_-]{1,32}\$"
# cpb_run_id: <UTC yyyymmddThhmmssZ>-<pid>-<8 hex>
cpb_run_id() {
    local stamp hex
    TZ=UTC0 printf -v stamp '%(%Y%m%dT%H%M%SZ)T' -1
    printf -v hex '%04x%04x' "$((RANDOM ^ (BASHPID & 0xffff)))" "${RANDOM}"
    printf '%s-%s-%s\n' "${stamp}" "$$" "${hex}"
}

# _cpb_log_sanitize <text>: one line, escaped controls, redacted secrets
# (cpb_sanitize in lib/util.sh, which documents the supported forms).
_cpb_log_sanitize() {
    cpb_sanitize "$1"
}

# _cpb_log_filter: copy stdin to stdout line by line, sanitized; lines of a
# private key block are dropped up to its END line. A line that ends
# inside a secret value (an open quote, or a key whose value follows) is
# held and joined with the next lines until the value ends, then
# sanitized as one record; past CPB_REDACT_CARRY_LINES or
# CPB_REDACT_CARRY_BYTES the rest of the stream is withheld. A last line
# without a newline is kept. Nothing raw is written anywhere.
_cpb_log_filter() {
    local line clean inkey=0 carry='' held=0
    while IFS= read -r line || [[ -n "${line}" ]]; do
        if ((inkey == 1)); then
            [[ "${line}" =~ -----END\ [A-Z0-9\ ]*PRIVATE\ KEY----- ]] && inkey=0
            continue
        fi
        if ((held == 0)) && [[ "${line}" =~ ${CPB_SECRET_PEM_RE} ]]; then
            printf '%s\n' '<redacted private key>'
            [[ "${line}" =~ -----END\ [A-Z0-9\ ]*PRIVATE\ KEY----- ]] || inkey=1
            continue
        fi
        if ((held > 0)); then
            carry+=$'\n'"${line}"
        else
            carry="${line}"
        fi
        held=$((held + 1))
        if cpb_secret_open "${carry}"; then
            if ((held < CPB_REDACT_CARRY_LINES && ${#carry} < CPB_REDACT_CARRY_BYTES)); then
                continue
            fi
            printf '%s\n' '<redacted: a secret value does not end; the rest of this output is withheld>'
            cat >/dev/null
            return 0
        fi
        cpb_sanitize_to clean "${carry}"
        printf '%s\n' "${clean}"
        carry='' held=0
    done
    if ((held > 0)); then
        cpb_sanitize_to clean "${carry}"
        printf '%s\n' "${clean}"
    fi
}

# cpb_log_line <level> <phase> <message...>: print one formatted line.
cpb_log_line() {
    local level="$1" phase="$2" stamp
    shift 2
    case "${level}" in
    DEBUG | INFO | WARN | ERROR) ;;
    *) return 2 ;;
    esac
    [[ "${phase}" =~ ${CPB_LOG_PHASE_RE} ]] || return 2
    TZ=UTC0 printf -v stamp '%(%Y-%m-%dT%H:%M:%SZ)T' -1
    printf '%s %s %s %s\n' "${stamp}" "${level}" "${phase}" "$(_cpb_log_sanitize "$*")"
}

# cpb_log_open <file>: append future lines to <file>. The directory must
# exist (it is never created here) and <file> must not be a symlink. A new
# file is created with mode 0600.
cpb_log_open() {
    local file="$1"
    [[ "${file}" == /* && -d "${file%/*}" && ! -L "${file}" ]] || return 1
    [[ ! -e "${file}" || -f "${file}" ]] || return 1
    (umask 077 && : >>"${file}") || return 1
    CPB_LOG_FILE="${file}"
}

# cpb_log <level> <phase> <message...>: without a log file, the line goes to
# stderr (diagnostics of read-only commands); with one, to stdout and the
# file.
cpb_log() {
    local line
    line="$(cpb_log_line "$@")" || return
    if [[ -z "${CPB_LOG_FILE}" ]]; then
        printf '%s\n' "${line}" >&2
    else
        printf '%s\n' "${line}"
        printf '%s\n' "${line}" >>"${CPB_LOG_FILE}"
    fi
}

# cpb_log_run <phase> <command...>: run a command with both output streams
# sanitized into the log file only; on failure echo the last lines to
# stderr. Returns the command's status (or 1 if only the log write
# failed), also under errexit and pipefail.
cpb_log_run() {
    local phase="$1" rc=0 start
    local -a st=()
    shift
    [[ -n "${CPB_LOG_FILE}" ]] || return 2
    cpb_log_line INFO "${phase}" "run: $*" >>"${CPB_LOG_FILE}"
    start="$(wc -l <"${CPB_LOG_FILE}")"
    {
        "$@" 2>&1 | _cpb_log_filter >>"${CPB_LOG_FILE}"
        st=("${PIPESTATUS[@]}")
    } || true
    rc="${st[0]:-1}"
    if ((rc == 0 && ${st[1]:-1} != 0)); then rc=1; fi
    if ((rc != 0)); then
        cpb_log ERROR "${phase}" "command failed with status ${rc}: $1; last ${CPB_LOG_TAIL_LINES} lines of its output:" >/dev/null
        tail -n +"$((start + 1))" -- "${CPB_LOG_FILE}" | grep -v -E '^[0-9]{4}-.*Z (DEBUG|INFO|WARN|ERROR) ' |
            tail -n "${CPB_LOG_TAIL_LINES}" >&2
    fi
    return "${rc}"
}
