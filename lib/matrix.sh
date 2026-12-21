# Support matrix: which OS and PHP minor version pairs may be built.
# shellcheck shell=bash
#
# profiles/support-matrix holds one "<os-id> <php-minor>" pair per line, for
# example "el9 8.5". Blank lines and full-line comments are ignored. The
# matrix is data; its OS ids and minor versions are validated here before
# any profile path is derived from them.

readonly CPB_OS_ID_RE="^[${CPB_LOWER}][${CPB_LOWER}${CPB_DIGIT}]{0,15}\$"
readonly CPB_MINOR_RE="^${CPB_NUMBER_RE}\\.${CPB_NUMBER_RE}\$"

# cpb_matrix_read <file> <label>: sets CPB_MATRIX, the pairs in file order.
cpb_matrix_read() {
    local file="$1" label="$2" line pair
    local -i n=0
    local -a fields=()
    local -A seen=()
    CPB_MATRIX=()
    cpb_check_data_file "${file}" "${label}"
    while IFS= read -r line || [[ -n "${line}" ]]; do
        n+=1
        [[ "${line}" != *$'\r'* ]] || _cpb_profile_fail "${label}:${n}: carriage return (use Unix line endings)"
        [[ "${line}" =~ ^[[:space:]]*(#.*)?$ ]] && continue
        read -r -a fields <<<"${line}"
        ((${#fields[@]} == 2)) || _cpb_profile_fail "${label}:${n}: expected '<os-id> <php-minor>', found ${#fields[@]} fields"
        [[ "${fields[0]}" =~ ${CPB_OS_ID_RE} ]] || _cpb_profile_fail "${label}:${n}: malformed OS id '${fields[0]}'"
        [[ "${fields[1]}" =~ ${CPB_MINOR_RE} ]] || _cpb_profile_fail "${label}:${n}: malformed PHP minor version '${fields[1]}'"
        pair="${fields[0]} ${fields[1]}"
        [[ -z "${seen[${pair}]:-}" ]] || _cpb_profile_fail "${label}:${n}: duplicate entry '${pair}' (first at line ${seen[${pair}]})"
        seen[${pair}]="${n}"
        CPB_MATRIX+=("${pair}")
    done <"${file}"
    ((${#CPB_MATRIX[@]} > 0)) || _cpb_profile_fail "${label}: no supported combinations"
}

# _cpb_join <separator> <item...>
_cpb_join() {
    local sep="$1" out=''
    shift
    while (($# > 0)); do
        out+="${out:+${sep}}$1"
        shift
    done
    printf '%s\n' "${out}"
}

# cpb_matrix_select <php-minor> <os-id or empty>: sets CPB_TARGET_OS.
cpb_matrix_select() {
    local minor="$1" os="$2" pair supported
    local -a candidates=()
    if [[ -n "${os}" && ! "${os}" =~ ${CPB_OS_ID_RE} ]]; then
        cpb_die "${CPB_EXIT_USAGE}" "malformed OS id '${os}'"
    fi
    supported="$(_cpb_join ', ' "${CPB_MATRIX[@]}")"
    for pair in "${CPB_MATRIX[@]}"; do
        [[ "${pair#* }" == "${minor}" ]] && candidates+=("${pair% *}")
    done
    ((${#candidates[@]} > 0)) || cpb_die "${CPB_EXIT_RESOLVE}" "PHP ${minor} is not supported (supported: ${supported})"
    if [[ -n "${os}" ]]; then
        for pair in "${candidates[@]}"; do
            if [[ "${pair}" == "${os}" ]]; then
                # shellcheck disable=SC2034 # output, read by the caller
                CPB_TARGET_OS="${os}"
                return 0
            fi
        done
        cpb_die "${CPB_EXIT_RESOLVE}" "unsupported combination '${os} ${minor}' (supported: ${supported})"
    fi
    ((${#candidates[@]} == 1)) ||
        cpb_die "${CPB_EXIT_RESOLVE}" "several OS profiles support PHP ${minor} ($(_cpb_join ', ' "${candidates[@]}")): choose one with --os"
    # shellcheck disable=SC2034 # output, read by the caller
    CPB_TARGET_OS="${candidates[0]}"
}
