#!/usr/bin/env bats
# policy-file-allow: CPB002,CPB011 fixtures model the CWP panel resources and /usr/local library copies
# check: CWP environment discovery: panel FPM services from systemd and
# /proc (AC-53), cwpsvc through NSS (AC-55), Monit and CSF state without
# changes (architecture §19, §20), inherited configuration and module
# inventories (§22).

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    load check_helper
    check_host
}

# move_panel <new exe>: the panel binary moves (CWP update), units follow
move_panel() {
    local new="$1"
    PANEL_EXE="${new}"
    put data/systemd/list-units
    panel_unit cwp-phpfpm.service 2234 "${new%/sbin/*}/etc/php-fpm.conf"
    panel_unit cwpsrv-phpfpm.service 2235 "${new%/sbin/*}/etc/php-fpm-cwpsrv.conf"
    fake_php "${new}" 'PHP 8.3.31 (fpm-fcgi) (built: Dec 20 2026 00:00:00)'
}

@test "cwp: each panel FPM service is identified by unit, executable and configuration" {
    run_check
    assert_success
    [[ "$(finding_line cwp.panel:cwp-phpfpm.service)" == 'PASS '*"exe ${PANEL_EXE}"*'config /usr/local/cwp/php71/etc/php-fpm.conf'*'PHP 8.3.30'* ]]
    [[ "$(finding_line cwp.panel:cwpsrv-phpfpm.service)" == 'PASS '*'config /usr/local/cwp/php71/etc/php-fpm-cwpsrv.conf'* ]]
}

@test "cwp: two services sharing one executable are told apart by their configuration" {
    run_check
    assert_line "state panel.cwp-phpfpm.service.exe=${PANEL_EXE}"
    assert_line "state panel.cwpsrv-phpfpm.service.exe=${PANEL_EXE}"
    assert_line 'state panel.cwp-phpfpm.service.config=/usr/local/cwp/php71/etc/php-fpm.conf'
    assert_line 'state panel.cwpsrv-phpfpm.service.config=/usr/local/cwp/php71/etc/php-fpm-cwpsrv.conf'
}

@test "cwp: recovery properties, hashes and mapped libraries are recorded" {
    run_check
    assert_line 'state panel.cwp-phpfpm.service.restart=always'
    assert_line 'state panel.cwp-phpfpm.service.onfailure=cwp-ai-robot@cwp-phpfpm.service'
    assert_line 'state panel.cwp-phpfpm.service.main_pid=1234 (volatile)'
    assert_line --partial "state panel.cwp-phpfpm.service.exe_sha256=sha256:"
    assert_line 'state panel.cwp-phpfpm.service.map:libpcre2-8.so.0.14.0=/usr/local/lib/libpcre2-8.so.0.14.0 inode 1003'
    assert_line 'state panel.cwp-phpfpm.service.map:libssl.so.3.5.10=/usr/lib64/libssl.so.3.5.10 inode 1001'
}

@test "cwp: a renamed panel prefix is discovered without any assumption (php71 to php83)" {
    move_panel /usr/local/cwp/php83/sbin/php-fpm
    run_check
    assert_success
    [[ "$(finding_line cwp.panel:cwp-phpfpm.service)" == 'PASS '*'/usr/local/cwp/php83/sbin/php-fpm'*'PHP 8.3.31'* ]]
}

@test "cwp: an arbitrary panel location is discovered" {
    move_panel /opt/vendor-panel/runtime/sbin/php-fpm
    run_check
    [[ "$(finding_line cwp.panel:cwpsrv-phpfpm.service)" == 'PASS '*'/opt/vendor-panel/runtime/sbin/php-fpm'* ]]
}

@test "cwp: nothing about the panel is hard-coded in the discovery code" {
    run grep -n -E 'php71|php83|8\.3\.|libpcre2-8\.so\.0\.|1234' "${CPB_REPO_ROOT}/lib/cwp.sh"
    assert_failure
}

@test "cwp: a hidden /proc entry is reported, not treated as an absent process" {
    rm -rf "${ROOT}/proc/1234"
    run_check
    [[ "$(finding_line cwp.panel:cwp-phpfpm.service)" == 'UNVERIFIED '*'[denied]'*'1234'*'not visible'*'not treated as absent'* ]]
}

@test "cwp: an unreadable executable link is denied evidence" {
    fail_tool readlink 'readlink: /proc/1234/exe: Permission denied'
    run_check
    [[ "$(finding_line cwp.panel:cwp-phpfpm.service)" == 'UNVERIFIED '*'[denied]'* ]]
}

