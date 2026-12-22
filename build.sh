#!/bin/bash -p
# cwp-php-builder: standalone, CWP-compatible PHP-FPM builder.
#
# Entry point: argument parsing and command dispatch only. The logic lives
# in lib/. Run "build.sh --help" for usage; the CLI contract is documented
# in docs/architecture/standalone-builder.md.

# Trusted bootstrap (architecture §2.1, CR-P04-004). Nothing the caller
# controls may choose the code or the programs that run:
# - "bash -p" (privileged mode) imports no shell functions and ignores
#   BASH_ENV, SHELLOPTS, BASHOPTS, CDPATH and GLOBIGNORE.
# - Unless this process was started by /bin/bash -p with exactly the
#   environment below (checked in /proc, which also shows exported-function
#   residue that Bash itself cannot unset), it starts itself again through
#   /usr/bin/env -i with only the trusted PATH, LC_ALL=C and the test
#   switches. Only builtins and absolute paths run before that.
# - The test switches are then no longer exported, so programs see only
#   PATH and LC_ALL. The installation directory and the caller's initial
#   environment (for example the dynamic loader variables that act before
#   the first line runs) are trusted; see the architecture.
# - The canonical PATH and LC_ALL must each be present exactly once
#   (CR-P04A-005): an empty or incomplete environment is not clean. The
#   restart is bounded: it carries CPB_BOOT_REEXEC=1, and an environment
#   that is still not clean (or not readable) after it is an internal
#   error (exit 1), never another restart.
cpb_boot_env=() cpb_boot_clean=0 cpb_boot_path=0 cpb_boot_lc=0
if [[ -o privileged && -r "/proc/$$/environ" ]]; then
    mapfile -d '' -t cpb_boot_env <"/proc/$$/environ"
    cpb_boot_clean=1
    for cpb_boot_var in "${cpb_boot_env[@]}"; do
        case "${cpb_boot_var}" in
        PATH=/usr/sbin:/usr/bin:/sbin:/bin) cpb_boot_path=$((cpb_boot_path + 1)) ;;
        LC_ALL=C) cpb_boot_lc=$((cpb_boot_lc + 1)) ;;
        CPB_BOOT_REEXEC=1) ;;
        CPB_TEST_ALLOW_TEST_ROOT=* | CPB_TEST_ALLOW_PROFILE_DIR=* | CPB_TEST_INTERNAL_FAULT=* | CPB_TEST_TOOL_TIMEOUT=*) ;;
        *) cpb_boot_clean=0 ;;
        esac
    done
    ((cpb_boot_path == 1 && cpb_boot_lc == 1)) || cpb_boot_clean=0
fi
if ((cpb_boot_clean == 0)); then
    if [[ "${CPB_BOOT_REEXEC:-}" == 1 ]]; then
        printf '%s\n' 'build.sh: error: internal error: the environment is not clean after the trusted restart (or /proc cannot be read); nothing was changed' >&2
        exit 1
    fi
    cpb_boot_env=(PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C CPB_BOOT_REEXEC=1)
    for cpb_boot_var in CPB_TEST_ALLOW_TEST_ROOT CPB_TEST_ALLOW_PROFILE_DIR CPB_TEST_INTERNAL_FAULT CPB_TEST_TOOL_TIMEOUT; do
        [[ -z "${!cpb_boot_var+set}" ]] || cpb_boot_env+=("${cpb_boot_var}=${!cpb_boot_var}")
    done
    exec /usr/bin/env -i "${cpb_boot_env[@]}" /bin/bash -p -- "${BASH_SOURCE[0]}" "$@"
fi
unset cpb_boot_env cpb_boot_clean cpb_boot_var cpb_boot_path cpb_boot_lc CPB_BOOT_REEXEC
export -n CPB_TEST_ALLOW_TEST_ROOT CPB_TEST_ALLOW_PROFILE_DIR CPB_TEST_INTERNAL_FAULT CPB_TEST_TOOL_TIMEOUT \
    PWD OLDPWD SHLVL
umask 077

set -Eeuo pipefail

