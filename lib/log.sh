# Logging: run id and the line format "ISO-time level phase message".
# shellcheck shell=bash
#
# Contract (architecture §6, AC-35): every line is
#   <UTC time, ISO 8601, seconds> <DEBUG|INFO|WARN|ERROR> <phase> <message>
# on a single line, with control characters escaped and credentials
# redacted. External command output goes to the log file only; on failure
# its last 40 lines are echoed to stderr.
#
# A persistent log file is opened only by authorized mutating operations,
# after they hold the operation lock (lib/lock.sh). The read-only check
# never opens one: its report goes to stdout and its diagnostics to stderr.

CPB_LOG_FILE=''
readonly CPB_LOG_TAIL_LINES=40
readonly CPB_LOG_PHASE_RE="^[${CPB_LOWER}${CPB_DIGIT}_-]{1,32}\$"
# Keys whose values are never written: key=value, key: value, key="a b".
readonly CPB_LOG_SECRET_RE='(^|[^[:alnum:]_])([[:alnum:]_]*(password|passwd|token|secret|api_key|apikey|credential)[[:alnum:]_]*)([=:][[:space:]]*)("[^"]*"|[^[:space:]]+)'

# cpb_run_id: <UTC yyyymmddThhmmssZ>-<pid>-<8 hex>
cpb_run_id() {
    local stamp hex
    TZ=UTC0 printf -v stamp '%(%Y%m%dT%H%M%SZ)T' -1
    printf -v hex '%04x%04x' "$((RANDOM ^ (BASHPID & 0xffff)))" "${RANDOM}"
    printf '%s-%s-%s\n' "${stamp}" "$$" "${hex}"
}

# _cpb_log_sanitize <text>: one line, escaped controls, redacted secrets.
_cpb_log_sanitize() {
    local text="$1" out='' rest
    text="${text//\\/\\\\}"
    text="${text//$'\n'/\\n}"
    text="${text//$'\r'/\\r}"
    text="${text//$'\t'/\\t}"
    text="${text//[[:cntrl:]]/?}"
    rest="${text}"
    while [[ "${rest}" =~ ${CPB_LOG_SECRET_RE} ]]; do
        local whole="${BASH_REMATCH[0]}" lead="${BASH_REMATCH[1]}" key="${BASH_REMATCH[2]}" sep="${BASH_REMATCH[4]}"
        out+="${rest%%"${whole}"*}${lead}${key}${sep%%[[:space:]]*}<redacted>"
        rest="${rest#*"${whole}"}"
    done
    printf '%s' "${out}${rest}"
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

# cpb_log_run <phase> <command...>: run a command with its output in the log
# file only; on failure echo the last lines to stderr. Returns its status.
cpb_log_run() {
    local phase="$1" rc=0 start
    shift
    [[ -n "${CPB_LOG_FILE}" ]] || return 2
    cpb_log_line INFO "${phase}" "run: $*" >>"${CPB_LOG_FILE}"
    start="$(wc -l <"${CPB_LOG_FILE}")"
    "$@" >>"${CPB_LOG_FILE}" 2>&1 || rc=$?
    if ((rc != 0)); then
        cpb_log ERROR "${phase}" "command failed with status ${rc}: $1; last ${CPB_LOG_TAIL_LINES} lines of its output:" >/dev/null
        tail -n +"$((start + 1))" -- "${CPB_LOG_FILE}" | grep -v -E '^[0-9]{4}-.*Z (DEBUG|INFO|WARN|ERROR) ' |
            tail -n "${CPB_LOG_TAIL_LINES}" >&2
    fi
    return "${rc}"
}
