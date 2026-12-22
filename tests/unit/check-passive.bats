#!/usr/bin/env bats
# check is passive (CR-P04-001; architecture §2.1, §15, §21-22; AC-57,
# AC-61): it executes no existing PHP or panel binary, never runs dnf or
# monit, runs rpm -V only with --noscript, and leaves the host unchanged.
# The fixture tools simulate the side effects of the real programs
# (verify scripts, PHP startup, dnf logs and locks, the Monit id file), so
# a sentinel or an inventory difference proves an execution.
#
# Fixtures prove what check runs; they cannot prove that the real dnf, rpm
# or PHP has no side effects (that is why check does not run them).

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    load check_helper
    check_host
    P=/opt/alt/php-fpm85/usr
}

# busy_host: every source of an execution at once: global PHP with a scan
# directory, a target installation with a unit, Monit installed and
# active, a missing package that a repository provides.
busy_host() {
    fake_php /usr/local/bin/php 'PHP 8.3.30 (cli) (built: Dec  1 2026)' Core date
    put usr/local/bin/php.ini 'Scan for additional .ini files in: /usr/local/php/php.d'
    put usr/local/php/php.d/imagick.ini 'extension=imagick.so'
    fake_php "${P}/sbin/php-fpm" 'PHP 8.5.13 (fpm-fcgi) (built: Dec 1 2026 00:00:00)'
    fake_php "${P}/bin/php" 'PHP 8.5.13 (cli) (built: Dec 1 2026 00:00:00)'
    put "${P#/}/etc/php-fpm.conf" "include=${P}/etc/php-fpm.d/*.conf"
    set_unit php-fpm85.service LoadState=loaded ActiveState=active SubState=running MainPID=4000 \
        "ExecStart={ path=${P}/sbin/php-fpm ; argv[]=${P}/sbin/php-fpm --nodaemonize ; ignore_errors=no }" \
        FragmentPath=/usr/lib/systemd/system/php-fpm85.service
    set_installed monit 0:5.33.0-1.el9
    set_unit monit.service LoadState=loaded ActiveState=active SubState=running MainPID=900
    put data/monit/summary "Process 'php-fpm85' OK"
    set_missing c-client-devel
    set_available c-client-devel 2007f-30.el9 x86_64 epel
}

# inventory: every object of the fixture host with type, mode, size, link
# target and content digest. data/ holds the fake tools' answers and their
# sentinels and is inventoried too, except data/rpm/calls, the fake rpm's
# record of its own arguments (created before the first inventory).
inventory() {
    # shellcheck disable=SC2153 # ROOT is set by check_host
    (cd "${ROOT}" && find . -path ./data/rpm/calls -prune -o -printf '%p %y %m %s %l\n' | LC_ALL=C sort &&
        find . -path ./data/rpm/calls -prune -o -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum)
}