# Contract migration (CR-P04-001): no panel binary is executed at all;
# the version comes from the panel build's php-config.
@test "cwp: a panel binary in a directory others can write is never executed" {
    put data/stat '/usr/local/cwp/php71/sbin|0|0|777|directory|-'
    run_check
    [[ ! -e "${ROOT}/data/sentinel/php" ]]
    [[ "$(finding_line cwp.panel:cwp-phpfpm.service)" == *'PHP 8.3.30 (php-config)'* ]]
}

@test "cwp: a mapped library that was deleted or replaced is an anomaly" {
    add proc/1234/maps '7f0000400000-7f0000500000 r-xp 00000000 fd:00 1009 /usr/local/lib/libpcre2-8.so.0.13.0 (deleted)'
    run_check
    [[ "$(finding_line cwp.panel:cwp-phpfpm.service)" == 'WARN '*'(deleted)'* ]]
}

@test "cwp: without panel services the panel protections cannot be verified" {
    put data/systemd/list-units
    run_check
    [[ "$(finding_line cwp.panel)" == 'WARN '*'[absent]'*'no CWP panel PHP-FPM service'* ]]
}

@test "cwp: other FPM services are listed and left alone" {
    set_unit php-fpm80.service LoadState=loaded ActiveState=active SubState=running MainPID=3000 \
        'ExecStart={ path=/opt/alt/php-fpm80/usr/sbin/php-fpm ; argv[]=/opt/alt/php-fpm80/usr/sbin/php-fpm --nodaemonize ; ignore_errors=no }'
    add data/systemd/list-units 'php-fpm80.service loaded active running PHP-FPM 8.0'
    run_check
    [[ "$(finding_line cwp.fpm:php-fpm80.service)" == 'INFO '*'/opt/alt/php-fpm80/usr/sbin/php-fpm'*'never managed'* ]]
}

@test "cwp: without systemctl services are unverified" {
    remove_tool systemctl
    run_check
    [[ "$(finding_line cwp.services)" == 'UNVERIFIED '*'[tool-missing]'* ]]
}

@test "cwp: cwpsvc is resolved through NSS with UID and GID kept apart" {
    run_check
    [[ "$(finding_line cwp.account:cwpsvc)" == 'PASS '*'uid 1001'*'gid 1002'* ]]
    assert_line 'state cwp.cwpsvc.user=cwpsvc uid 1001 gid 1002'
    assert_line 'state cwp.cwpsvc.group=cwpsvc gid 1002'
}

@test "cwp: other identities pass without assumptions (UID equal to GID, other numbers)" {
    put data/getent/passwd 'cwpsvc:x:2500:2500::/home/cwpsvc:/sbin/nologin'
    put data/getent/group 'cwpsvc:x:2500:'
    run_check
    finding PASS cwp.account:cwpsvc
}

@test "cwp: a missing cwpsvc user or group fails with an actionable diagnostic" {
    put data/getent/passwd 'root:x:0:0::/root:/bin/bash'
    run_check
    assert_failure 2
    [[ "$(finding_line cwp.account:cwpsvc)" == 'FAIL '*'[absent]'*'user cwpsvc'*'never creates'* ]]
    check_host
    put data/getent/group 'root:x:0:'
    run_check
    [[ "$(finding_line cwp.account:cwpsvc)" == 'FAIL '*'group cwpsvc'* ]]
}

@test "cwp: malformed NSS data is reported as malformed" {
    put data/getent/passwd 'cwpsvc:x:notanumber'
    run_check
    [[ "$(finding_line cwp.account:cwpsvc)" == 'FAIL '*'[malformed]'* ]]
}

@test "cwp: without getent the account is unverified and fails closed" {
    remove_tool getent
    run_check
    [[ "$(finding_line cwp.account:cwpsvc)" == 'FAIL '*'[tool-missing]'* ]]
}

@test "cwp: Monit not installed is a supported state" {
    run_check
    [[ "$(finding_line cwp.monit)" == 'INFO '*'not installed'*'never installed, enabled or started'* ]]
}

@test "cwp: Monit installed, active and not monitoring the target is kept apart (O-12)" {
    set_installed monit 0:5.33.0-1.el9
    set_unit monit.service LoadState=loaded ActiveState=active SubState=running MainPID=900
    put data/monit/summary 'Monit 5.33.0 uptime: 1d' "System 'fixture' OK"
    run_check
    [[ "$(finding_line cwp.monit)" == 'INFO '*'installed: yes'*'active: yes'*'configured: no'*'monitored: no'* ]]
}

