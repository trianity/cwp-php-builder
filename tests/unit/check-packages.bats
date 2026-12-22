#!/usr/bin/env bats
# check: repositories and package state per selected package (AC-51):
# installed and compatible, installed but incompatible, missing but
# available, missing and unavailable, conflicting. Read-only: rpm queries
# and cache-only dnf; no metadata refresh, no installation, no reinstall.

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    load check_helper
    check_host
}

@test "packages: every installed selected package is installed and compatible" {
    run_check
    assert_success
    local p
    for p in "${CHECK_PACKAGES[@]}"; do
        finding PASS "packages.${p}"
        [[ "$(finding_line "packages.${p}")" == *'installed and compatible'* ]]
    done
    [[ "$(finding_line packages.install)" == *'none'* ]]
}

@test "packages: enabled repositories pass" {
    run_check
    finding PASS repositories.baseos
    finding PASS repositories.appstream
    finding PASS repositories.epel
}

# Contract migration (CR-P04-001): check never runs dnf; repositories come
# from their configuration, so the disabled state is set there.
@test "packages: an approved repository that is not enabled fails with the command, never enabled" {
    put etc/yum.repos.d/epel.repo '[epel]' 'name=EPEL 9' 'enabled=0'
    run_check
    assert_failure 2
    finding FAIL repositories.epel
    [[ "$(finding_line repositories.epel)" == *'dnf config-manager --set-enabled epel'* ]]
    [[ ! -e "${ROOT}/data/dnf/calls" ]]
    [[ "$(cat "${ROOT}/etc/yum.repos.d/epel.repo")" == *'enabled=0'* ]]
}

# Contract migration (CR-P04-001): availability needs repository metadata,
# which only dnf reads, and check never runs dnf. A missing package is
# listed for installation, and its availability is required evidence that
# check does not establish, so the result is not a pass.
@test "packages: a missing package is listed for installation, and its availability is not claimed" {
    set_missing openssl-devel
    set_available openssl-devel 1:3.5.1-1.el9 x86_64 appstream
    run_check
    assert_failure 2
    [[ "$(finding_line packages.openssl-devel)" == 'UNVERIFIED '*'[insufficient] missing, availability unverified: not established from appstream'*'never runs dnf'* ]]
    [[ "$(finding_line packages.install)" == *openssl-devel* ]]
}

# Contract migration (CR-P04-001): unavailability is not established
# without dnf either; the finding still names the expected repository.
@test "packages: a missing package names the repository that should provide it" {
    set_missing libsodium-devel
    run_check
    assert_failure 2
    [[ "$(finding_line packages.libsodium-devel)" == 'UNVERIFIED '*'[insufficient] missing, availability unverified: not established from epel'* ]]
}

# Contract migration (CR-P04-001): where a package is available is
# repository metadata; check never claims it, from any repository.
@test "packages: a package available only from an unlisted repository is never claimed available" {
    set_missing libsodium-devel
    set_available libsodium-devel 1.0.20-1.el9 x86_64 vendor-repo
    run_check
    assert_failure 2
    [[ "$(finding_line packages.libsodium-devel)" == 'UNVERIFIED '*'not established'* ]]
    [[ "$(finding_line packages.libsodium-devel)" != *vendor-repo* ]]
}

@test "packages: a package of another architecture is installed but incompatible" {
    set_installed zlib-devel 0:1.2.11-40.el9 i686
    run_check
    assert_failure 2
    [[ "$(finding_line packages.zlib-devel)" == 'FAIL '*'[incompatible] installed but incompatible'*i686* ]]
}

@test "packages: unsatisfied package dependencies make an installed package incompatible" {
    set_verify c-client-devel 'Unsatisfied dependencies for c-client-devel-2007f-30.el9.x86_64:' \
        '	c-client(x86-64) = 2007f-30.el9 is needed by (installed) c-client-devel-2007f-30.el9.x86_64'
    run_check
    [[ "$(finding_line packages.c-client-devel)" == 'FAIL '*'installed but incompatible'*'c-client(x86-64) = 2007f-30.el9'* ]]
}