cpb_self="${BASH_SOURCE[0]}"
[[ "${cpb_self}" == */* ]] || cpb_self="./${cpb_self}"
cpb_self="$(/usr/bin/realpath -e -- "${cpb_self}")"
CPB_HOME="${cpb_self%/*}"
readonly CPB_HOME

# shellcheck source=lib/util.sh
source "${CPB_HOME}/lib/util.sh"
# Programs come from the trusted system directories only (lib/host.sh).
[[ "${PATH}" == "${CPB_TRUSTED_PATH}" ]] || cpb_die "${CPB_EXIT_USAGE}" 'internal error: untrusted PATH after the bootstrap'
# shellcheck source=lib/profile.sh
source "${CPB_HOME}/lib/profile.sh"
# shellcheck source=lib/version.sh
source "${CPB_HOME}/lib/version.sh"
# shellcheck source=lib/matrix.sh
source "${CPB_HOME}/lib/matrix.sh"
# shellcheck source=lib/configure.sh
source "${CPB_HOME}/lib/configure.sh"
# shellcheck source=lib/resolve.sh
source "${CPB_HOME}/lib/resolve.sh"
# shellcheck source=lib/plan.sh
source "${CPB_HOME}/lib/plan.sh"
# shellcheck source=lib/log.sh
source "${CPB_HOME}/lib/log.sh"
# shellcheck source=lib/lock.sh
source "${CPB_HOME}/lib/lock.sh"
# shellcheck source=lib/host.sh
source "${CPB_HOME}/lib/host.sh"
# shellcheck source=lib/report.sh
source "${CPB_HOME}/lib/report.sh"
# shellcheck source=lib/platform.sh
source "${CPB_HOME}/lib/platform.sh"
# shellcheck source=lib/packages.sh
source "${CPB_HOME}/lib/packages.sh"
# shellcheck source=lib/integrity.sh
source "${CPB_HOME}/lib/integrity.sh"
# shellcheck source=lib/deps.sh
source "${CPB_HOME}/lib/deps.sh"
# shellcheck source=lib/storage.sh
source "${CPB_HOME}/lib/storage.sh"
# shellcheck source=lib/cwp.sh
source "${CPB_HOME}/lib/cwp.sh"
# shellcheck source=lib/target.sh
source "${CPB_HOME}/lib/target.sh"
# shellcheck source=lib/fingerprint.sh
source "${CPB_HOME}/lib/fingerprint.sh"
# shellcheck source=lib/check.sh
source "${CPB_HOME}/lib/check.sh"

usage() {
    cat <<'USAGE'
usage: build.sh [options] <command> [<version>]

Commands:
  plan <version>       Resolve the profiles for an exact PHP version (for
                       example 8.5.14) and print the build plan. Changes
                       nothing; needs no root privileges and no network.
  check <version>      Read-only preflight of this host for that plan:
                       platform, repositories, packages, build input
                       integrity, dependency evidence, filesystems, CWP
                       services, target state and recovery state. Creates,
                       changes and deletes nothing; never escalates
                       privileges. Needs root for complete evidence: an
                       unprivileged run reports what it could read and
                       exits 2. Report on stdout, diagnostics on stderr.
  help                 Show this help.

Not available yet (see docs/roadmap.md):
  fetch <version>      download and verify the sources
  build <version>      build and validate an activation candidate; prints
                       its build id; the live installation is not touched
  activate <build-id>  activate one validated build (maintenance window)
  verify <minor>       verify the live installation
  rollback <minor>     return to the previous installation
  status <minor>       live, previous and prepared builds
  recover              resume or roll back an interrupted operation
  install <version>    build, then activate that build; "build.sh <version>"
                       is short for install
A version alone does not identify a build: activate takes the build id.

Options:
  --os <id>            Target OS profile. Default: the only OS that the
                       support matrix lists for the requested PHP version.
  --profile-dir <dir>  Use another profile tree. Test-only: requires
                       CPB_TEST_ALLOW_PROFILE_DIR=1 and a non-root user.
  --workspace <dir>    check: validate this absolute directory as the build
                       workspace instead of /var/lib/cwp-php-builder/work.
                       It is inspected (its nearest existing parent if it
                       does not exist), never created; the installation
                       target, candidate, journal and lock do not move.
  --test-root <dir>    check: read the host from a fixture tree. Test-only:
                       requires CPB_TEST_ALLOW_TEST_ROOT=1 and a non-root
                       user.
  -h, --help           Show this help.

Exit codes:
  0  success (check: passed while holding the operation lock)
  1  usage error, command not available yet, or an internal error
  2  preflight failed, or required evidence missing (check: also when the
     lock is not provisioned, not accessible or not safe); nothing changed
  6  lock busy: another operation holds the lock; nothing was inspected
  7  version or target not resolvable (unknown or unsupported)
  8  invalid profile data
  10 manual intervention required: an unfinished operation journal or an
     inconsistent or partial target installation; nothing changed
  Precedence when several apply: 1, 8 and 7 stop before discovery; then
  6; then 10; then 2.
USAGE
}

usage_error() {
    cpb_err "$@"
    usage >&2
    exit "${CPB_EXIT_USAGE}"
}

# Roadmap prompt that delivers each documented but unimplemented command.
declare -A LATER_COMMANDS=(
    [fetch]=P05 [build]=P05-P10 [install]=P11A [activate]=P11A
    [verify]=P11A [rollback]=P11A [status]=P11A [recover]=P11A
)

main() {
    local opt_os='' opt_profile_dir='' have_os=0 have_profile_dir=0
    local opt_workspace='' opt_test_root='' have_workspace=0 have_test_root=0
    local -a args=()

    while (($# > 0)); do
        case "$1" in
        -h | --help)
            usage
            exit "${CPB_EXIT_OK}"
            ;;
        --os | --profile-dir)
            (($# >= 2)) || usage_error "option $1 requires a value"
            if [[ "$1" == --os ]]; then
                ((have_os == 0)) || usage_error "option --os given more than once"
                opt_os="$2" have_os=1
            else
                ((have_profile_dir == 0)) || usage_error "option --profile-dir given more than once"
                opt_profile_dir="$2" have_profile_dir=1
            fi
            shift 2
            ;;
        --workspace | --test-root)
            (($# >= 2)) || usage_error "option $1 requires a value"
            if [[ "$1" == --workspace ]]; then
                ((have_workspace == 0)) || usage_error "option --workspace given more than once"
                opt_workspace="$2" have_workspace=1
            else
                ((have_test_root == 0)) || usage_error "option --test-root given more than once"
                opt_test_root="$2" have_test_root=1
            fi
            shift 2
            ;;
        --jobs | --force | --keep-work | --debug)
            usage_error "option $1 is not available yet (see docs/roadmap.md)"
            ;;
        --)
            shift
            args+=("$@")
            break
            ;;
        -*) usage_error "unknown option: $1" ;;
        *)
            args+=("$1")
            shift
            ;;
        esac
    done

    ((${#args[@]} > 0)) || usage_error 'missing command'

    if ((have_profile_dir == 1)); then
        if [[ "${CPB_TEST_ALLOW_PROFILE_DIR:-}" != 1 ]]; then
            usage_error '--profile-dir is a test-only option (set CPB_TEST_ALLOW_PROFILE_DIR=1 in tests)'
        fi
        ((EUID != 0)) || usage_error '--profile-dir is refused for root'
        [[ -n "${opt_profile_dir}" ]] || usage_error '--profile-dir requires a non-empty directory path'
    fi

    local command="${args[0]}"
    if cpb_version_minor "${command}" >/dev/null; then
        command=install
    else
        args=("${args[@]:1}")
    fi
    if [[ "${command}" != check ]]; then
        ((have_workspace == 0)) || usage_error '--workspace is only valid for check'
        ((have_test_root == 0)) || usage_error '--test-root is only valid for check'
    fi
    if ((have_workspace == 1)); then
        [[ "${opt_workspace}" == /* ]] || usage_error '--workspace requires an absolute path'
        [[ "${opt_workspace}" != *//* && "${opt_workspace}/" != */./* && "${opt_workspace}/" != */../* &&
            "${opt_workspace}" != / ]] ||
            usage_error '--workspace requires a normalized absolute path (no ".", ".." or "//" segments, not /)'
        opt_workspace="${opt_workspace%/}"
    fi
    if ((have_test_root == 1)); then
        # an explicit --test-root, even empty, is test mode or a usage error
        cpb_host_init_test "${opt_test_root}" || usage_error 'invalid --test-root'
    else
        cpb_host_init ''
    fi

    case "${command}" in
    help)
        ((${#args[@]} == 0)) || usage_error 'help takes no arguments'
        usage
        ;;
    plan)
        ((${#args[@]} == 1)) || usage_error 'plan requires exactly one version, for example: build.sh plan 8.5.14'
        cmd_plan "${args[0]}" "${opt_os}" "${opt_profile_dir}"
        ;;
    check)
        ((${#args[@]} == 1)) || usage_error 'check requires exactly one version, for example: build.sh check 8.5.14'
        cmd_check "${args[0]}" "${opt_os}" "${opt_profile_dir}" "${opt_workspace}"
        ;;
    *)
        if [[ -n "${LATER_COMMANDS[${command}]:-}" ]]; then
            cpb_die "${CPB_EXIT_USAGE}" "command '${command}' is not available yet (roadmap ${LATER_COMMANDS[${command}]})"
        fi
        usage_error "unknown command: ${command}"
        ;;
    esac
}

# _resolve_profiles <version> <os or empty> <profile dir or empty>: resolve
# the plan model; sets PLAN_SOURCE.
_resolve_profiles() {
    local version="$1" os="$2" profile_dir="$3" root label
    cpb_version_minor "${version}" >/dev/null ||
        usage_error "malformed version '${version}' (expected an exact version such as 8.5.14)"
    if [[ -n "${profile_dir}" ]]; then
        root="$(realpath -e -- "${profile_dir}" 2>/dev/null)" ||
            cpb_die "${CPB_EXIT_PROFILE}" "<profile-dir>: profile directory not found"
        label='<profile-dir>' PLAN_SOURCE='test override (--profile-dir)'
    else
        root="${CPB_HOME}/profiles" label=profiles PLAN_SOURCE=repository
    fi
    cpb_check_data_dir "${root}" "${label}"
    cpb_resolve "${root}" "${label}" "${version}" "${os}"
}

# cmd_check <version> <os or empty> <profile dir or empty> <workspace or empty>
# Resolve, then run the read-only preflight (lib/check.sh).
cmd_check() {
    _resolve_profiles "$1" "$2" "$3"
    cpb_check_run "$4"
}

# cmd_plan <version> <os or empty> <profile dir or empty>
# Resolve and print the plan. Reads the profile tree only; writes nothing,
# runs no external program except realpath, sort and stat.
cmd_plan() {
    _resolve_profiles "$1" "$2" "$3"
    cpb_plan_render "${PLAN_SOURCE}"
}

main "$@"
