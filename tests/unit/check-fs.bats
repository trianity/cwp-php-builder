#!/usr/bin/env bats
# check: filesystems and storage for every write location (AC-52,
# el9-integration §5.1; P04 Decisions 2 and 4). Write and execute
# capability is VERIFIED, DENIED or UNVERIFIED from mount options, the
# identity, SELinux, attributes and fapolicyd: no probe file is ever
# created; the build phase probes before compiling. Missing paths are
# inspected at their nearest existing parent and never created.

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    load check_helper
    check_host
    chmod 1777 "${ROOT}/tmp"
}

GB=1073741824
root_mount() { # <fstype> <options> <avail bytes> <free inodes>
    printf '/|/dev/mapper/almalinux-root|%s|%s|253:0|%s|%s|23068672|%s' "$1" "$2" "$((50 * GB))" "$3" "$4"
}
TMP_MOUNT='/tmp|tmpfs|tmpfs|rw,nosuid,nodev,noexec|0:40|2147483648|2147483648|524288|524000'

@test "fs: a single XFS root counts the need once per filesystem" {
    run_check
    assert_success
    local role
    for role in state cache workspace candidate; do finding PASS "fs.${role}"; done
    [[ "$(finding_line fs.capacity:253:0)" == 'PASS '*'state, cache, workspace, candidate'* ]]
    no_finding '[A-Z]+' 'fs.capacity:0:40'
}

@test "fs: absent locations are inspected at their nearest existing parent and not created" {
    run_check
    [[ "$(finding_line fs.workspace)" == *'/var/lib/cwp-php-builder/work (absent; nearest existing parent /var/lib/cwp-php-builder)'* ]]
    [[ "$(finding_line fs.candidate)" == *'/opt/alt/php-fpm85 (absent; nearest existing parent /opt)'* ]]
    [[ ! -e "${ROOT}/opt/alt" && ! -e "${ROOT}/var/lib/cwp-php-builder/work" ]]
}

@test "fs: write and execute are VERIFIED only from complete evidence as root" {
    run_check
    [[ "$(finding_line fs.workspace)" == *'write VERIFIED'*'exec VERIFIED'* ]]
    [[ "$(finding_line fs.state)" == *'write VERIFIED'* ]]
}

@test "fs: ext4 is accepted without assumptions about the type" {
    set_mounts "$(root_mount ext4 rw,relatime 42949672960 22000000)" "${TMP_MOUNT}"
    run_check
    assert_success
    [[ "$(finding_line fs.workspace)" == *' ext4 '* ]]
}

@test "fs: separate /var and /opt filesystems get separate needs, the candidate on /opt" {
    set_mounts "$(root_mount xfs rw 42949672960 22000000)" "${TMP_MOUNT}" \
        "/var|/dev/vdb1|xfs|rw|253:1|$((20 * GB))|$((10 * GB))|1000000|900000" \
        "/opt|/dev/vdc1|ext4|rw|253:2|$((20 * GB))|$((10 * GB))|1000000|900000"
    run_check
    assert_success
    [[ "$(finding_line fs.capacity:253:1)" == *'state, cache, workspace'* ]]
    [[ "$(finding_line fs.capacity:253:2)" == *'candidate'* ]]
    [[ "$(finding_line fs.capacity:253:2)" != *'workspace'* ]]
}

@test "fs: a noexec /tmp does not matter because nothing uses /tmp" {
    run_check
    assert_success
}

@test "fs: a noexec workspace fails naming the option to choose another workspace" {
    set_mounts "$(root_mount xfs rw 42949672960 22000000)" "${TMP_MOUNT}" \
        "/var|/dev/vdb1|xfs|rw,noexec|253:1|$((20 * GB))|$((10 * GB))|1000000|900000"
    run_check
    assert_failure 2
    [[ "$(finding_line fs.workspace)" == 'FAIL '*'exec DENIED (noexec)'*'--workspace'* ]]
    finding PASS fs.state
}

@test "fs: a read-only /opt fails before any change" {
    set_mounts "$(root_mount xfs rw 42949672960 22000000)" "${TMP_MOUNT}" \
        "/opt|/dev/vdc1|xfs|ro,relatime|253:2|$((20 * GB))|$((10 * GB))|1000000|900000"
    run_check
    assert_failure 2
    [[ "$(finding_line fs.candidate)" == 'FAIL '*'write DENIED (read-only mount)'* ]]
}

