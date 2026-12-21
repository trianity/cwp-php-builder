#!/bin/bash
# cwp-php-builder: standalone, CWP-compatible PHP-FPM builder.
#
# Entry point: argument parsing and command dispatch only. The logic lives
# in lib/. Run "build.sh --help" for usage; the CLI contract is documented
# in docs/architecture/standalone-builder.md.

set -Eeuo pipefail
export LC_ALL=C

cpb_self="${BASH_SOURCE[0]}"
[[ "${cpb_self}" == */* ]] || cpb_self="./${cpb_self}"
cpb_self="$(realpath -e -- "${cpb_self}")"
CPB_HOME="${cpb_self%/*}"
readonly CPB_HOME

# shellcheck source=lib/util.sh
source "${CPB_HOME}/lib/util.sh"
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

usage() {
    cat <<'USAGE'
usage: build.sh [options] <command> [<version>]

Commands:
  plan <version>       Resolve the profiles for an exact PHP version (for
                       example 8.5.14) and print the build plan. Changes
                       nothing; needs no root privileges and no network.
  help                 Show this help.

Not available yet (see docs/roadmap.md):
  check <version>      read-only preflight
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
  -h, --help           Show this help.

Exit codes:
  0  success
  1  usage error, or command not available yet
  7  version or target not resolvable (unknown or unsupported)
  8  invalid profile data
USAGE
}

usage_error() {
    cpb_err "$@"
    usage >&2
    exit "${CPB_EXIT_USAGE}"
}

# Roadmap prompt that delivers each documented but unimplemented command.
declare -A LATER_COMMANDS=(
    [check]=P04 [fetch]=P05 [build]=P05-P10 [install]=P11A [activate]=P11A
    [verify]=P11A [rollback]=P11A [status]=P11A [recover]=P11A
)

main() {
    local opt_os='' opt_profile_dir='' have_os=0 have_profile_dir=0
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
    fi

    local command="${args[0]}"
    if cpb_version_minor "${command}" >/dev/null; then
        command=install
    else
        args=("${args[@]:1}")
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
    *)
        if [[ -n "${LATER_COMMANDS[${command}]:-}" ]]; then
            cpb_die "${CPB_EXIT_USAGE}" "command '${command}' is not available yet (roadmap ${LATER_COMMANDS[${command}]})"
        fi
        usage_error "unknown command: ${command}"
        ;;
    esac
}

# cmd_plan <version> <os or empty> <profile dir or empty>
# Resolve and print the plan. Reads the profile tree only; writes nothing,
# runs no external program except realpath, sort and stat.
cmd_plan() {
    local version="$1" os="$2" profile_dir="$3" root label source
    cpb_version_minor "${version}" >/dev/null ||
        usage_error "malformed version '${version}' (expected an exact version such as 8.5.14)"
    if [[ -n "${profile_dir}" ]]; then
        root="$(realpath -e -- "${profile_dir}" 2>/dev/null)" ||
            cpb_die "${CPB_EXIT_PROFILE}" "<profile-dir>: profile directory not found"
        label='<profile-dir>' source='test override (--profile-dir)'
    else
        root="${CPB_HOME}/profiles" label=profiles source=repository
    fi
    cpb_check_data_dir "${root}" "${label}"
    cpb_resolve "${root}" "${label}" "${version}" "${os}"
    cpb_plan_render "${source}"
}

main "$@"
