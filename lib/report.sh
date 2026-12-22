# Check report: findings with evidence states, state records, exit code.
# shellcheck shell=bash
#
# Finding line:  <STATUS padded to 10> <area.item> [<evidence>] <message>
#   STATUS    PASS        requirement met with evidence
#             FAIL        requirement not met, or required evidence missing
#                         (fail closed); exit 2
#             WARN        host finding that does not block (for example an
#                         unused shadow copy, D-PCRE-05)
#             INFO        recorded fact
#             UNVERIFIED  evidence could not be collected; its effect follows
#                         the requirement level of the finding (below)
#             PENDING     needs a later phase (compilation, staging)
#             MANUAL      manual intervention required; exit 10
#   evidence  ok, present, absent (confirmed absence), denied (permission
#             denied), tool-missing (inspection tool unavailable), failed
#             (the tool ran and failed), timeout (the tool was stopped),
#             untrusted (not used: ownership or path not safe), malformed
#             (output not understood), insufficient (not enough evidence),
#             incompatible (confirmed incompatible configuration), pending,
#             unprivileged, or - (not applicable). Every outcome of
#             cpb_capture and cpb_read_file is one of these, so no normal
#             host observation can be an invalid finding (CR-P04-005).
# State line:    state <key>=<value>   (pre-operation state, fingerprint)
#
# Requirement levels (CR-P04-003; architecture §2.1 evidence matrix): an
# UNVERIFIED finding is
#   required  evidence a successful preflight needs: missing, it prevents
#             exit 0 (exit 2, or 10 when manual work is also found);
#   optional  a diagnostic that adds information but decides nothing;
#   deferred  evidence that a later, authorized phase establishes (the
#             four dependency phases: P05 and P06).
# The level is a property of the finding id, from CPB_REQUIREMENTS: the
# first matching pattern wins, and an id without a pattern is required. A
# discovery step may name a lower level for one finding only where an
# approved decision defers that evidence (CPB_FIND_LEVEL=deferred, used for
# write and execute capability, which P04-D2 leaves to the active probes
# of the build phase).
#
# Exit precedence when several outcomes coexist (P04 Decision 3): usage (1),
# profile (8) and resolution (7) errors stop before any discovery; then
# lock busy (6) stops before discovery; then manual intervention (10), then
# preflight failure (2), then success (0).

readonly -a CPB_STATUSES=(PASS FAIL WARN INFO UNVERIFIED PENDING MANUAL)
readonly CPB_EVIDENCE_RE='^(ok|present|absent|denied|tool-missing|failed|timeout|malformed|insufficient|incompatible|pending|unprivileged|untrusted|-)$'
readonly CPB_FINDING_ID_RE="^[${CPB_ALNUM}][${CPB_ALNUM}._+:@/-]{0,127}\$"
readonly CPB_STATE_KEY_RE="^[${CPB_LOWER}${CPB_DIGIT}][${CPB_ALNUM}._+:@/-]{0,159}\$"
# A value from the host may become part of a finding ID or state key only
# when it matches this (CR-P04-005); otherwise the caller reports it under
# a fixed ID, so a strange name is never an internal error.
# shellcheck disable=SC2034 # used by cwp.sh, fingerprint.sh and target.sh
readonly CPB_ID_PART_RE="^[${CPB_ALNUM}/][${CPB_ALNUM}._+:@/-]{0,99}\$"

# pattern|level|basis (architecture, AC); first match wins
readonly -a CPB_REQUIREMENTS=(
    'platform.cpus|optional|job count, recomputed at build time (§6)'
    'deps.*|deferred|four-phase dependency proof (§5.5; P05, P06)'
    'cwp.php:*|optional|inherited configuration report (§22)'
    'cwp.csf|optional|CSF entries are changed only with operator approval (§20)'
    'cwp.monit*|optional|Monit state report (§19)'
    'lock.*|required|exclusive execution (§6, AC-34)'
    'plan.*|required|resolved plan (P03)'
    'privileges.*|required|complete evidence needs root (P04-D3)'
    'platform.*|required|operating system, architecture, memory, SELinux mode (§5, §25, AC-67)'
    'repositories.*|required|approved repositories (DS §3)'
    'packages.*|required|package states (AC-51)'
    'integrity.*|required|build input and protected package integrity (AC-61, AC-66)'
    'fs.*|required|filesystems of every write location (AC-52)'
    'cwp.*|required|panel services and service account (§15, §18, AC-53, AC-55)'
    'recovery.*|required|unfinished operations and last known good (§13, AC-46, AC-64)'
    'target.*|required|target installation state (§21, AC-57)'
    'fingerprint.*|required|environment fingerprint (§17)'
)

declare -gA CPB_COUNT_STATUS=()
CPB_COUNT_REQUIRED=0
CPB_STATE_LINES=()

