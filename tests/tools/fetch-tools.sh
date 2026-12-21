#!/bin/bash
# Fetch the pinned development tools listed in tests/tools/tools.lock into
# <repo>/.tools/. Nothing is installed system-wide and root is not required.
#
# Usage: tests/tools/fetch-tools.sh [--force]
#
# Layout after a successful run:
#   .tools/bin/{shellcheck,shfmt,bats}
#   .tools/lib/{bats-core,bats-support,bats-assert}/
#   .tools/stamps/<name>   (contains the lock line that was installed)
#
# Environment (tests only):
#   CPB_TOOLS_DIR            alternative install directory
#   CPB_TOOLS_LOCK           alternative lock file
#   CPB_TEST_ALLOW_FILE_URL  1 = accept file:// URLs (test fixtures only)

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

die() {
    printf 'fetch-tools: ERROR: %s\n' "$*" >&2
    exit 1
}

info() {
    printf 'fetch-tools: %s\n' "$*"
}

# validate_lock_line <name> <kind> <version> <url> <pin>
# Returns 0 if the fields are well formed, otherwise prints a reason and
# returns 1.
validate_lock_line() {
    local name="$1" kind="$2" version="$3" url="$4" pin="$5"

    if [[ ! "${name}" =~ ^[a-z][a-z0-9-]*$ ]]; then
        printf 'invalid tool name: %s\n' "${name}"
        return 1
    fi
    if [[ -z "${version}" ]]; then
        printf '%s: missing version\n' "${name}"
        return 1
    fi
    case "${url}" in
    https://*) ;;
    file://*)
        if [[ "${CPB_TEST_ALLOW_FILE_URL:-0}" != "1" ]]; then
            printf '%s: file:// URLs are only allowed in tests\n' "${name}"
            return 1
        fi
        ;;
    *)
        printf '%s: URL must use https: %s\n' "${name}" "${url}"
        return 1
        ;;
    esac
    case "${kind}" in
    archive | binary)
        if [[ ! "${pin}" =~ ^sha256:[0-9a-f]{64}$ ]]; then
            printf '%s: pin must be sha256:<64 hex>: %s\n' "${name}" "${pin}"
            return 1
        fi
        ;;
    git)
        if [[ ! "${pin}" =~ ^[0-9a-f]{40}$ ]]; then
            printf '%s: pin must be a 40 hex commit SHA: %s\n' "${name}" "${pin}"
            return 1
        fi
        ;;
    *)
        printf '%s: unknown kind: %s\n' "${name}" "${kind}"
        return 1
        ;;
    esac
    return 0
}

