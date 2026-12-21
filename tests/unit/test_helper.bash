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

# --- builder (P03) -----------------------------------------------------------

BUILD_SH="${CPB_REPO_ROOT}/build.sh"
FIXTURE_PROFILES="${CPB_REPO_ROOT}/tests/fixtures/profiles/basic"
export BUILD_SH FIXTURE_PROFILES

# copy_profiles: copy the basic fixture profile tree to $PROFILES, which
# tests may then modify.
copy_profiles() {
    PROFILES="${BATS_TEST_TMPDIR}/profiles"
    cp -R "${FIXTURE_PROFILES}" "${PROFILES}"
    chmod -R o-w "${PROFILES}"
    export PROFILES
}

# run_fixture_plan <args...>: run "build.sh plan" against $PROFILES through
# the test-only --profile-dir switch, with stdout and stderr kept apart.
run_fixture_plan() {
    CPB_TEST_ALLOW_PROFILE_DIR=1 run --separate-stderr \
        "${BUILD_SH}" --profile-dir "${PROFILES}" plan "$@"
}

# native_utf8_locale: print an installed UTF-8 locale other than C, in which
# Bash regex ranges such as [0-9] may match non-ASCII characters; print
# nothing if there is none.
native_utf8_locale() {
    locale -a 2>/dev/null | grep -m1 -iE '^[a-z]{2}_[a-z]{2}\.utf-?8$' || true
}