# cpb_requirement <finding id>: required, optional or deferred.
cpb_requirement() {
    local record pattern rest
    for record in "${CPB_REQUIREMENTS[@]}"; do
        pattern="${record%%|*}" rest="${record#*|}"
        # shellcheck disable=SC2053 # the pattern is a glob on purpose
        if [[ "$1" == ${pattern} ]]; then
            printf '%s\n' "${rest%%|*}"
            return 0
        fi
    done
    printf 'required\n'
}

cpb_report_begin() {
    local s
    for s in "${CPB_STATUSES[@]}"; do CPB_COUNT_STATUS[${s}]=0; done
    CPB_COUNT_REQUIRED=0
    CPB_STATE_LINES=()
}

# cpb_section <title>
cpb_section() {
    printf '\n[%s]\n' "$1"
}

# cpb_find <status> <id> <evidence> <message...>
cpb_find() {
    local status="$1" id="$2" ev="$3"
    shift 3
    [[ -n "${CPB_COUNT_STATUS[${status}]+set}" ]] || return 2
    [[ "${ev}" =~ ${CPB_EVIDENCE_RE} ]] || return 2
    [[ "${id}" =~ ${CPB_FINDING_ID_RE} ]] || return 2
    CPB_COUNT_STATUS[${status}]=$((CPB_COUNT_STATUS[${status}] + 1))
    local msg="$*"
    if [[ "${status}" == UNVERIFIED ]]; then
        case "${CPB_FIND_LEVEL:-$(cpb_requirement "${id}")}" in
        required)
            CPB_COUNT_REQUIRED=$((CPB_COUNT_REQUIRED + 1))
            msg+='; required evidence: no successful preflight without it'
            ;;
        optional) msg+='; optional diagnostic: does not decide the result' ;;
        *) msg+='; deferred: established by a later phase, does not decide this result' ;;
        esac
    fi
    printf '%-10s %s [%s] %s\n' "${status}" "${id}" "${ev}" "$(_cpb_log_sanitize "${msg}")"
}

# cpb_state <key> <value> [volatile]: record one element of the
# pre-operation state and environment fingerprint (architecture §13.4,
# §17). Volatile elements (PIDs, timestamps, free space) are reported but
# excluded from the fingerprint digest.
cpb_state() {
    [[ "$1" =~ ${CPB_STATE_KEY_RE} ]] || return 2
    CPB_STATE_LINES+=("${3:-stable}|$1=$(_cpb_log_sanitize "$2")")
}

# cpb_state_render: the state records in recording order, then the
# fingerprint: sha256 of the sorted stable records, one per line.
cpb_state_render() {
    local record kind
    local -a stable=()
    for record in "${CPB_STATE_LINES[@]}"; do
        kind="${record%%|*}"
        if [[ "${kind}" == volatile ]]; then
            printf 'state %s (volatile)\n' "${record#*|}"
        else
            printf 'state %s\n' "${record#*|}"
            stable+=("${record#*|}")
        fi
    done
    printf 'fingerprint sha256:%s\n' "$( ((${#stable[@]} == 0)) || printf '%s\n' "${stable[@]}" | LC_ALL=C sort | sha256sum | cut -c1-64)"
}

# cpb_report_exit_code: 10, 2 or 0 from the counted findings; missing
# required evidence counts like a failure.
cpb_report_exit_code() {
    if ((CPB_COUNT_STATUS[MANUAL] > 0)); then
        printf '%s\n' "${CPB_EXIT_MANUAL}"
    elif ((CPB_COUNT_STATUS[FAIL] > 0 || CPB_COUNT_REQUIRED > 0)); then
        printf '%s\n' "${CPB_EXIT_PREFLIGHT}"
    else
        printf '%s\n' "${CPB_EXIT_OK}"
    fi
}

# cpb_exit_precedence <code...>: the code that wins (6 > 10 > 2 > 0).
cpb_exit_precedence() {
    local code best=0 rank best_rank=0
    for code in "$@"; do
        case "${code}" in
        "${CPB_EXIT_LOCK}") rank=3 ;;
        "${CPB_EXIT_MANUAL}") rank=2 ;;
        "${CPB_EXIT_PREFLIGHT}") rank=1 ;;
        "${CPB_EXIT_OK}") rank=0 ;;
        *) return 2 ;;
        esac
        if ((rank > best_rank)); then best="${code}" best_rank="${rank}"; fi
    done
    printf '%s\n' "${best}"
}

# cpb_report_summary
cpb_report_summary() {
    printf 'summary: %d pass, %d fail, %d warn, %d info, %d unverified (%d required), %d pending, %d manual\n' \
        "${CPB_COUNT_STATUS[PASS]}" "${CPB_COUNT_STATUS[FAIL]}" "${CPB_COUNT_STATUS[WARN]}" \
        "${CPB_COUNT_STATUS[INFO]}" "${CPB_COUNT_STATUS[UNVERIFIED]}" "${CPB_COUNT_REQUIRED}" \
        "${CPB_COUNT_STATUS[PENDING]}" "${CPB_COUNT_STATUS[MANUAL]}"
}
