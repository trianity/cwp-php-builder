# check: read-only preflight (roadmap P04).
# shellcheck shell=bash
#
# Contract (architecture §2, §5, P04 Decisions 1-4):
# - Creates, changes and deletes nothing: no state directory, lock file,
#   log file, probe file or installation directory; no repository metadata
#   refresh. The report goes to stdout, diagnostics to stderr.
# - The lock is probed at its one stable identity (lib/lock.sh). Busy: exit
#   6 before any discovery. Not provisioned, denied, unsafe or a lock error:
#   discovery runs read-only and the result is a failure (exit 2 unless
#   manual work is found): a successful preflight needs the held lock.
# - Unprivileged runs collect every safely readable piece of evidence,
#   then exit 2. Privileges are never escalated.
# - Exit precedence: lock busy 6, manual intervention 10, failure 2, 0.
#
# CPB_STATE_DIR comes from lib/plan.sh, so plan and check name one lock.

cpb_check_plan() {
    local record
    cpb_section plan
    if [[ "${CPB_COMPLETE}" == yes ]]; then
        cpb_find PASS plan.complete ok 'the plan has no blocking items'
    fi
    for record in "${CPB_BLOCKERS[@]}"; do
        cpb_find FAIL "plan.${record%%|*}" insufficient "blocking item: ${record#*|}"
    done
    cpb_state plan.version "${CPB_TARGET_VERSION}"
    cpb_state plan.source_sha256 "${CPB_SOURCE_SHA256}"
}

# Set when check has printed its result (or its internal error), so the
# EXIT guard can tell a finished run from an abnormal termination.
CPB_CHECK_FINISHED=''

# _cpb_check_internal_error <line> <command>: an unexpected failure of the
# implementation is never presented as a preflight result.
_cpb_check_internal_error() {
    trap - ERR
    CPB_CHECK_FINISHED=internal
    cpb_err "internal error in check (line $1: $2): this is not a preflight result; nothing was changed"
    exit "${CPB_EXIT_USAGE}"
}

# _cpb_check_exit_guard: Bash ends a script without the ERR trap on some
# defects (an unbound variable, a bad array subscript). Any termination
# before the result line is an internal error (exit 1), never a result.
_cpb_check_exit_guard() {
    local rc=$?
    [[ -z "${CPB_CHECK_FINISHED}" ]] || return 0
    trap - ERR EXIT
    CPB_CHECK_FINISHED=internal
    cpb_err "internal error in check (unexpected termination, status ${rc}): this is not a preflight result; nothing was changed"
    exit "${CPB_EXIT_USAGE}"
}

# _cpb_check_finish <code> <result text>: print the result line and exit.
_cpb_check_finish() {
    CPB_CHECK_FINISHED=finished
    printf 'result: %s\n' "$2"
    exit "$1"
}

# cpb_check_run <workspace or empty>
cpb_check_run() {
    local workspace="$1" code locked=0
    trap '_cpb_check_internal_error "${LINENO}" "${BASH_COMMAND}"' ERR
    trap _cpb_check_exit_guard EXIT
    cpb_discovery_passive
    cpb_report_begin
    printf 'check: PHP %s for %s (read-only preflight; nothing is created, changed or deleted)\n' \
        "${CPB_TARGET_VERSION}" "${CPB_TARGET_OS}"
    if [[ "${CPB_EUID_SOURCE}" == simulated ]]; then
        printf 'identity: euid %s (simulated by the test fixture; not evidence of host privileges)\n' "${CPB_EUID}"
    else
        printf 'identity: euid %s\n' "${EUID}"
    fi

    cpb_section lock
    # Only a held lock makes a successful preflight possible (P04-D1 as
    # clarified in P04-A); every other outcome lets read-only discovery
    # continue and fails the result, except contention (exit 6, nothing
    # inspected).
    code=0
    cpb_lock_probe "${CPB_STATE_DIR}" || code=$?
    case "${CPB_LOCK_STATE}" in
    held)
        locked=1
        cpb_find PASS lock.operation ok "exclusive lock $(cpb_lock_path "${CPB_STATE_DIR}") held for this check"
        ;;
    busy)
        cpb_find FAIL lock.operation present "$(cpb_lock_path "${CPB_STATE_DIR}") is held by another operation; nothing was inspected"
        printf '\n'
        cpb_report_summary
        _cpb_check_finish "${CPB_EXIT_LOCK}" "LOCK BUSY (exit ${CPB_EXIT_LOCK})"
        ;;
    unprovisioned)
        cpb_find FAIL lock.operation absent "${CPB_LOCK_DETAIL}; exclusive execution not established, so the preflight cannot pass; the lock is provisioned by the first authorized mutating operation, never by check"
        ;;
    denied)
        cpb_find FAIL lock.operation denied "${CPB_LOCK_DETAIL}; exclusive execution not established"
        ;;
    unsafe)
        cpb_find FAIL lock.operation untrusted "${CPB_LOCK_DETAIL}; not used, changed or replaced; exclusive execution not established"
        ;;
    *)
        cpb_find FAIL lock.operation failed "${CPB_LOCK_DETAIL:-the lock state could not be established}; exclusive execution not established"
        ;;
    esac
    : "${code}"

    cpb_check_plan
    cpb_section privileges
    cpb_platform_privileges
    cpb_section platform
    cpb_platform_os
    cpb_platform_arch
    cpb_platform_resources
    cpb_platform_selinux
    # test-only fault switches (need --test-root, which root can never use):
    # 1 fails a command (ERR trap), unbound ends the shell without it
    [[ -z "${CPB_TEST_ROOT}" || "${CPB_TEST_INTERNAL_FAULT:-}" != 1 ]] || false
    # shellcheck disable=SC2154 # deliberately unset
    [[ -z "${CPB_TEST_ROOT}" || "${CPB_TEST_INTERNAL_FAULT:-}" != unbound ]] || : "${cpb_test_unbound_fault}"
    cpb_section repositories
    cpb_packages_repositories
    cpb_section packages
    cpb_packages_state
    cpb_section integrity
    cpb_integrity_inputs
    cpb_integrity_protected
    cpb_section dependencies
    cpb_deps_discover
    cpb_section filesystems
    cpb_storage_discover "${workspace}"
    cpb_section cwp
    cpb_cwp_discover
    cpb_section recovery
    cpb_recovery_discover
    cpb_section target
    cpb_target_discover
    cpb_section fingerprint
    cpb_fingerprint_discover

    cpb_section state
    cpb_state_render
    printf '\n'
    cpb_report_summary
    code="$(cpb_report_exit_code)"
    case "${code}" in
    "${CPB_EXIT_MANUAL}") _cpb_check_finish "${code}" "MANUAL INTERVENTION REQUIRED (exit ${code})" ;;
    "${CPB_EXIT_PREFLIGHT}") _cpb_check_finish "${code}" "FAIL (exit ${code})" ;;
    *)
        # exit 0 needs the held lock: every other lock state is a FAIL above
        ((locked == 1)) || _cpb_check_internal_error "${LINENO}" 'success without the lock'
        _cpb_check_finish "${code}" PASS
        ;;
    esac
}