sentinels() {
    local f
    for f in "${ROOT}/data/sentinel"/* "${ROOT}/var/log/dnf"*.log "${ROOT}/var/cache/dnf/metadata_lock.pid" \
        "${ROOT}/.monit.id" "${ROOT}/data/dnf/calls"; do
        [[ -e "${f}" ]] && printf '%s\n' "${f#"${ROOT}"}"
    done
    return 0
}

@test "passive: rpm -V never runs package verify scripts" {
    run_check
    assert_success
    grep -q -- '-V' "${ROOT}/data/rpm/calls"
    local call
    while IFS= read -r call; do
        [[ " ${call} " == *' --noscript '* ]] || {
            echo "rpm -V without --noscript: ${call}" >&2
            return 1
        }
    done < <(grep -- '-V' "${ROOT}/data/rpm/calls")
    [[ ! -e "${ROOT}/data/sentinel/verify-script" ]]
}

@test "passive: no existing PHP or panel binary is executed" {
    busy_host
    run_check
    [[ ! -e "${ROOT}/data/sentinel/php" ]] || {
        cat "${ROOT}/data/sentinel/php" >&2
        return 1
    }
    [[ ! -e "${ROOT}/data/sentinel/php-startup" ]]
}

@test "passive: dnf is never run, so it writes no log and takes no lock" {
    busy_host
    run_check
    [[ ! -e "${ROOT}/data/dnf/calls" ]]
    [[ ! -e "${ROOT}/var/log/dnf.log" && ! -e "${ROOT}/var/cache/dnf/metadata_lock.pid" ]]
}

@test "passive: monit is never run" {
    busy_host
    run_check
    [[ ! -e "${ROOT}/.monit.id" ]]
}

@test "passive: the fixture host is unchanged by check, as root and unprivileged" {
    busy_host
    put data/rpm/calls
    local before
    before="$(inventory)"
    run_check
    run sentinels
    assert_output ''
    [[ "$(inventory)" == "${before}" ]] || {
        diff <(printf '%s\n' "${before}") <(inventory) >&2
        return 1
    }
    set_identity 1000
    before="$(inventory)"
    run_check
    [[ "$(inventory)" == "${before}" ]]
}

@test "passive: the target version comes from php-config, never from the binary" {
    busy_host
    run_check
    assert_line 'state target.version=PHP 8.5.13'
    [[ "$(finding_line target.state)" == *'PHP 8.5.13 (php-config)'* ]]
}

@test "passive: a runtime without passive version evidence is required evidence missing" {
    busy_host
    rm -f "${ROOT}${P}/bin/php-config"
    run_check
    assert_failure 2
    run finding_line target.state
    assert_output --regexp '^UNVERIFIED +target\.state \[insufficient\] '
    assert_output --partial 'check executes no program'
    assert_output --partial 'required evidence'
}

@test "passive: missing package availability is required evidence that check does not establish" {
    busy_host
    run_check
    assert_failure 2
    run finding_line packages.c-client-devel
    assert_output --regexp '^UNVERIFIED +packages\.c-client-devel \[insufficient\] '
    assert_output --partial 'check never runs dnf'
    assert_output --partial 'required evidence'
}

@test "passive: repositories are read from the configuration" {
    run_check
    [[ "$(finding_line repositories.epel)" == 'PASS '*'enabled in /etc/yum.repos.d'* ]]
}

@test "passive: a dnf.conf with its own reposdir leaves repositories unverified" {
    put etc/dnf/dnf.conf '[main]' 'gpgcheck=1' 'reposdir=/srv/repos'
    run_check
    assert_failure 2
    run finding_line repositories.config
    assert_output --regexp '^UNVERIFIED +repositories\.config \[insufficient\] '
}

@test "passive: global PHP version and scan directory come from php-config" {
    busy_host
    php_config /usr/local 8.3.30 /usr/local/php/php.d
    put usr/local/php/php.d/imagick2.ini 'extension = "imagick.so"'
    run_check
    run finding_line cwp.php:/usr/local/bin/php
    assert_output --partial 'PHP 8.3.30 (php-config)'
    assert_output --partial 'imagick loaded twice'
    assert_output --partial 'built-in modules pending'
}

@test "passive: the panel version comes from php-config beside the running executable" {
    run_check
    [[ "$(finding_line cwp.panel:cwp-phpfpm.service)" == *'PHP 8.3.30 (php-config)'* ]]
}

@test "passive: monitoring is not verified without running monit, and does not decide the result" {
    busy_host
    run_check
    [[ "$(finding_line cwp.monit)" == *'monitored: not verified (check runs no monit command)'* ]]
}

@test "passive: the execution interface refuses during discovery" {
    source "${CPB_REPO_ROOT}/lib/util.sh"
    source "${CPB_REPO_ROOT}/lib/host.sh"
    cpb_host_init ''
    cpb_discovery_passive
    run cpb_trusted_exec /usr/bin/true
    assert_failure
    run --separate-stderr bash -c 'source "$1/lib/util.sh"; source "$1/lib/host.sh"; cpb_host_init ""; cpb_discovery_passive
        cpb_trusted_exec /usr/bin/true; echo "${CPB_EV}|${CPB_ERR}"' _ "${CPB_REPO_ROOT}"
    assert_output 'untrusted|discovery executes no existing program (passive)'
}
