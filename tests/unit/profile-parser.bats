#!/usr/bin/env bats
# lib/profile.sh: the strict parser for Bash-syntax profile files. Profiles
# are data: the parser accepts literal assignments only and never executes
# the file.
# shellcheck disable=SC2016,SC1003 # samples are literal shell text on purpose

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    # shellcheck source=lib/util.sh
    source "${CPB_REPO_ROOT}/lib/util.sh"
    # shellcheck source=lib/profile.sh
    source "${CPB_REPO_ROOT}/lib/profile.sh"
    SAMPLE="${BATS_TEST_TMPDIR}/sample.sh"
}

# parse_sample <line...>: write the lines to $SAMPLE, parse it with keys
# T_NAME, T_OTHER (scalars) and T_LIST, T_MORE (arrays), and dump the result.
parse_sample() {
    printf '%s\n' "$@" >"${SAMPLE}"
    chmod 644 "${SAMPLE}"
    parse_file
}

parse_file() {
    cpb_profile_reset
    cpb_profile_read "${SAMPLE}" sample.sh T_NAME:scalar T_OTHER:scalar T_LIST:array T_MORE:array
    cpb_profile_dump
}

@test "parser: double-quoted, single-quoted and bare scalars" {
    run parse_sample 'T_NAME="AlmaLinux 9"' "T_OTHER='a|b c'"
    assert_success
    assert_output $'T_NAME=AlmaLinux 9\nT_OTHER=a|b c'
    run parse_sample 'T_NAME=x86_64'
    assert_output 'T_NAME=x86_64'
}

@test "parser: empty scalars" {
    run parse_sample 'T_NAME=' 'T_OTHER=""'
    assert_success
    assert_output $'T_NAME=\nT_OTHER='
}

@test "parser: multi-line array in shfmt layout with comments and blank lines" {
    run parse_sample \
        '# shellcheck shell=bash' \
        'T_LIST=(' \
        '    # first group' \
        '    "gcc|build-tool"' \
        '' \
        "    'make|build-tool' # trailing comment" \
        '    bare-word' \
        ')'
    assert_success
    assert_output $'T_LIST[0]=gcc|build-tool\nT_LIST[1]=make|build-tool\nT_LIST[2]=bare-word'
}

@test "parser: single-line and empty arrays" {
    run parse_sample 'T_LIST=("a" b '"'c d'"')' 'T_MORE=()'
    assert_success
    assert_output $'T_LIST[0]=a\nT_LIST[1]=b\nT_LIST[2]=c d\nT_MORE=()'
}

@test "parser: array closed on the line of its last element" {
    run parse_sample 'T_LIST=(' '    "a"' '    "b")'
    assert_success
    assert_output $'T_LIST[0]=a\nT_LIST[1]=b'
}

@test "parser: quotes keep separators, spaces and hash signs as data" {
    run parse_sample 'T_NAME="--with-mysql-sock=/var/lib/mysql/mysql.sock # not a comment"'
    assert_success
    assert_output 'T_NAME=--with-mysql-sock=/var/lib/mysql/mysql.sock # not a comment'
}

@test "parser: parsed values equal what bash assigns for the same file" {
    printf '%s\n' \
        "T_NAME='single # quoted'" \
        'T_OTHER=--with-x=/a/b,c:d@e%f+g' \
        'T_LIST=(' '    "one|two three"' "    'q\"uote'" '    bare' ')' \
        'T_MORE=("x" '"'y'"' z) # comment' >"${SAMPLE}"
    chmod 644 "${SAMPLE}"
    run parse_file
    assert_success
    local parsed="${output}"
    run env -i /bin/bash -c '
        source "$1"
        printf "T_LIST[%s]=%s\n" 0 "${T_LIST[0]}" 1 "${T_LIST[1]}" 2 "${T_LIST[2]}"
        printf "T_MORE[%s]=%s\n" 0 "${T_MORE[0]}" 1 "${T_MORE[1]}" 2 "${T_MORE[2]}"
        printf "T_NAME=%s\nT_OTHER=%s\n" "${T_NAME}" "${T_OTHER}"
    ' bash "${SAMPLE}"
    assert_success
    assert_equal "${parsed}" "$(sort <<<"${output}")"
}

@test "parser: variable expansion is rejected" {
    run --separate-stderr parse_sample 'T_NAME="${HOME}/x"'
    assert_failure 8
    [[ "${stderr}" == *'sample.sh:1: not a literal assignment'* ]]
    run --separate-stderr parse_sample 'T_NAME=$HOME'
    assert_failure 8
}

@test "parser: command substitution is rejected" {
    run --separate-stderr parse_sample 'T_NAME=$(id -un)'
    assert_failure 8
    run --separate-stderr parse_sample 'T_NAME=`id -un`'
    assert_failure 8
    run --separate-stderr parse_sample 'T_LIST=(' '    "$(id)"' ')'
    assert_failure 8
    [[ "${stderr}" == *'sample.sh:2:'* ]]
}

@test "parser: word concatenation is rejected" {
    run --separate-stderr parse_sample 'T_NAME="a"b'
    assert_failure 8
    run --separate-stderr parse_sample 'T_NAME=a"b"'
    assert_failure 8
    run --separate-stderr parse_sample 'T_NAME="a"#c'
    assert_failure 8
}

