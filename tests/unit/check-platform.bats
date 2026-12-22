#!/usr/bin/env bats
# check: operating system, architecture, identity, memory, CPUs and SELinux
# (AC-67) from fake os-release, uname, /proc/meminfo, nproc and getenforce.

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    load check_helper
    check_host
}

@test "platform: AlmaLinux 9 x86_64 matches the el9 profile" {
    run_check
    finding PASS platform.os
    finding PASS platform.arch
    assert_line --partial 'state platform.os=almalinux 9.9'
}

@test "platform: another EL9 rebuild is accepted by ID_LIKE and major version" {
    put etc/os-release 'ID="rocky"' 'ID_LIKE="rhel centos fedora"' 'VERSION_ID="9.6"' 'PLATFORM_ID="platform:el9"'
    run_check
    finding PASS platform.os
}

@test "platform: EL8 and EL10 are rejected as incompatible" {
    put etc/os-release 'ID="almalinux"' 'ID_LIKE="rhel centos fedora"' 'VERSION_ID="10.0"'
    run_check
    assert_failure 2
    finding FAIL platform.os
    [[ "$(finding_line platform.os)" == *'[incompatible]'* ]]
    put etc/os-release 'ID="almalinux"' 'ID_LIKE="rhel centos fedora"' 'VERSION_ID="8.10"'
    run_check
    finding FAIL platform.os
}

@test "platform: a non-EL distribution is rejected" {
    put etc/os-release 'ID="debian"' 'VERSION_ID="12"'
    run_check
    finding FAIL platform.os
}

@test "platform: a missing os-release fails closed as absent" {
    rm -f "${ROOT}/etc/os-release"
    run_check
    assert_failure 2
    [[ "$(finding_line platform.os)" == 'FAIL '*'[absent]'* ]]
}

@test "platform: a malformed os-release is reported as malformed" {
    put etc/os-release 'garbage without equals' 'ID='
    run_check
    [[ "$(finding_line platform.os)" == 'FAIL '*'[malformed]'* ]]
}

@test "platform: an os-release line is data, never executed" {
    # shellcheck disable=SC2016 # the command substitution is literal data
    put etc/os-release 'ID="almalinux$(touch /tmp/cpb-pwned)"' 'VERSION_ID="9.9"'
    run_check
    [[ ! -e /tmp/cpb-pwned ]]
    finding FAIL platform.os
}

@test "platform: another architecture is incompatible" {
    put data/uname-m aarch64
    run_check
    [[ "$(finding_line platform.arch)" == 'FAIL '*'[incompatible]'*aarch64* ]]
}

@test "platform: a missing uname leaves the architecture unverified and fails closed" {
    remove_tool uname
    run_check
    [[ "$(finding_line platform.arch)" == 'FAIL '*'[tool-missing]'* ]]
}

@test "platform: memory below one compile job fails with the shortfall" {
    put proc/meminfo 'MemTotal:        1000000 kB' 'MemAvailable:     800000 kB'
    run_check
    assert_failure 2
    [[ "$(finding_line platform.memory)" == 'FAIL '*'1200 MiB'* ]]
}

@test "platform: the job estimate follows the documented formula" {
    put data/nproc 24
    put proc/meminfo 'MemTotal:       32000000 kB' 'MemAvailable:   12288000 kB'
    run_check
    # floor(12000 MiB / 1200) = 10, min(24, 10) = 10
    [[ "$(finding_line platform.jobs)" == *'10 parallel jobs'* ]]
}

@test "platform: an unreadable /proc/meminfo is unverified and fails closed" {
    put proc/meminfo 'MemTotal: lots'
    run_check
    [[ "$(finding_line platform.memory)" == 'FAIL '*'[malformed]'* ]]
}

@test "platform: SELinux modes are reported from the host, never from a default" {
    local mode
    for mode in Disabled Permissive Enforcing; do
        put data/getenforce "${mode}"
        run_check
        finding INFO platform.selinux
        [[ "$(finding_line platform.selinux)" == *"${mode}"* ]]
        assert_line "state platform.selinux=${mode}"
    done
}

@test "platform: SELinux Enforcing is not claimed as compatible" {
    put data/getenforce Enforcing
    run_check
    [[ "$(finding_line platform.selinux)" == *'Enforcing compatibility is not claimed'* ]]
}

@test "platform: without getenforce the SELinux mode is unverified, not Disabled" {
    remove_tool getenforce
    run_check
    [[ "$(finding_line platform.selinux)" == 'UNVERIFIED '*'[tool-missing]'* ]]
    refute_line --partial 'state platform.selinux=Disabled'
}

@test "platform: an unexpected getenforce answer is malformed" {
    put data/getenforce 'maybe'
    run_check
    [[ "$(finding_line platform.selinux)" == 'UNVERIFIED '*'[malformed]'* ]]
}

@test "platform: a simulated root is labelled as such in test mode" {
    run_check
    assert_line --partial 'identity: euid 0 (simulated by the test fixture'
}
