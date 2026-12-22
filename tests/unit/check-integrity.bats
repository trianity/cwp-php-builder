#!/usr/bin/env bats
# policy-file-allow: CPB011 the fixtures reproduce rpm -V output for the /usr/local library directory
# check: build input integrity (F-21, AC-66 detection) and protected vendor
# packages (AC-61, O-24) with rpm -V and file hashes, recorded in the
# pre-operation state (AC-64). Differences found by check are pre-existing
# by definition; nothing is ever repaired, reinstalled or re-linked.

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    load check_helper
    check_host
    DEPS="${CPB_REPO_ROOT}/tests/fixtures/deps"
}

@test "integrity: clean selected build inputs pass" {
    run_check
    assert_success
    finding PASS integrity.openssl-devel
    [[ "$(finding_line integrity.openssl-devel)" == *'rpm -V clean'* ]]
}

@test "integrity: the AVIF contamination pattern rejects the build input (F-21)" {
    cp "${DEPS}/avif/rpm-verify.before" "${ROOT}/data/rpm/verify/libsodium-devel"
    run_check
    assert_failure 2
    local line
    line="$(finding_line integrity.libsodium-devel)"
    [[ "${line}" == 'FAIL '*'[incompatible]'* ]]
    [[ "${line}" == *'pre-existing'* ]]
    [[ "${line}" == *'header /usr/include/avif/avif.h'* ]]
    [[ "${line}" == *'pkg-config /usr/lib64/pkgconfig/libavif.pc'* ]]
    [[ "${line}" == *'cmake /usr/lib64/cmake/libavif/libavif-config.cmake'* ]]
    [[ "${line}" == *'development symlink /usr/lib64/libavif.so'* ]]
    [[ "${line}" == *'D-11'* ]]
}

@test "integrity: a missing header of a selected input is contamination" {
    set_verify zlib-devel 'missing     /usr/include/zlib.h'
    run_check
    [[ "$(finding_line integrity.zlib-devel)" == 'FAIL '*'header /usr/include/zlib.h (missing)'* ]]
}

@test "integrity: differences in files no phase uses are recorded, not rejected" {
    set_verify openssl-devel 'S.5....T.  d /usr/share/doc/openssl-devel/README' '.M.......  c /etc/pki/tls/openssl.cnf'
    run_check
    assert_success
    [[ "$(finding_line integrity.openssl-devel)" == 'INFO '*'pre-existing'*'not used by the build'* ]]
}

@test "integrity: every pre-existing difference is part of the pre-operation state" {
    cp "${DEPS}/avif/rpm-verify.before" "${ROOT}/data/rpm/verify/libsodium-devel"
    run_check
    assert_line --partial 'state integrity.libsodium-devel.rpmv=5 differences sha256:'
    assert_line 'state integrity.openssl-devel.rpmv=clean'
}

@test "integrity: the protected vendor package is recorded with version, rpm -V and file hashes" {
    run_check
    [[ "$(finding_line integrity.protected:vendor-libs)" == 'PASS '*'0:2.0-1'*'rpm -V clean'*'2 files hashed'* ]]
    assert_line 'state protected.vendor-libs.version=0:2.0-1 x86_64'
    assert_line 'state protected.vendor-libs.rpmv=clean'
    local want
    want="$(sha256sum "${ROOT}/usr/local/lib/libpcre2-8.so.0.14.0" | cut -c1-64)"
    assert_line "state protected.vendor-libs.file:/usr/local/lib/libpcre2-8.so.0.14.0=sha256:${want}"
}

@test "integrity: pre-existing modified vendor symlinks are reported, never repaired (matrix J)" {
    cp "${DEPS}/rpm-verify/modified-symlinks.before" "${ROOT}/data/rpm/verify/vendor-libs"
    run_check
    assert_success
    [[ "$(finding_line integrity.protected:vendor-libs)" == 'WARN '*'3 pre-existing differences'*'not attributed to this run'*'never repaired'* ]]
    assert_line --partial 'state protected.vendor-libs.rpmv=3 differences sha256:'
}

@test "integrity: identical pre-existing differences give an identical record" {
    cp "${DEPS}/rpm-verify/modified-symlinks.before" "${ROOT}/data/rpm/verify/vendor-libs"
    run_check
    local before
    before="$(printf '%s\n' "${lines[@]}" | grep '^state protected.vendor-libs.rpmv=')"
    cp "${DEPS}/rpm-verify/modified-symlinks.after" "${ROOT}/data/rpm/verify/vendor-libs"
    run_check
    [[ "$(printf '%s\n' "${lines[@]}" | grep '^state protected.vendor-libs.rpmv=')" == "${before}" ]]
}

@test "integrity: an absent protected vendor package is a confirmed absence" {
    set_missing vendor-libs
    run_check
    assert_success
    [[ "$(finding_line integrity.protected:vendor-libs)" == 'INFO '*'[absent] not installed'* ]]
    assert_line 'state protected.vendor-libs.version=absent'
}

@test "integrity: unreadable files in an unprivileged run are unverified, not clean" {
    set_identity 1000
    set_verify openssl-devel '.......T.    /usr/include/openssl/ssl.h (Permission denied)'
    run_check
    [[ "$(finding_line integrity.openssl-devel)" == 'UNVERIFIED '*'[denied]'* ]]
}

@test "integrity: malformed rpm -V output is unverified" {
    set_verify openssl-devel 'something rpm never prints'
    run_check
    [[ "$(finding_line integrity.openssl-devel)" == 'UNVERIFIED '*'[malformed]'* ]]
}

@test "integrity: missing selected inputs are verified when installed (pending)" {
    set_missing openssl-devel
    set_available openssl-devel
    run_check
    [[ "$(finding_line integrity.openssl-devel)" == 'PENDING '*'not installed'* ]]
}
