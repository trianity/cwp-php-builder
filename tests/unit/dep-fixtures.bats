#!/usr/bin/env bats
# policy-file-allow: CPB011 the fixtures reproduce rpm -V output for the /usr/local library directory
# Synthetic regression fixtures for four-phase dependency provenance
# (AC-62): metadata (pkg-config), compiler header, link input and runtime
# library. The checker that P04-P06 add must report a violation for
# contaminated/ even though compilation and execution succeed, and only a
# host warning for clean/. These tests pin the fixtures' structure.

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
}

FIX="${BATS_TEST_DIRNAME}/../fixtures/deps"

# field <file> <key>: the value of key=value, comments ignored
field() { awk -F= -v k="$2" '$0 !~ /^#/ && $1 == k { sub(/^[^=]*=/, ""); print }' "$1"; }

@test "dependency fixtures: contaminated has four phases from different builds" {
    local f="${FIX}/contaminated/libpcre2-8.evidence"
    [[ "$(field "${f}" metadata.version)" == B ]]
    [[ "$(field "${f}" header.version)" == A ]]
    [[ "$(field "${f}" link.version)" == B ]]
    [[ "$(field "${f}" runtime.version)" == C ]]
    [[ "$(field "${f}" link.soname)" == "$(field "${f}" runtime.soname)" ]]
    # /usr/local/include is under /usr: only an exact directory comparison
    # of canonical paths catches it
    [[ "$(dirname "$(field "${f}" header.path)")" != "$(field "${f}" expected.includedir)" ]]
    [[ "$(dirname "$(field "${f}" runtime.path)")" != "$(field "${f}" expected.libdir)" ]]
    [[ "$(field "${f}" build)" == succeeded && "$(field "${f}" run)" == succeeded ]]
    [[ "$(field "${f}" verdict)" == violation ]]
}

@test "dependency fixtures: the clean control agrees in every phase" {
    local f="${FIX}/clean/libpcre2-8.evidence" phase
    for phase in metadata header link runtime; do
        [[ "$(field "${f}" "${phase}.version")" == "$(field "${f}" expected.version)" ]]
    done
    [[ "$(dirname "$(field "${f}" header.path)")" == "$(field "${f}" expected.includedir)" ]]
    for phase in link runtime; do
        [[ "$(dirname "$(field "${f}" "${phase}.path")")" == "$(field "${f}" expected.libdir)" ]]
    done
    [[ -n "$(field "${f}" host.shadow)" ]]
    [[ "$(field "${f}" verdict)" == host-warning ]]
}

@test "dependency fixtures: scenario I, PCRE2 without JIT, is a violation" {
    local f="${FIX}/no-jit/libpcre2-8.evidence"
    [[ "$(field "${f}" runtime.jit)" == 0 && "$(field "${f}" expected.jit)" == 1 ]]
    [[ "$(field "${f}" run)" == succeeded && "$(field "${f}" verdict)" == violation ]]
}

@test "dependency fixtures: scenario J, modified RPM-owned symlinks, are pre-existing" {
    run grep -cE '^\.\.\.\.L\.\.\.\. +/usr/local/lib/libpcre2-(8|posix)\.so(\.3)?$' \
        "${FIX}/rpm-verify/modified-symlinks.before"
    assert_output 3
    run cmp "${FIX}/rpm-verify/modified-symlinks.before" "${FIX}/rpm-verify/modified-symlinks.after"
    assert_success
    [[ ! -s "${FIX}/rpm-verify/clean.before" ]]
}

@test "dependency fixtures: scenario P, transitive system PCRE2 with bundled PHP PCRE2" {
    local f="${FIX}/transitive/php.evidence"
    [[ "$(field "${f}" php.needed.pcre2)" == no && "$(field "${f}" php.pcre.bundled)" == yes ]]
    [[ "$(field "${f}" transitive.via)" == libselinux.so.1 && "$(field "${f}" transitive.owner)" == pcre2 ]]
    [[ "$(field "${f}" verdict)" == reported ]]
}

@test "dependency fixtures: scenario Q, an FPM configuration error is not a PCRE2 failure" {
    local f="${FIX}/misclassification/fpm.evidence"
    [[ "$(field "${f}" failure)" == fpm-config ]]
    [[ "$(field "${f}" pcre.functional)" == ok ]]
    [[ "$(field "${f}" verdict)" == not-pcre2 ]]
}

@test "dependency fixtures: AVIF, RPM version B with headers and metadata of version A" {
    local f="${FIX}/avif/libavif.evidence"
    [[ "$(field "${f}" rpm.version)" == B && "$(field "${f}" header.version)" == A ]]
    [[ "$(field "${f}" metadata.version)" == A ]]
    run grep -cE '^(S\.5|\.\.\.\.L)' "${FIX}/avif/rpm-verify.before"
    assert_output 5
    [[ "$(field "${f}" verdict)" == violation ]]
}

@test "dependency fixtures: AVIF development symlink points at an older ABI, runtime intact" {
    local f="${FIX}/avif/libavif.evidence"
    [[ "$(field "${f}" link.devsymlink.abi)" == 15 && "$(field "${f}" link.devsymlink.expected.abi)" == 16 ]]
    [[ "$(field "${f}" runtime.abi)" == 16 && "$(field "${f}" runtime.rpm.verify)" == clean ]]
}

@test "dependency fixtures: AVIF providers with one SONAME are told apart by hash" {
    local f="${FIX}/avif/providers.evidence"
    [[ "$(field "${f}" a.soname)" == "$(field "${f}" b.soname)" ]]
    [[ "$(field "${f}" a.sha256)" != "$(field "${f}" b.sha256)" ]]
    [[ "$(field "${f}" a.owner)" != "$(field "${f}" b.owner)" ]]
    [[ "$(field "${f}" verdict)" == ambiguous-provider ]]
}
