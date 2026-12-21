#!/usr/bin/env bats
# Regression fixtures for the dynamic-linkage checks of AC-14 (P06).
# They reproduce the V1 baseline (O-23): the CWP global PHP CLI on a fresh
# EL9 server links a private OpenSSL 1.1 through an RPATH while the system
# libraries it uses pull in the distribution OpenSSL 3. The checker that
# P06 adds must reject every file under bad/ and accept good/.

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
}

FIX="${BATS_TEST_DIRNAME}/../fixtures/elf"

needed() { awk '/\(NEEDED\)/ { gsub(/[][]/, "", $NF); print $NF }' "$1"; }

@test "elf fixtures: the observed PHP binary needs OpenSSL 1.1 through a private RPATH" {
    run needed "${FIX}/bad/cwp-global-php/php.dynamic"
    assert_success
    assert_output "$(printf '%s\n' libc-client.so.2007 libssl.so.1.1 libcrypto.so.1.1 libpcre2-8.so.0 libcurl.so.4)"
    run grep -E '\(RPATH\) +Library rpath: \[/usr/local/opensslso/lib\]$' "${FIX}/bad/cwp-global-php/php.dynamic"
    assert_success
}

@test "elf fixtures: the system libraries it loads need OpenSSL 3" {
    local lib
    for lib in libcurl.so.4 libc-client.so.2007; do
        run needed "${FIX}/bad/cwp-global-php/${lib}.dynamic"
        assert_success
        assert_line libssl.so.3
        assert_line libcrypto.so.3
    done
}

@test "elf fixtures: the resolved closure mixes OpenSSL majors and legacy PCRE" {
    run grep -cE '=> /usr/local/opensslso/lib/lib(ssl|crypto)\.so\.1\.1 ' "${FIX}/bad/cwp-global-php/php.ldd"
    assert_output 2
    run grep -cE '=> /lib64/lib(ssl|crypto)\.so\.3 ' "${FIX}/bad/cwp-global-php/php.ldd"
    assert_output 2
    run grep -E '=> /lib64/libpcre\.so\.1 ' "${FIX}/bad/cwp-global-php/php.ldd"
    assert_success
}

@test "elf fixtures: the accepted shape has OpenSSL 3 only and no RPATH or RUNPATH" {
    run needed "${FIX}/good/php-fpm.dynamic"
    assert_success
    assert_line libssl.so.3
    assert_line libcrypto.so.3
    refute_output --regexp '\.so\.1\.1$|^libpcre\.|^libpcre2'
    run grep -E '\((RPATH|RUNPATH)\)' "${FIX}/good/php-fpm.dynamic"
    assert_failure
}
