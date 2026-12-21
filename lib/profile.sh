# Profile files: a strict parser for Bash-syntax data files.
# shellcheck shell=bash
#
# Profiles (profiles/os/*.sh, profiles/php/*.sh) are written in Bash syntax
# so that ShellCheck, shfmt and "bash -n" can check them, but the builder
# never executes them: no source, no eval. This parser accepts only literal
# assignments and rejects everything else, so a profile cannot run code.
#
# Accepted lines:
#   blank lines and comments
#   KEY=WORD                  scalar; WORD may be empty
#   KEY=(WORD ...)            array, on one line or over several lines,
#                             one or more WORDs per line, ")" closes it
# WORD is one of
#   "text"   double quoted, without $ ` \ and "
#   'text'   single quoted, without '
#   text     unquoted, from the set A-Z a-z 0-9 . _ / : @ % + , = -
# Words are separated by whitespace; a comment starts with whitespace and #.
# Concatenated words ("a"b), expansions, globs, escapes, commands and
# declarations are rejected, so the value the parser reads is exactly the
# value Bash would assign.
#
# Parsed values are kept in global associative arrays, keyed by profile key:
#   CPB_KIND[key]    scalar | array
#   CPB_SCALAR[key]  scalar value
#   CPB_ARRAY[key]   array elements joined by newlines; CPB_COUNT[key] items
#   CPB_WHERE[key]   "label:line" of the definition

readonly _CPB_TOKEN_RE='^("[^"$`\\]*"|'"'"'[^'"'"']*'"'"'|['"${CPB_ALNUM}"'._/:@%+,=-]+)(.*)$'
readonly _CPB_ASSIGN_RE="^([${CPB_ALNUM}_]+)=(.*)\$"

# cpb_profile_reset: forget every parsed key.
cpb_profile_reset() {
    declare -gA CPB_KIND=() CPB_SCALAR=() CPB_ARRAY=() CPB_COUNT=() CPB_WHERE=()
}

# _cpb_profile_fail <message...>: invalid profile data.
_cpb_profile_fail() {
    cpb_die "${CPB_EXIT_PROFILE}" "$@"
}

