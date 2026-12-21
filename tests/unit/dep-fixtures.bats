#!/usr/bin/env bats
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