@test "fs: insufficient storage fails with the need and the shortfall per filesystem" {
    set_mounts "$(root_mount xfs rw $((1 * GB)) 22000000)" "${TMP_MOUNT}"
    run_check
    assert_failure 2
    [[ "$(finding_line fs.capacity:253:0)" == 'FAIL '*'[insufficient]'*'need 5068 MiB'*'available 1024 MiB'*'shortfall 4044 MiB'* ]]
}

@test "fs: inode exhaustion fails with the inode shortfall" {
    set_mounts "$(root_mount xfs rw 42949672960 1000)" "${TMP_MOUNT}"
    run_check
    assert_failure 2
    [[ "$(finding_line fs.capacity:253:0)" == 'FAIL '*'inode shortfall'* ]]
}

@test "fs: a root quota below the need fails naming the quota" {
    set_mounts "$(root_mount xfs rw,usrquota,grpquota 42949672960 22000000)" "${TMP_MOUNT}"
    put data/quota/user 'Disk quotas for user root (uid 0): ' \
        '     Filesystem  blocks   quota   limit   grace   files   quota   limit   grace' \
        '/dev/mapper/almalinux-root  1048576  0  2097152  -  100  0  0  -'
    put data/quota/group 'Disk quotas for group root (gid 0): none'
    run_check
    assert_failure 2
    [[ "$(finding_line fs.quota:253:0)" == 'FAIL '*'user quota of root'*'1024 MiB left'*'need 5068 MiB'* ]]
}

@test "fs: enabled quotas without the quota tool are unverified, not assumed absent" {
    set_mounts "$(root_mount xfs rw,usrquota 42949672960 22000000)" "${TMP_MOUNT}"
    remove_tool quota
    run_check
    [[ "$(finding_line fs.quota:253:0)" == 'UNVERIFIED '*'[tool-missing]'*usrquota* ]]
}

@test "fs: a separate activation mount takes the candidate need" {
    set_mounts "$(root_mount xfs rw 42949672960 22000000)" "${TMP_MOUNT}" \
        "/opt/alt/php-fpm85|/dev/vdd1|xfs|rw|253:3|$((10 * GB))|$((5 * GB))|1000000|900000"
    mkdir -p "${ROOT}/opt/alt/php-fpm85"
    run_check
    assert_success
    [[ "$(finding_line fs.capacity:253:3)" == *'candidate'* ]]
    [[ "$(finding_line fs.activation)" == 'PASS '*'rename'* ]]
}

@test "fs: a live prefix on another filesystem than its candidates is refused" {
    set_mounts "$(root_mount xfs rw 42949672960 22000000)" "${TMP_MOUNT}" \
        "/opt/alt/php-fpm85/usr|/dev/vde1|xfs|rw|253:4|$((10 * GB))|$((5 * GB))|1000000|900000"
    mkdir -p "${ROOT}/opt/alt/php-fpm85/usr"
    run_check
    assert_failure 2
    [[ "$(finding_line fs.activation)" == 'FAIL '*'never degraded into a copy'* ]]
}

@test "fs: a configured alternative workspace on another filesystem is accepted after the same checks" {
    set_mounts "$(root_mount xfs rw 42949672960 22000000)" "${TMP_MOUNT}" \
        "/srv|/dev/vdf1|ext4|rw|253:5|$((100 * GB))|$((90 * GB))|5000000|4900000"
    mkdir -p "${ROOT}/srv"
    run_check --workspace /srv/build
    assert_success
    [[ "$(finding_line fs.workspace)" == 'PASS '*'/srv/build (absent; nearest existing parent /srv)'*ext4* ]]
    [[ "$(finding_line fs.capacity:253:5)" == *workspace* ]]
    [[ ! -e "${ROOT}/srv/build" ]]
}

@test "fs: --workspace never moves the target, candidates, journal or lock" {
    run_check
    local before
    before="$(printf '%s\n' "${lines[@]}" | grep -E '^state fs\.(state|candidate)\.path=')"
    mkdir -p "${ROOT}/srv"
    run_check --workspace /srv/build
    [[ "$(printf '%s\n' "${lines[@]}" | grep -E '^state fs\.(state|candidate)\.path=')" == "${before}" ]]
    assert_line 'state fs.workspace.path=/srv/build'
    [[ "$(finding_line fs.locations)" == *'lock /var/lib/cwp-php-builder/lock'*'journal /var/lib/cwp-php-builder/journal'*'candidates /opt/alt/php-fpm85'* ]]
}

