#!/usr/bin/env bats
# policy-file-allow: CPB011 fixtures place shadow copies in the /usr/local library directories
# check: four-phase dependency discovery (AC-62 discovery part, D-PCRE-05,
# el9-integration §5.7, matrix B). Metadata is resolved with pkg-config;
# compiler and linker search orders and the global linker configuration
# are inspected for shadowing copies, reported as host findings. Actual
# header and link selection (P05) and runtime resolution (P06) need
# compilation or staged artifacts and are reported as pending.

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    load check_helper
    check_host
}

@test "deps: a clean host passes metadata and leaves the compiled phases pending" {
    run_check
    assert_success
    finding PASS deps.openssl-libs.metadata
    finding PENDING deps.openssl-libs.header
    finding PENDING deps.openssl-libs.link
    finding PENDING deps.openssl-libs.runtime
    [[ "$(finding_line deps.openssl-libs.header)" == *'P05'* ]]
    [[ "$(finding_line deps.openssl-libs.runtime)" == *'P06'* ]]
    no_finding PASS 'deps\.[^ ]*\.(header|link|runtime)'
}

@test "deps: a vendor PCRE2 exposed by the linker configuration is an unrelated vendor dependency (matrix B)" {
    run_check
    assert_success
    [[ "$(finding_line deps.pcre2.host)" == 'WARN '*'unrelated vendor dependency'*'/usr/local/lib/libpcre2-8.so.0.14.0'*'vendor-libs'* ]]
    finding PENDING deps.pcre2.bundled
}

@test "deps: a transitive distribution PCRE2 is reported with its provider (matrix P discovery)" {
    put usr/lib64/libpcre2-8.so.0.11.0 fixture
    set_owner /usr/lib64/libpcre2-8.so.0.11.0 pcre2
    add data/rpm/whatrequires 'libpcre2-8.so.0()(64bit)|libselinux'
    run_check
    [[ "$(finding_line deps.pcre2.transitive)" == 'INFO '*'legitimate transitive system dependency'*'/usr/lib64/libpcre2-8.so.0.11.0'*pcre2*libselinux* ]]
}

@test "deps: an unowned shadow pkg-config file is host contamination" {
    put data/pkgconfig/openssl path=/usr/local/lib/pkgconfig/openssl.pc modversion=1.1.1 includedir=/usr/local/include libdir=/usr/local/lib
    put usr/local/lib/pkgconfig/openssl.pc fixture
    run_check
    [[ "$(finding_line deps.openssl-libs.metadata)" == 'WARN '*'host contamination'*'/usr/local/lib/pkgconfig/openssl.pc'*'no owning package'* ]]
}

@test "deps: protected vendor metadata on the default search path is named as such" {
    put data/pkgconfig/openssl path=/usr/local/opensslso/lib/pkgconfig/openssl.pc modversion=1.1.1
    put usr/local/opensslso/lib/pkgconfig/openssl.pc fixture
    set_owner /usr/local/opensslso/lib/pkgconfig/openssl.pc vendor-libs
    run_check
    [[ "$(finding_line deps.openssl-libs.metadata)" == 'WARN '*'protected vendor dependency'*'vendor-libs'* ]]
}

@test "deps: an unresolvable module of an installed devel package fails closed" {
    rm -f "${ROOT}/data/pkgconfig/libsodium"
    run_check
    assert_failure 2
    [[ "$(finding_line deps.libsodium.metadata)" == 'FAIL '*'unverified required dependency'* ]]
}

@test "deps: a shadowing header earlier in the compiler order is a host warning, not a pass" {
    put usr/local/include/sodium.h shadow
    run_check
    assert_success
    [[ "$(finding_line deps.libsodium.header)" == 'WARN '*'/usr/local/include/sodium.h'*'before /usr/include/sodium.h'*'P05'* ]]
}

@test "deps: the prefix trap: /usr/local/include shadows although it is under /usr" {
    put usr/local/include/openssl/ssl.h shadow
    run_check
    [[ "$(finding_line deps.openssl-libs.header)" == 'WARN '*'/usr/local/include/openssl/ssl.h'* ]]
}

@test "deps: a shadowing link input earlier in the linker order is a host warning" {
    put usr/lib/gcc/x86_64-redhat-linux/11/libsodium.so shadow
    run_check
    [[ "$(finding_line deps.libsodium.link)" == 'WARN '*'/usr/lib/gcc/x86_64-redhat-linux/11/libsodium.so'*'before /usr/lib64/libsodium.so'* ]]
}

@test "deps: an unowned runtime copy exposed by the linker configuration is host contamination" {
    put usr/local/lib/libsodium.so.26 shadow
    run_check
    [[ "$(finding_line deps.libsodium.runtime)" == 'WARN '*'host contamination'*'/usr/local/lib/libsodium.so.26'* ]]
}

@test "deps: a missing devel package leaves its phases pending" {
    set_missing libsodium-devel
    set_available libsodium-devel 1.0.20-1.el9 x86_64 epel
    run_check
    [[ "$(finding_line deps.libsodium.metadata)" == 'PENDING '*'libsodium-devel is not installed'* ]]
}

@test "deps: without a compiler the header phase is pending with the tool missing" {
    remove_tool gcc
    run_check
    [[ "$(finding_line deps.compiler)" == 'UNVERIFIED '*'[tool-missing]'* ]]
    [[ "$(finding_line deps.openssl-libs.header)" == 'PENDING '*'[tool-missing]'* ]]
}

@test "deps: without pkg-config the metadata phase is unverified" {
    remove_tool pkg-config
    run_check
    [[ "$(finding_line deps.openssl-libs.metadata)" == 'UNVERIFIED '*'[tool-missing]'* ]]
}

@test "deps: search orders and providers are part of the pre-operation state" {
    run_check
    assert_line 'state deps.compiler.include_order=/usr/lib/gcc/x86_64-redhat-linux/11/include /usr/local/include /usr/include'
    assert_line --partial 'state deps.linker.search_order=/usr/lib/gcc/x86_64-redhat-linux/11 /usr/lib64 /lib64 /usr/lib '
    assert_line --partial 'state deps.loader.config_dirs=/usr/local/lib'
    assert_line 'state deps.openssl-libs.metadata=/usr/lib64/pkgconfig/openssl.pc 3.5.10'
}

@test "deps: providers are listed per runtime library" {
    run_check
    [[ "$(finding_line deps.openssl-libs.provider)" == 'INFO '*'distribution-rpm'*'openssl-devel'* ]]
}

@test "deps: an unreadable linker configuration is unverified, not empty" {
    chmod 000 "${ROOT}/etc/ld.so.conf.d"
    run_check
    chmod 755 "${ROOT}/etc/ld.so.conf.d"
    [[ "$(finding_line deps.loader)" == 'UNVERIFIED '*'[denied]'* ]]
}