@test "cwp: a configured and monitored target check is recognized" {
    set_installed monit 0:5.33.0-1.el9
    set_unit monit.service LoadState=loaded ActiveState=active SubState=running MainPID=900
    put etc/monit.d/php-fpm85 'check process php-fpm85 matching "/opt/alt/php-fpm85/usr/etc/php-fpm.conf"'
    put data/monit/summary "Process 'php-fpm85' OK"
    run_check
    # contract migration (CR-P04-001): "monit summary" may create the Monit
    # id file, so check runs no monit command; the configuration is still
    # recognized, monitoring is not verified (an optional diagnostic)
    [[ "$(finding_line cwp.monit)" == *'configured: yes (/etc/monit.d/php-fpm85)'*'monitored: not verified (check runs no monit command)'* ]]
    [[ ! -e "${ROOT}/.monit.id" ]]
}

@test "cwp: an installed but inactive Monit is not active" {
    set_installed monit 0:5.33.0-1.el9
    set_unit monit.service LoadState=loaded ActiveState=inactive SubState=dead MainPID=0
    run_check
    [[ "$(finding_line cwp.monit)" == *'installed: yes'*'active: no'*'monitored: no'* ]]
}

@test "cwp: the vendor Monit template is a reference, not active configuration" {
    put usr/local/cwpsrv/htdocs/resources/conf/monit.d/php-fpm85 '# cwp-monit-fast-v1: template'
    run_check
    [[ "$(finding_line cwp.monit.template)" == 'INFO '*'reference only'* ]]
}

@test "cwp: Monit monitoring is unverified without root" {
    set_identity 1000
    set_installed monit 0:5.33.0-1.el9
    set_unit monit.service LoadState=loaded ActiveState=active SubState=running MainPID=900
    run_check
    [[ "$(finding_line cwp.monit)" == *'monitored: unverified (unprivileged)'* ]]
    [[ ! -e "${ROOT}/data/monit/called" ]]
}

@test "cwp: duplicate CSF entries are reported and preserved (O-21)" {
    run_check
    [[ "$(finding_line cwp.csf)" == 'WARN '*'duplicate'*"exe:${PANEL_EXE}"*'never removed'* ]]
    [[ "$(finding_line cwp.csf)" == *'no entry for the target'* ]]
    grep -c "exe:${PANEL_EXE}" "${ROOT}/etc/csf/csf.pignore" | grep -qx 2
}

@test "cwp: CSF not installed is a supported state" {
    rm -rf "${ROOT}/etc/csf"
    run_check
    [[ "$(finding_line cwp.csf)" == 'INFO '*'[absent]'*'not installed'* ]]
}

# Contract migration (CR-P04-001): the binary is never executed, so its
# built-in modules ("-n -m") are pending for the build phase's isolated
# probe, and the scan directory comes from php-config instead of --ini.
# Duplicate extension directives are still found from the files.
@test "cwp: the global PHP inventory reads its version and scan directory passively" {
    fake_php /usr/local/bin/php 'PHP 8.3.30 (cli) (built: Dec  1 2026)' Core date mbstring sodium
    php_config /usr/local 8.3.30 /usr/local/php/php.d
    ln -s /usr/local/bin/php "${ROOT}/usr/bin/php" 2>/dev/null || { mkdir -p "${ROOT}/usr/bin" && ln -s /usr/local/bin/php "${ROOT}/usr/bin/php"; }
    put usr/local/bin/php.ini 'Configuration File (php.ini) Path: /usr/local/php' \
        'Loaded Configuration File:         /usr/local/php/php.ini' \
        'Scan for additional .ini files in: /usr/local/php/php.d' 'Additional .ini files parsed:      (none)'
    put usr/local/php/php.d/imagick.ini 'extension=imagick.so'
    put usr/local/php/php.d/sodium.ini 'extension=sodium.so'
    put usr/local/php/php.d/imagick2.ini 'extension = "imagick.so"'
    run_check
    local line
    line="$(finding_line cwp.php:/usr/local/bin/php)"
    [[ "${line}" == 'WARN '*'PHP 8.3.30 (php-config)'*'scan directory /usr/local/php/php.d'* ]]
    [[ "${line}" == *'built-in modules pending'* ]]
    [[ "${line}" == *'imagick loaded twice'* ]]
    [[ ! -e "${ROOT}/data/sentinel/php" ]]
    [[ "${line}" == *'never copied'* ]]
}

@test "cwp: no global PHP is a confirmed absence" {
    run_check
    [[ "$(finding_line cwp.php)" == 'INFO '*'[absent]'* ]]
}