# cpb_check_data_file <path> <label>: a profile or manifest must be a regular
# file (not a symbolic link), owned by root or the current user, and not
# writable by other users.
cpb_check_data_file() {
    local path="$1" label="$2" meta uid mode
    [[ ! -L "${path}" ]] || _cpb_profile_fail "${label}: must not be a symbolic link"
    [[ -f "${path}" ]] || _cpb_profile_fail "${label}: not a regular file"
    meta="$(stat -c '%u %a' -- "${path}")"
    uid="${meta% *}" mode="${meta#* }"
    (((8#${mode} & 8#002) == 0)) || _cpb_profile_fail "${label}: must not be writable by other users"
    [[ "${uid}" == 0 || "${uid}" == "${EUID}" ]] ||
        _cpb_profile_fail "${label}: must be owned by root or the current user"
}

# cpb_check_data_dir <path> <label>: the profile tree must be a directory,
# owned by root or the current user, and not writable by other users.
cpb_check_data_dir() {
    local path="$1" label="$2" meta uid mode
    [[ -d "${path}" ]] || _cpb_profile_fail "${label}: profile directory not found"
    meta="$(stat -c '%u %a' -- "${path}")"
    uid="${meta% *}" mode="${meta#* }"
    (((8#${mode} & 8#002) == 0)) || _cpb_profile_fail "${label}: must not be writable by other users"
    [[ "${uid}" == 0 || "${uid}" == "${EUID}" ]] ||
        _cpb_profile_fail "${label}: must be owned by root or the current user"
}

# _cpb_words <text>: split <text> into literal words.
# Sets _CPB_WORDS (unquoted words) and _CPB_CLOSED (1 if ")" ended the text).
# Returns 1 if the text is not a sequence of literal words.
_cpb_words() {
    local rest="$1" word
    _CPB_WORDS=()
    _CPB_CLOSED=0
    while :; do
        rest="${rest#"${rest%%[![:space:]]*}"}"
        if [[ -z "${rest}" || "${rest}" == '#'* ]]; then
            return 0
        fi
        if [[ "${rest}" == ')'* ]]; then
            _CPB_CLOSED=1
            rest="${rest:1}"
            [[ "${rest}" =~ ^([[:space:]]+#.*)?[[:space:]]*$ ]]
            return
        fi
        [[ "${rest}" =~ ${_CPB_TOKEN_RE} ]] || return 1
        word="${BASH_REMATCH[1]}" rest="${BASH_REMATCH[2]}"
        [[ -z "${rest}" || "${rest}" == [[:space:]]* || "${rest}" == ')'* ]] || return 1
        case "${word}" in
        \"* | \'*) word="${word:1:${#word}-2}" ;;
        esac
        _CPB_WORDS+=("${word}")
    done
}

# _cpb_define <label> <line> <key> <kind> <value...>
_cpb_define() {
    local label="$1" line="$2" key="$3" kind="$4"
    shift 4
    local first="${CPB_WHERE[${key}]:-}"
    if [[ -n "${first}" ]]; then
        if [[ "${first%:*}" == "${label}" ]]; then
            _cpb_profile_fail "${label}:${line}: duplicate key '${key}' (first defined at line ${first##*:})"
        fi
        _cpb_profile_fail "${label}:${line}: duplicate key '${key}' (first defined at ${first})"
    fi
    CPB_KIND[${key}]="${kind}"
    CPB_WHERE[${key}]="${label}:${line}"
    if [[ "${kind}" == scalar ]]; then
        CPB_SCALAR[${key}]="${1-}"
    else
        CPB_COUNT[${key}]=$#
        local IFS=$'\n'
        CPB_ARRAY[${key}]="$*"
    fi
}

# cpb_profile_read <file> <label> <KEY:scalar|KEY:array...>
# Parse <file>, accepting only the listed keys with their kinds. <label> is
# the name used in diagnostics. Exits with CPB_EXIT_PROFILE on any error.
cpb_profile_read() {
    local file="$1" label="$2"
    shift 2
    local -A kinds=()
    local spec
    for spec in "$@"; do
        kinds[${spec%%:*}]="${spec#*:}"
    done

    cpb_check_data_file "${file}" "${label}"

    local line key rest open_key='' open_line=0
    local -i n=0
    local -a items=()
    while IFS= read -r line || [[ -n "${line}" ]]; do
        n+=1
        [[ "${line}" != *$'\r'* ]] || _cpb_profile_fail "${label}:${n}: carriage return (use Unix line endings)"

        if [[ -n "${open_key}" ]]; then
            _cpb_words "${line}" || _cpb_profile_fail "${label}:${n}: not a literal array element"
            items+=("${_CPB_WORDS[@]}")
            if ((_CPB_CLOSED == 1)); then
                _cpb_define "${label}" "${open_line}" "${open_key}" array "${items[@]}"
                open_key=''
            fi
            continue
        fi

        [[ "${line}" =~ ^[[:space:]]*(#.*)?$ ]] && continue
        [[ "${line}" =~ ${_CPB_ASSIGN_RE} ]] ||
            _cpb_profile_fail "${label}:${n}: not a literal assignment"
        key="${BASH_REMATCH[1]}" rest="${BASH_REMATCH[2]}"
        [[ -n "${kinds[${key}]:-}" ]] || _cpb_profile_fail "${label}:${n}: unknown key '${key}'"

        if [[ "${rest}" == '('* ]]; then
            [[ "${kinds[${key}]}" == array ]] || _cpb_profile_fail "${label}:${n}: key '${key}' must be a scalar"
            _cpb_words "${rest:1}" || _cpb_profile_fail "${label}:${n}: not a literal assignment"
            items=("${_CPB_WORDS[@]}")
            if ((_CPB_CLOSED == 1)); then
                _cpb_define "${label}" "${n}" "${key}" array "${items[@]}"
            else
                # Report a duplicate at its first line, not where it closes.
                [[ -z "${CPB_WHERE[${key}]:-}" ]] || _cpb_define "${label}" "${n}" "${key}" array
                open_key="${key}" open_line="${n}"
            fi
        else
            if ! _cpb_words "${rest}" || ((_CPB_CLOSED == 1 || ${#_CPB_WORDS[@]} > 1)); then
                _cpb_profile_fail "${label}:${n}: not a literal assignment"
            fi
            [[ "${kinds[${key}]}" == scalar ]] || _cpb_profile_fail "${label}:${n}: key '${key}' must be an array"
            _cpb_define "${label}" "${n}" "${key}" scalar "${_CPB_WORDS[@]}"
        fi
    done <"${file}"

    [[ -z "${open_key}" ]] || _cpb_profile_fail "${label}:${open_line}: array '${open_key}' is not closed"
}

# cpb_has <key>: true if <key> was defined by a parsed profile.
cpb_has() {
    [[ -n "${CPB_KIND[$1]:-}" ]]
}

# cpb_get <key>: print a scalar value (empty if undefined).
cpb_get() {
    printf '%s\n' "${CPB_SCALAR[$1]:-}"
}

# cpb_get_array <key> <array-name>: copy array elements into <array-name>
# (empty if undefined).
cpb_get_array() {
    local -n _cpb_out="$2"
    _cpb_out=()
    if ((${CPB_COUNT[$1]:-0} > 0)); then
        mapfile -t _cpb_out <<<"${CPB_ARRAY[$1]}"
    fi
}

# cpb_profile_dump: print every parsed key, sorted, for tests and debugging.
cpb_profile_dump() {
    local key i
    local -a keys=() items=()
    ((${#CPB_KIND[@]} > 0)) || return 0
    mapfile -t keys < <(printf '%s\n' "${!CPB_KIND[@]}" | sort)
    for key in "${keys[@]}"; do
        if [[ "${CPB_KIND[${key}]}" == scalar ]]; then
            printf '%s=%s\n' "${key}" "${CPB_SCALAR[${key}]}"
        elif ((CPB_COUNT[${key}] == 0)); then
            printf '%s=()\n' "${key}"
        else
            cpb_get_array "${key}" items
            for i in "${!items[@]}"; do
                printf '%s[%d]=%s\n' "${key}" "${i}" "${items[i]}"
            done
        fi
    done
}
