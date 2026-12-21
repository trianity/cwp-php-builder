#!/usr/bin/env bats
# build.sh command-line contract: help, usage errors, dispatch.

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
}

@test "cli: without arguments prints usage to stderr and exits 1" {
    run --separate-stderr "${BUILD_SH}"
    assert_failure 1
    assert_output ''
    [[ "${stderr}" == *'usage: build.sh [options] <command> [<version>]'* ]]
}

@test "cli: --help prints usage to stdout and exits 0" {
    run --separate-stderr "${BUILD_SH}" --help
    assert_success
    assert_line 'usage: build.sh [options] <command> [<version>]'
    assert_line --partial '  plan <version>'
    [[ -z "${stderr}" ]]
}

@test "cli: -h and the help command print the same usage as --help" {
    run "${BUILD_SH}" --help
    local expected="${output}"
    run "${BUILD_SH}" -h
    assert_success
    assert_output "${expected}"
    run "${BUILD_SH}" help
    assert_success
    assert_output "${expected}"
}

@test "cli: help documents the exit codes" {
    run "${BUILD_SH}" --help
    assert_line --regexp '^  7 +version or target not resolvable'
    assert_line --regexp '^  8 +invalid profile data'
}

@test "cli: unknown command is rejected" {
    run --separate-stderr "${BUILD_SH}" frobnicate 8.5.14
    assert_failure 1
    assert_output ''
    [[ "${stderr}" == *'build.sh: error: unknown command: frobnicate'* ]]
}

@test "cli: unknown option is rejected" {
    run --separate-stderr "${BUILD_SH}" --bogus plan 8.5.14
    assert_failure 1
    assert_output ''
    [[ "${stderr}" == *'unknown option: --bogus'* ]]
}

@test "cli: short option bundles are not accepted" {
    run --separate-stderr "${BUILD_SH}" -hx
    assert_failure 1
    [[ "${stderr}" == *'unknown option: -hx'* ]]
}

@test "cli: --os without a value is rejected" {
    run --separate-stderr "${BUILD_SH}" plan 8.5.14 --os
    assert_failure 1
    [[ "${stderr}" == *'option --os requires a value'* ]]
}

@test "cli: --profile-dir without a value is rejected" {
    run --separate-stderr "${BUILD_SH}" --profile-dir
    assert_failure 1
    [[ "${stderr}" == *'option --profile-dir requires a value'* ]]
}

@test "cli: an option given twice is rejected" {
    run --separate-stderr "${BUILD_SH}" --os el9 --os el9 plan 8.5.14
    assert_failure 1
    [[ "${stderr}" == *'option --os given more than once'* ]]
}

@test "cli: plan without a version is rejected" {
    run --separate-stderr "${BUILD_SH}" plan
    assert_failure 1
    assert_output ''
    [[ "${stderr}" == *'plan requires exactly one version'* ]]
}

@test "cli: plan with excess arguments is rejected" {
    run --separate-stderr "${BUILD_SH}" plan 8.5.14 8.5.13
    assert_failure 1
    assert_output ''
    [[ "${stderr}" == *'plan requires exactly one version'* ]]
}

@test "cli: help with arguments is rejected" {
    run --separate-stderr "${BUILD_SH}" help plan
    assert_failure 1
    [[ "${stderr}" == *'help takes no arguments'* ]]
}

@test "cli: -- ends option parsing" {
    run --separate-stderr "${BUILD_SH}" plan -- --os
    assert_failure 1
    [[ "${stderr}" == *"malformed version '--os'"* ]]
}

@test "cli: documented but unimplemented commands are refused" {
    local cmd
    for cmd in check fetch build install verify rollback status; do
        run --separate-stderr "${BUILD_SH}" "${cmd}" 8.5.14
        assert_failure 1
        assert_output ''
        [[ "${stderr}" == *"command '${cmd}' is not available yet"* ]]
    done
}

@test "cli: activation and recovery are separate commands of later milestones" {
    run --separate-stderr "${BUILD_SH}" activate 20261221T000000Z-0123abcd
    assert_failure 1
    assert_output ''
    [[ "${stderr}" == *"command 'activate' is not available yet (roadmap P11A)"* ]]
    run --separate-stderr "${BUILD_SH}" recover
    assert_failure 1
    [[ "${stderr}" == *"command 'recover' is not available yet (roadmap P11A)"* ]]
    run --separate-stderr "${BUILD_SH}" rollback 8.5
    [[ "${stderr}" == *"command 'rollback' is not available yet (roadmap P11A)"* ]]
}

@test "cli: help documents independent build and activation" {
    run "${BUILD_SH}" --help
    assert_success
    assert_output --partial 'activate <build-id>'
    assert_output --partial 'recover'
    assert_output --partial 'A version alone does not identify a build'
}

@test "cli: a bare version (install shorthand) is refused" {
    run --separate-stderr "${BUILD_SH}" 8.5.14
    assert_failure 1
    [[ "${stderr}" == *"command 'install' is not available yet"* ]]
}

@test "cli: architecture options of later milestones are refused" {
    local opt
    for opt in --jobs --force --keep-work --debug; do
        run --separate-stderr "${BUILD_SH}" "${opt}" plan 8.5.14
        assert_failure 1
        [[ "${stderr}" == *"option ${opt} is not available yet"* ]]
    done
}

@test "cli: --profile-dir is refused without the test switch" {
    run --separate-stderr "${BUILD_SH}" --profile-dir "${BATS_TEST_TMPDIR}" plan 8.5.14
    assert_failure 1
    assert_output ''
    [[ "${stderr}" == *'--profile-dir is a test-only option'* ]]
}

@test "cli: --profile-dir is refused for root even with the test switch" {
    ((EUID == 0)) || skip 'needs root; the unprivileged path is covered by the plan tests'
    CPB_TEST_ALLOW_PROFILE_DIR=1 run --separate-stderr \
        "${BUILD_SH}" --profile-dir "${BATS_TEST_TMPDIR}" plan 8.5.14
    assert_failure 1
    [[ "${stderr}" == *'--profile-dir is refused for root'* ]]
}

@test "cli: help works from another working directory" {
    cd "${BATS_TEST_TMPDIR}"
    run "${BUILD_SH}" --help
    assert_success
    assert_line --partial '  plan <version>'
}