@test "packages: two installed versions of one package are conflicting" {
    put data/rpm/installed/openssl-devel 'openssl-devel|1:3.5.1-1.el9|x86_64' 'openssl-devel|1:3.2.2-6.el9|x86_64'
    run_check
    [[ "$(finding_line packages.openssl-devel)" == 'FAIL '*'conflicting versions'* ]]
}

# Contract migration (CR-P04-001): the requirements of an available
# package are repository metadata; without dnf a possible conflict is not
# detected by check, and the missing package keeps the result from passing.
# The build phase resolves it with dnf under the lock.
@test "packages: a missing package whose requirements may conflict never passes" {
    set_missing libsodium-devel
    set_available libsodium-devel 1.0.20-1.el9 x86_64 epel
    set_installed libsodium 0:1.0.18-8.el9
    put data/dnf/requires/libsodium-devel 'libsodium(x86-64) = 1.0.20-1.el9' 'pkgconfig'
    run_check
    assert_failure 2
    [[ "$(finding_line packages.libsodium-devel)" == 'UNVERIFIED '*'not established'* ]]
}

@test "packages: compatibility is judged from metadata, not from observed versions" {
    set_installed openssl-devel 1:9.9.9-1.el9
    run_check
    finding PASS packages.openssl-devel
}

@test "packages: a second run with the same state gives the same package report" {
    set_missing openssl-devel
    set_available openssl-devel 1:3.5.1-1.el9 x86_64 appstream
    run_check
    local first
    first="$(printf '%s\n' "${lines[@]}" | grep -E '^[A-Z]+ +(packages|repositories)\.')"
    run_check
    [[ "$(printf '%s\n' "${lines[@]}" | grep -E '^[A-Z]+ +(packages|repositories)\.')" == "${first}" ]]
}

# Contract migration (CR-P04-001): stricter than before; not even a
# cache-only dnf call (it writes logs and takes locks).
@test "packages: dnf is never run, so it cannot install, refresh or change anything" {
    set_missing openssl-devel
    set_available openssl-devel
    run_check
    [[ ! -e "${ROOT}/data/dnf/calls" ]]
}

# Contract migration (CR-P04-001): the metadata cache is never consulted,
# so its absence changes nothing; a missing package is insufficient
# evidence either way.
@test "packages: without cached metadata a missing package is insufficient evidence" {
    set_missing openssl-devel
    put data/dnf/nocache
    run_check
    assert_failure 2
    [[ "$(finding_line packages.openssl-devel)" == 'UNVERIFIED '*'[insufficient]'* ]]
    finding PASS packages.gcc
}

@test "packages: an unprivileged run reads repository configuration and never runs dnf" {
    set_identity 1000
    set_missing openssl-devel
    run_check
    [[ ! -e "${ROOT}/data/dnf/calls" ]]
    # contract migration (CR-P04-001): the same passive evidence as root
    [[ "$(finding_line repositories.epel)" == *'[present]'*'enabled in /etc/yum.repos.d'* ]]
    [[ "$(finding_line packages.openssl-devel)" == 'UNVERIFIED '*'[insufficient]'* ]]
    finding PASS packages.gcc
}

@test "packages: a disabled repository section is not enabled for an unprivileged run" {
    set_identity 1000
    put etc/yum.repos.d/epel.repo '[epel]' 'name=EPEL 9' 'enabled=0'
    run_check
    finding FAIL repositories.epel
}

@test "packages: a missing rpm fails closed" {
    remove_tool rpm
    run_check
    assert_failure 2
    [[ "$(finding_line packages.rpm)" == 'FAIL '*'[tool-missing]'* ]]
}

@test "packages: a denied rpm database is reported as denied" {
    fail_tool rpm 'error: cannot open Packages index using sqlite - Permission denied (13)'
    run_check
    [[ "$(finding_line packages.rpm)" == 'FAIL '*'[denied]'* ]]
}