@test "fs: a workspace overlapping the installation target or the state directory is refused" {
    mkdir -p "${ROOT}/opt/alt/php-fpm85"
    run_check --workspace /opt/alt/php-fpm85/work
    assert_failure 2
    [[ "$(finding_line fs.workspace)" == 'FAIL '*'overlaps'*'/opt/alt/php-fpm85'* ]]
    run_check --workspace /var/lib/cwp-php-builder
    [[ "$(finding_line fs.workspace)" == 'FAIL '*'overlaps'* ]]
    run_check --workspace /opt
    [[ "$(finding_line fs.workspace)" == 'FAIL '*'overlaps'* ]]
}

@test "fs: an absent workspace below a world-writable sticky directory is refused" {
    run_check --workspace /tmp/build
    assert_failure 2
    [[ "$(finding_line fs.workspace)" == 'FAIL '*'world-writable'*'another user could create it first'* ]]
}

@test "fs: a group-writable or foreign-owned path component is refused" {
    mkdir -p "${ROOT}/srv/shared"
    put data/stat '/srv|0|0|775|directory|system_u:object_r:var_t:s0'
    run_check --workspace /srv/shared/build
    [[ "$(finding_line fs.workspace)" == 'FAIL '*'/srv is writable by group or others'* ]]
    put data/stat '/srv/shared|1000|1000|755|directory|system_u:object_r:var_t:s0'
    run_check --workspace /srv/shared/build
    [[ "$(finding_line fs.workspace)" == 'FAIL '*'/srv/shared is not owned by root'* ]]
}

@test "fs: a symlink component a non-root user controls is refused" {
    mkdir -p "${ROOT}/data-disk/work"
    ln -s /data-disk "${ROOT}/srvlink"
    put data/stat '/srvlink|1000|1000|777|symbolic link|-'
    run_check --workspace /srvlink/work
    [[ "$(finding_line fs.workspace)" == 'FAIL '*'symbolic link /srvlink'*'not owned by root'* ]]
}

@test "fs: an existing workspace owned by a package is refused" {
    mkdir -p "${ROOT}/usr/share/doc"
    set_owner /usr/share/doc filesystem
    run_check --workspace /usr/share/doc
    [[ "$(finding_line fs.workspace)" == 'FAIL '*'owned by the package filesystem'* ]]
}

@test "fs: an unprivileged run leaves capabilities unverified but still sees denials" {
    set_identity 1000
    set_mounts "$(root_mount xfs rw 42949672960 22000000)" "${TMP_MOUNT}" \
        "/opt|/dev/vdc1|xfs|ro|253:2|$((20 * GB))|$((10 * GB))|1000000|900000"
    run_check
    [[ "$(finding_line fs.workspace)" == *'write UNVERIFIED (unprivileged)'* ]]
    [[ "$(finding_line fs.candidate)" == 'FAIL '*'write DENIED (read-only mount)'* ]]
}

@test "fs: SELinux Enforcing leaves capabilities unverified and reports the expected context" {
    put data/getenforce Enforcing
    put data/matchpathcon '/opt/alt/php-fpm85|system_u:object_r:usr_t:s0'
    run_check
    [[ "$(finding_line fs.candidate)" == 'UNVERIFIED '*'write UNVERIFIED (SELinux Enforcing)'* ]]
    assert_line 'state fs.candidate.selinux_expected=system_u:object_r:usr_t:s0'
}

@test "fs: an immutable parent denies writing" {
    put data/lsattr '/opt|----i---------e-------'
    run_check
    [[ "$(finding_line fs.candidate)" == 'FAIL '*'write DENIED (immutable attribute on /opt)'* ]]
}

@test "fs: an active fapolicyd leaves execution unverified" {
    set_unit fapolicyd.service LoadState=loaded ActiveState=active SubState=running MainPID=77
    run_check
    [[ "$(finding_line fs.workspace)" == *'exec UNVERIFIED (fapolicyd active)'* ]]
}

@test "fs: without findmnt the filesystem identity is unknown and fails closed" {
    remove_tool findmnt
    run_check
    assert_failure 2
    [[ "$(finding_line fs.workspace)" == 'FAIL '*'[tool-missing]'* ]]
}

@test "fs: malformed df output fails closed" {
    remove_tool df
    printf '#!/bin/bash\necho garbage\n' >"${ROOT}/bin/df"
    chmod 755 "${ROOT}/bin/df"
    run_check
    [[ "$(finding_line fs.capacity:253:0)" == 'FAIL '*'[malformed]'* ]]
}