# read_lock <file>: print validated "name kind version url pin" lines.
read_lock() {
    local file="$1" line name kind version url pin extra reason
    local -i lineno=0 errors=0

    [[ -r "${file}" ]] || die "lock file not readable: ${file}"
    while IFS= read -r line || [[ -n "${line}" ]]; do
        lineno+=1
        [[ "${line}" =~ ^[[:space:]]*(#|$) ]] && continue
        read -r name kind version url pin extra <<<"${line}"
        if [[ -n "${extra:-}" || -z "${pin:-}" ]]; then
            printf 'fetch-tools: %s:%d: expected 5 fields\n' "${file}" "${lineno}" >&2
            errors+=1
            continue
        fi
        if ! reason="$(validate_lock_line "${name}" "${kind}" "${version}" "${url}" "${pin}")"; then
            printf 'fetch-tools: %s:%d: %s\n' "${file}" "${lineno}" "${reason}" >&2
            errors+=1
            continue
        fi
        printf '%s %s %s %s %s\n' "${name}" "${kind}" "${version}" "${url}" "${pin}"
    done <"${file}"
    ((errors == 0)) || die "invalid lock file: ${file}"
}

# verify_sha256 <file> <sha256:hex>
verify_sha256() {
    local file="$1" expected="${2#sha256:}" actual
    actual="$(sha256sum -- "${file}" | cut -d' ' -f1)"
    if [[ "${actual}" != "${expected}" ]]; then
        printf 'sha256 mismatch for %s: expected %s, got %s\n' "${file}" "${expected}" "${actual}" >&2
        return 1
    fi
}

download() {
    local url="$1" dest="$2" proto='=https'
    if [[ "${CPB_TEST_ALLOW_FILE_URL:-0}" == "1" ]]; then
        proto='=https,file'
    fi
    curl --fail --silent --show-error --location --proto "${proto}" \
        --proto-redir '=https' --retry 3 --output "${dest}" -- "${url}"
}

install_archive() {
    local name="$1" url="$2" pin="$3" work="$4" tools="$5" bin
    download "${url}" "${work}/${name}.archive"
    verify_sha256 "${work}/${name}.archive" "${pin}"
    mkdir -p "${work}/${name}.x"
    tar --extract --file "${work}/${name}.archive" --directory "${work}/${name}.x" \
        --no-same-owner --no-same-permissions
    bin="$(find "${work}/${name}.x" -type f -name "${name}" -perm -u+x | head -n1)"
    [[ -n "${bin}" ]] || die "${name}: executable not found in archive"
    install -m 0755 "${bin}" "${tools}/bin/${name}"
}

install_binary() {
    local name="$1" url="$2" pin="$3" work="$4" tools="$5"
    download "${url}" "${work}/${name}.bin"
    verify_sha256 "${work}/${name}.bin" "${pin}"
    install -m 0755 "${work}/${name}.bin" "${tools}/bin/${name}"
}

install_git() {
    local name="$1" version="$2" url="$3" pin="$4" work="$5" tools="$6" head
    git -c advice.detachedHead=false clone --quiet --depth 1 --branch "${version}" \
        -- "${url}" "${work}/${name}.git"
    head="$(git -C "${work}/${name}.git" rev-parse HEAD)"
    if [[ "${head}" != "${pin}" ]]; then
        printf '%s: tag %s resolves to %s, expected %s\n' "${name}" "${version}" "${head}" "${pin}" >&2
        return 1
    fi
    rm -rf -- "${work}/${name}.git/.git"
    rm -rf -- "${tools:?}/lib/${name}"
    mv -- "${work}/${name}.git" "${tools}/lib/${name}"
    if [[ "${name}" == "bats-core" ]]; then
        ln -sfn ../lib/bats-core/bin/bats "${tools}/bin/bats"
    fi
}

main() {
    local force=0 lock tools work name kind version url pin stamp entry
    case "${1:-}" in
    --force) force=1 ;;
    '') ;;
    *) die "usage: $0 [--force]" ;;
    esac

    lock="${CPB_TOOLS_LOCK:-${SCRIPT_DIR}/tools.lock}"
    tools="${CPB_TOOLS_DIR:-${REPO_ROOT}/.tools}"
    [[ "$(uname -s)-$(uname -m)" == "Linux-x86_64" ]] ||
        die "only Linux x86_64 is pinned in ${lock}"

    local lock_lines
    local -a entries
    lock_lines="$(read_lock "${lock}")" || exit 1
    mapfile -t entries <<<"${lock_lines}"
    [[ -n "${lock_lines}" ]] || die "no tools in ${lock}"

    mkdir -p "${tools}/bin" "${tools}/lib" "${tools}/stamps"
    work="$(mktemp -d "${tools}/.work.XXXXXX")"
    # shellcheck disable=SC2064 # expand now: the path is fixed for this run
    trap "rm -rf -- '${work}'" EXIT

    for entry in "${entries[@]}"; do
        read -r name kind version url pin <<<"${entry}"
        stamp="${tools}/stamps/${name}"
        if ((force == 0)) && [[ -f "${stamp}" && "$(<"${stamp}")" == "${entry}" ]]; then
            info "${name} ${version}: up to date"
            continue
        fi
        info "${name} ${version}: fetching"
        case "${kind}" in
        archive) install_archive "${name}" "${url}" "${pin}" "${work}" "${tools}" ;;
        binary) install_binary "${name}" "${url}" "${pin}" "${work}" "${tools}" ;;
        git) install_git "${name}" "${version}" "${url}" "${pin}" "${work}" "${tools}" ;;
        esac
        printf '%s\n' "${entry}" >"${stamp}"
        info "${name} ${version}: installed"
    done
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