@test "packages: malformed rpm output is reported as malformed" {
    put data/rpm/installed/gcc 'this is not a package line'
    run_check
    [[ "$(finding_line packages.gcc)" == 'FAIL '*'[malformed]'* ]]
}

# Contract migration (CR-P04-001): dnf is never run, so its absence
# changes nothing in check; repositories come from their configuration.
@test "packages: a missing dnf changes nothing, because check never runs it" {
    remove_tool dnf
    run_check
    assert_success
    no_finding FAIL repositories.dnf
    finding PASS repositories.epel
}

@test "packages: the package state is part of the pre-operation state" {
    run_check
    assert_line 'state packages.gcc=installed 0:1.0-1.el9 x86_64'
    set_missing gcc
    run_check
    assert_line 'state packages.gcc=missing'
}

@test "packages: a repository that is not configured at all says so" {
    set_identity 1000
    rm -f "${ROOT}/etc/yum.repos.d/epel.repo"
    run_check
    [[ "$(finding_line repositories.epel)" == *'not configured'*'install its repository configuration'* ]]
}

@test "packages: an unprivileged run does not claim that nothing needs installing" {
    set_identity 1000
    set_missing openssl-devel
    run_check
    # contract migration (CR-P04-001): the same list as root, never "none"
    [[ "$(finding_line packages.install)" == *'once their availability is established): openssl-devel'* ]]
}

# Operator decision (P04-A): three missing-package states are kept apart;
# check can currently establish only "availability unverified", and
# unknown availability is never reported as confirmed unavailability.
@test "packages: a missing package is availability unverified, never confirmed unavailable" {
    set_missing libsodium-devel
    run_check
    assert_failure 2
    local line
    line="$(finding_line packages.libsodium-devel)"
    [[ "${line}" == *'availability unverified'*'neither confirmed available nor confirmed unavailable'* ]]
    [[ "${line}" != *'missing and unavailable'* && "${line}" != *'missing but available'* ]]
    assert_line 'state packages.libsodium-devel.availability=unverified'
}

@test "packages: a private-decision package names its basis, not repository metadata" {
    # shellcheck source=lib/report.sh
    source "${CPB_REPO_ROOT}/lib/util.sh"
    source "${CPB_REPO_ROOT}/lib/log.sh"
    source "${CPB_REPO_ROOT}/lib/report.sh"
    source "${CPB_REPO_ROOT}/lib/packages.sh"
    cpb_report_begin
    run _cpb_pkg_report_missing uw-imap-devel private-decision none
    assert_output --regexp '^FAIL +packages\.uw-imap-devel \[absent\] missing, no approved source: private-decision package'
    assert_output --partial 'repository availability not inspected'
}

# --- P04-A2 CR-P04A-004: the repository configuration grammar -------------------
# Each case replaces only the EPEL definition; the control (the fixture's
# valid file) passes first. dnf is never run (Q-15 stays pending).

epel_repo() { put etc/yum.repos.d/epel.repo "$@"; }
epel_pass() {
    run_check
    assert_success
    [[ "$(finding_line repositories.epel)" == 'PASS '*'approved repository enabled'* ]]
    [[ -z "$(finding_line repositories.config)" ]]
}
# epel_unverified <evidence> <detail part>: never PASS, never "absent"
epel_unverified() {
    run_check
    assert_failure 2
    [[ "$(finding_line repositories.epel)" == "UNVERIFIED repositories.epel [$1]"*"$2"* ]] || {
        printf 'got: %s\n' "$(finding_line repositories.epel)" >&2
        return 1
    }
    assert_line 'state repositories.epel=unverified'
    [[ ! -e "${ROOT}/var/cache/dnf/metadata_lock.pid" ]]
}

