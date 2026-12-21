# Shared setup for Bats unit tests. Loaded with: load test_helper
# shellcheck shell=bash

CPB_REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
export CPB_REPO_ROOT
: "${CPB_TOOLS_DIR:=${CPB_REPO_ROOT}/.tools}"
export CPB_TOOLS_DIR

load "${CPB_TOOLS_DIR}/lib/bats-support/load"
load "${CPB_TOOLS_DIR}/lib/bats-assert/load"

# write_file <path relative to $SANDBOX> <content...>
# Creates parent directories and writes the remaining arguments, one per line.
write_file() {
    local rel="$1"
    shift
    mkdir -p "$(dirname "${SANDBOX}/${rel}")"
    printf '%s\n' "$@" >"${SANDBOX}/${rel}"
}

# make_sandbox: create an empty git repository in $SANDBOX.
make_sandbox() {
    SANDBOX="${BATS_TEST_TMPDIR}/repo"
    mkdir -p "${SANDBOX}"
    git -C "${SANDBOX}" init --quiet
    export SANDBOX
}