@test "parser: a scalar followed by another word is rejected" {
    # Bash would run "rm" with T_NAME in its environment.
    run --separate-stderr parse_sample 'T_NAME=a rm'
    assert_failure 8
    [[ "${stderr}" == *'sample.sh:1: not a literal assignment'* ]]
}

@test "parser: commands, sourcing and declarations are rejected" {
    local line
    for line in 'echo hi' 'source /etc/profile' '. ./other.sh' 'export T_NAME=a' \
        'declare -a T_LIST' 'readonly T_NAME=a' 'f() { :; }' 'T_NAME+=a' \
        'T_NAME=a; T_OTHER=b' 'T_NAME=a && rm -rf x' 'T_NAME=a | cat' '{ T_NAME=a; }'; do
        run --separate-stderr parse_sample "${line}"
        assert_failure 8
        [[ "${stderr}" == *'sample.sh:1:'* ]]
    done
}

@test "parser: glob, brace, tilde and escape characters are rejected" {
    local line
    for line in 'T_NAME=*' 'T_NAME=a?' 'T_NAME=[ab]' 'T_NAME={a,b}' 'T_NAME=~root' \
        'T_NAME="a\b"' 'T_NAME=a\' 'T_LIST=(a*)'; do
        run --separate-stderr parse_sample "${line}"
        assert_failure 8
    done
}

@test "parser: unquoted words are ASCII only, in every locale" {
    local loc
    loc="$(native_utf8_locale)"
    [[ -n "${loc}" ]] && LC_ALL="${loc}"
    run --separate-stderr parse_sample 'T_NAME=árvíz'
    assert_failure 8
    run parse_sample 'T_NAME="árvíz"'
    assert_success
    assert_output 'T_NAME=árvíz'
}

@test "parser: carriage returns are rejected" {
    run --separate-stderr parse_sample $'T_NAME=a\r'
    assert_failure 8
    [[ "${stderr}" == *'sample.sh:1: carriage return'* ]]
}

@test "parser: unknown and lower-case keys are rejected" {
    run --separate-stderr parse_sample 'T_UNKNOWN=a'
    assert_failure 8
    [[ "${stderr}" == *"sample.sh:1: unknown key 'T_UNKNOWN'"* ]]
    run --separate-stderr parse_sample 't_name=a'
    assert_failure 8
}

@test "parser: duplicate keys are rejected with both locations" {
    run --separate-stderr parse_sample 'T_NAME=a' '' 'T_NAME=a'
    assert_failure 8
    [[ "${stderr}" == *"sample.sh:3: duplicate key 'T_NAME' (first defined at line 1)"* ]]
    run --separate-stderr parse_sample 'T_LIST=(a)' 'T_LIST=(b)'
    assert_failure 8
}

@test "parser: array values for scalar keys and scalars for array keys are rejected" {
    run --separate-stderr parse_sample 'T_NAME=(a)'
    assert_failure 8
    [[ "${stderr}" == *"sample.sh:1: key 'T_NAME' must be a scalar"* ]]
    run --separate-stderr parse_sample 'T_LIST=a'
    assert_failure 8
    [[ "${stderr}" == *"sample.sh:1: key 'T_LIST' must be an array"* ]]
}

@test "parser: unterminated arrays and stray parentheses are rejected" {
    run --separate-stderr parse_sample 'T_LIST=(' '    "a"'
    assert_failure 8
    [[ "${stderr}" == *"sample.sh:1: array 'T_LIST' is not closed"* ]]
    run --separate-stderr parse_sample ')'
    assert_failure 8
    run --separate-stderr parse_sample 'T_LIST=(a) b'
    assert_failure 8
}

@test "parser: a missing file is rejected" {
    cpb_profile_reset
    run --separate-stderr cpb_profile_read "${BATS_TEST_TMPDIR}/none.sh" none.sh T_NAME:scalar
    assert_failure 8
    [[ "${stderr}" == *'none.sh: not a regular file'* ]]
}

@test "parser: a directory is rejected" {
    cpb_profile_reset
    run --separate-stderr cpb_profile_read "${BATS_TEST_TMPDIR}" dir T_NAME:scalar
    assert_failure 8
}

@test "parser: a symlinked profile is rejected" {
    printf 'T_NAME=a\n' >"${BATS_TEST_TMPDIR}/real.sh"
    ln -s real.sh "${SAMPLE}"
    run --separate-stderr parse_file
    assert_failure 8
    [[ "${stderr}" == *'sample.sh: must not be a symbolic link'* ]]
}

@test "parser: a world-writable profile is rejected" {
    printf 'T_NAME=a\n' >"${SAMPLE}"
    chmod 666 "${SAMPLE}"
    run --separate-stderr parse_file
    assert_failure 8
    [[ "${stderr}" == *'sample.sh: must not be writable by other users'* ]]
}

@test "parser: the file is never executed" {
    local marker="${BATS_TEST_TMPDIR}/executed"
    run --separate-stderr parse_sample "touch '${marker}'"
    assert_failure 8
    [[ ! -e "${marker}" ]]
}
