#!/usr/bin/env bats
# Test-mode isolation (CR-P04-019, architecture §2.1): an explicit
# --test-root or --profile-dir is either a valid, authorized fixture or a
# usage error (exit 1) before version resolution and before any discovery.
# It never silently selects the production host or the repository profiles.

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    load check_helper
    check_host
}

# rejected <expected stderr part> <build.sh arguments...>: exit 1, nothing on
# stdout (no report, no discovery), the diagnostic on stderr. The version is
# unknown on purpose: reaching resolution would give exit 7.
rejected() {
    local want="$1"
    shift
    run --separate-stderr env CPB_TEST_ALLOW_TEST_ROOT=1 CPB_TEST_ALLOW_PROFILE_DIR=1 "${BUILD_SH}" "$@"
    assert_failure 1
    assert_output ''
    [[ "${stderr}" == *"${want}"* ]] || {
        printf 'stderr: %s\n' "${stderr}" >&2
        return 1
    }
}

@test "test root: an empty --test-root is a usage error, never production discovery" {
    rejected '--test-root requires a non-empty' --test-root '' check 8.5.99
    rejected '--test-root requires a non-empty' --test-root '' check 8.5.14
    rejected '--test-root requires a non-empty' --profile-dir "${CHECK_PROFILES}" --test-root '' check 8.5.14
}

@test "test root: a missing --test-root value is a usage error" {
    rejected 'option --test-root requires a value' check 8.5.14 --test-root
}

@test "test root: a relative --test-root is a usage error" {
    cd "${BATS_TEST_TMPDIR}"
    rejected '--test-root requires an absolute path' --test-root host check 8.5.99
    rejected '--test-root requires an absolute path' --test-root ./host check 8.5.99
    rejected '--test-root requires an absolute path' --test-root --workspace check 8.5.99
}

@test "test root: a nonexistent --test-root is a usage error" {
    rejected '--test-root: not a directory' --test-root "${BATS_TEST_TMPDIR}/missing" check 8.5.99
}

@test "test root: a --test-root that is not a directory is a usage error" {
    : >"${BATS_TEST_TMPDIR}/file"
    rejected '--test-root: not a directory' --test-root "${BATS_TEST_TMPDIR}/file" check 8.5.99
}

@test "test root: / and paths that are not canonical are refused" {
    rejected '--test-root: the host root' --test-root / check 8.5.99
    rejected '--test-root requires a normalized' --test-root "${ROOT}/../host" check 8.5.99
    rejected '--test-root requires a normalized' --test-root "${ROOT}/./" check 8.5.99
    rejected '--test-root requires a normalized' --test-root "/${ROOT}" check 8.5.99
    ln -s / "${BATS_TEST_TMPDIR}/slash"
    rejected '--test-root: not canonical' --test-root "${BATS_TEST_TMPDIR}/slash" check 8.5.99
    ln -s "${ROOT}" "${BATS_TEST_TMPDIR}/alias"
    rejected '--test-root: not canonical' --test-root "${BATS_TEST_TMPDIR}/alias" check 8.5.99
    ln -s "${BATS_TEST_TMPDIR}/gone" "${BATS_TEST_TMPDIR}/dangling"
    rejected '--test-root: not a directory' --test-root "${BATS_TEST_TMPDIR}/dangling" check 8.5.99
}

@test "test root: a fixture that others can change is refused" {
    chmod 0777 "${ROOT}"
    rejected '--test-root: writable by group or others' --test-root "${ROOT}" check 8.5.99
    chmod 0755 "${ROOT}"
    chmod 0775 "${ROOT}/bin"
    rejected '--test-root: writable by group or others' --test-root "${ROOT}" check 8.5.99
}

@test "test root: the authorization switch must be exactly 1" {
    local value
    for value in '' 0 yes true ' 1' '1 '; do
        run --separate-stderr env "CPB_TEST_ALLOW_TEST_ROOT=${value}" CPB_TEST_ALLOW_PROFILE_DIR=1 \
            "${BUILD_SH}" --test-root "${ROOT}" check 8.5.99
        assert_failure 1
        assert_output ''
        [[ "${stderr}" == *'--test-root is a test-only option'* ]]
    done
}

@test "test root: inherited fixture variables without --test-root select nothing" {
    run --separate-stderr env CPB_TEST_ROOT="${ROOT}" CPB_TEST_ALLOW_TEST_ROOT=1 CPB_TEST_INTERNAL_FAULT=1 \
        CPB_TEST_TOOL_TIMEOUT=1 "${BUILD_SH}" check 8.5.99
    assert_failure 7
    assert_output ''
    run --separate-stderr env CPB_TEST_ROOT="${ROOT}" CPB_TEST_ALLOW_TEST_ROOT=1 "${BUILD_SH}" help
    assert_success
    refute_output --partial simulated
}

@test "test root: an empty --profile-dir is a usage error, never the repository profiles" {
    rejected '--profile-dir requires a non-empty' --profile-dir '' plan 8.5.14
    rejected '--profile-dir requires a non-empty' --profile-dir '' --test-root "${ROOT}" check 8.5.14
}

@test "test root: --profile-dir keeps its switch requirement" {
    run --separate-stderr env CPB_TEST_ALLOW_PROFILE_DIR= "${BUILD_SH}" --profile-dir "${CHECK_PROFILES}" plan 8.5.14
    assert_failure 1
    assert_output ''
    [[ "${stderr}" == *'--profile-dir is a test-only option'* ]]
}

@test "test root: a valid fixture still runs" {
    run_check
    assert_success
    assert_line --partial 'identity: euid 0 (simulated by the test fixture'
}