@test "repo grammar: whitespace inside the brackets is a malformed ID, never epel (re-review)" {
    epel_pass
    epel_repo '[ep el]' 'name=EPEL 9' 'enabled=1'
    epel_unverified insufficient 'not established: the configuration was not fully understood (epel.repo:1: malformed repository ID)'
    [[ "$(finding_line repositories.config)" == 'UNVERIFIED repositories.config [malformed]'*'epel.repo:1: malformed repository ID'* ]]
}

@test "repo grammar: blanks around the header, key and value are permitted" {
    epel_repo '  [epel]  ' '  name = EPEL 9' $'\tenabled\t=\t1  ' '# comment' '; comment'
    epel_pass
}

@test "repo grammar: padding inside the brackets is malformed (conservative)" {
    epel_repo '[ epel ]' 'enabled=1'
    epel_unverified insufficient 'malformed repository ID'
}

@test "repo grammar: an unterminated or empty header is malformed" {
    epel_repo '[epel' 'enabled=1'
    epel_unverified insufficient 'epel.repo:1: malformed section header'
    epel_repo '[]' 'enabled=1'
    epel_unverified insufficient 'epel.repo:1: malformed repository ID'
}

@test "repo grammar: an option before any section is reported" {
    epel_repo 'enabled=1' '[epel]' 'enabled=1'
    run_check
    [[ "$(finding_line repositories.config)" == 'UNVERIFIED repositories.config [malformed]'*'epel.repo:1: option enabled before any section'* ]]
    # epel itself is validly declared and enabled
    [[ "$(finding_line repositories.epel)" == PASS* ]]
    assert_failure 2
}

@test "repo grammar: a missing section is not configured, never assumed" {
    epel_repo '# no repositories here'
    run_check
    assert_failure 2
    [[ "$(finding_line repositories.epel)" == 'FAIL '*'repository epel is not configured'* ]]
}

@test "repo grammar: a duplicate declaration is unverified" {
    epel_repo '[epel]' 'enabled=1'
    put etc/yum.repos.d/epel-copy.repo '[epel]' 'enabled=1'
    epel_unverified malformed 'declared more than once (epel-copy.repo:1, epel.repo:1)'
    rm "${ROOT}/etc/yum.repos.d/epel-copy.repo"
    epel_pass
}

@test "repo grammar: contradictory enabled values are unverified" {
    epel_repo '[epel]' 'enabled=1' 'enabled=0'
    epel_unverified malformed 'contradictory enabled values (epel.repo:3)'
}

@test "repo grammar: an enabled value that is not understood is unverified" {
    epel_repo '[epel]' 'enabled=1 # inline'
    epel_unverified malformed 'enabled value not understood (epel.repo:2)'
    epel_repo '[epel]' 'enabled=True'
    epel_pass
    epel_repo '[epel]' 'enabled=off'
    run_check
    [[ "$(finding_line repositories.epel)" == 'FAIL '*'configured but disabled'* ]]
}

@test "repo grammar: an unreadable repository file is unverified, never skipped" {
    ((EUID != 0)) || skip 'root reads any file'
    chmod 000 "${ROOT}/etc/yum.repos.d/epel.repo"
    epel_unverified insufficient 'epel.repo cannot be read'
    [[ "$(finding_line repositories.config)" == 'UNVERIFIED repositories.config [denied]'*'epel.repo cannot be read'* ]]
    chmod 0644 "${ROOT}/etc/yum.repos.d/epel.repo"
    epel_pass
}

@test "repo grammar: a repository file that is not a regular file is unverified" {
    rm "${ROOT}/etc/yum.repos.d/epel.repo"
    mkdir "${ROOT}/etc/yum.repos.d/epel.repo"
    epel_unverified insufficient 'epel.repo is not a regular file'
}

@test "repo grammar: a continuation line belongs to its option" {
    epel_repo '[epel]' 'baseurl=https://mirror.example.invalid/a' '  https://mirror.example.invalid/b' 'enabled=1'
    epel_pass
}
