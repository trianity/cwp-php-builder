#!/usr/bin/env bats
# policy-file-allow: CPB011 fixtures model the global linker configuration and /usr/local library copies
# check: environment fingerprint elements (architecture §17,
# el9-integration §5.2). P04 records every element as stable state; the
# comparison between build and activation and the revalidation are P11A.

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    load check_helper
    check_host
}

fp() { printf '%s\n' "${lines[@]}" | grep '^fingerprint sha256:'; }
state_of() { printf '%s\n' "${lines[@]}" | grep -E "^state $1=" || true; }

@test "fingerprint: two runs on an unchanged host give the same fingerprint" {
    run_check
    local first
    first="$(fp)"
    [[ -n "${first}" ]]
    run_check
    [[ "$(fp)" == "${first}" ]]
}

@test "fingerprint: a PID change only is harmless" {
    run_check
    local first
    first="$(fp)"
    rm -rf "${ROOT}/proc/1234"
    put data/systemd/list-units
    panel_unit cwp-phpfpm.service 5234 /usr/local/cwp/php71/etc/php-fpm.conf
    panel_unit cwpsrv-phpfpm.service 1235 /usr/local/cwp/php71/etc/php-fpm-cwpsrv.conf
    set_unit cwp-phpfpm.service LoadState=loaded ActiveState=active SubState=running MainPID=5234 \
        "ExecStart={ path=${PANEL_EXE} ; argv[]=${PANEL_EXE} --nodaemonize --fpm-config /usr/local/cwp/php71/etc/php-fpm.conf ; ignore_errors=no }" \
        FragmentPath=/usr/lib/systemd/system/cwp-phpfpm.service Restart=always KillSignal=15 \
        'ActiveEnterTimestamp=Mon 2026-12-21 11:00:00 UTC' OnFailure=cwp-ai-robot@cwp-phpfpm.service DropInPaths=
    run_check
    assert_line 'state panel.cwp-phpfpm.service.main_pid=5234 (volatile)'
    [[ "$(fp)" == "${first}" ]]
}

@test "fingerprint: a panel patch upgrade changes it" {
    run_check
    local first
    first="$(fp)"
    fake_php "${PANEL_EXE}" 'PHP 8.3.31 (fpm-fcgi) (built: Dec 20 2026 00:00:00)'
    # contract migration (CR-P04-001): the version comes from the build's
    # php-config, which a patch upgrade replaces with the binary
    php_config /usr/local/cwp/php71 8.3.31
    run_check
    [[ "$(fp)" != "${first}" ]]
    assert_line 'state panel.cwp-phpfpm.service.version=PHP 8.3.31'
}

@test "fingerprint: the content of each library the panel maps is recorded" {
    run_check
    local before
    before="$(state_of 'env.lib:/usr/local/lib/libpcre2-8.so.0.14.0')"
    [[ "${before}" == *'=sha256:'* ]]
    echo 'rebuilt pcre2' >"${ROOT}/usr/local/lib/libpcre2-8.so.0.14.0"
    run_check
    [[ "$(state_of 'env.lib:/usr/local/lib/libpcre2-8.so.0.14.0')" != "${before}" ]]
}

@test "fingerprint: runtime package versions are recorded" {
    run_check
    assert_line 'state env.runtime.openssl-libs=0:1.0-1.el9'
    set_installed openssl-libs 1:3.5.11-1.el9
    run_check
    assert_line 'state env.runtime.openssl-libs=1:3.5.11-1.el9'
}

@test "fingerprint: an absent runtime package is recorded as absent" {
    set_missing c-client
    run_check
    assert_line 'state env.runtime.c-client=absent'
}

@test "fingerprint: unit files and drop-ins are hashed" {
    put usr/lib/systemd/system/cwp-phpfpm.service '[Service]' 'Restart=always'
    run_check
    local first
    first="$(fp)"
    [[ "$(state_of 'env.unit:cwp-phpfpm.service.fragment')" == *'=/usr/lib/systemd/system/cwp-phpfpm.service sha256:'* ]]
    put etc/systemd/system/cwp-phpfpm.service.d/override.conf '[Service]' 'KillSignal=SIGKILL'
    sed -i 's|^DropInPaths=$|DropInPaths=/etc/systemd/system/cwp-phpfpm.service.d/override.conf|' \
        "${ROOT}/data/systemd/cwp-phpfpm.service"
    run_check
    [[ "$(state_of 'env.unit:cwp-phpfpm.service.dropin:/etc/systemd/system/cwp-phpfpm.service.d/override.conf')" == *'sha256:'* ]]
    [[ "$(fp)" != "${first}" ]]
}

@test "fingerprint: the application unit is part of it" {
    set_unit php-fpm85.service LoadState=loaded ActiveState=inactive MainPID=0 \
        FragmentPath=/usr/lib/systemd/system/php-fpm85.service DropInPaths=
    put usr/lib/systemd/system/php-fpm85.service '[Service]' 'Type=notify'
    run_check
    [[ "$(state_of 'env.unit:php-fpm85.service.fragment')" == *'sha256:'* ]]
}

@test "fingerprint: every file of the global linker configuration is hashed" {
    run_check
    local first
    first="$(fp)"
    [[ "$(state_of 'env.ldconf:/etc/ld.so.conf.d/vendor-libs.conf')" == *'sha256:'* ]]
    put etc/ld.so.conf.d/zz-new.conf /opt/other/lib
    run_check
    [[ "$(state_of 'env.ldconf:/etc/ld.so.conf.d/zz-new.conf')" == *'sha256:'* ]]
    [[ "$(fp)" != "${first}" ]]
}

@test "fingerprint: application FPM configuration and user pools are hashed" {
    put opt/alt/php-fpm85/usr/etc/php-fpm.conf 'include=/opt/alt/php-fpm85/usr/etc/php-fpm.d/*.conf'
    put opt/alt/php-fpm85/usr/etc/php-fpm.d/users/alice.conf '[alice]'
    run_check
    local first
    first="$(fp)"
    [[ "$(state_of 'env.fpmconf:/opt/alt/php-fpm85/usr/etc/php-fpm.d/users/alice.conf')" == *'sha256:'* ]]
    put opt/alt/php-fpm85/usr/etc/php-fpm.d/users/alice.conf '[alice]' 'pm.max_children = 9'
    run_check
    [[ "$(fp)" != "${first}" ]]
}

@test "fingerprint: a moved target filesystem changes it" {
    run_check
    local first
    first="$(fp)"
    set_mounts '/|/dev/mapper/almalinux-root|xfs|rw,relatime,attr2,inode64,noquota|253:0|47244640256|42949672960|23068672|22000000' \
        '/opt|/dev/vdc1|xfs|rw|253:2|21474836480|10737418240|1000000|900000'
    run_check
    [[ "$(fp)" != "${first}" ]]
}

@test "fingerprint: elements that cannot be hashed are recorded as unverified, not omitted" {
    fail_tool sha256sum 'sha256sum: Permission denied'
    run_check
    [[ "$(state_of 'env.ldconf:/etc/ld.so.conf.d/vendor-libs.conf')" == *'=unverified (denied)' ]]
    [[ "$(finding_line fingerprint.environment)" == 'UNVERIFIED '*'could not be hashed'* ]]
}

@test "fingerprint: the report says comparison and revalidation belong to activation" {
    run_check
    [[ "$(finding_line fingerprint.environment)" == 'INFO '*'elements recorded'*'compared'*'P11A'* ]]
}
