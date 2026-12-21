# PHP version argument syntax.
# shellcheck shell=bash

# Exact patch version: three dot-separated decimal numbers without leading
# zeros, e.g. 8.5.14. Pre-release suffixes are not accepted.
readonly CPB_NUMBER_RE="(0|[123456789][${CPB_DIGIT}]{0,3})"
readonly CPB_VERSION_RE="^${CPB_NUMBER_RE}\\.${CPB_NUMBER_RE}\\.${CPB_NUMBER_RE}\$"

# cpb_version_minor <version>: print MAJOR.MINOR of an exact version, or
# return 1 when the version is malformed.
cpb_version_minor() {
    [[ "$1" =~ ${CPB_VERSION_RE} ]] || return 1
    printf '%s.%s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
}

# Version manifest: profiles/php/<minor>.versions.
#
# One "<version> <sha256> <url>" line per release, separated by whitespace;
# blank lines and full-line comments are ignored. The manifest is data. A
# version is never guessed: only an exact listed version resolves.

readonly CPB_SHA256_RE="^[${CPB_DIGIT}abcdef]{64}\$"
readonly CPB_HTTPS_URL_RE="^https://[${CPB_ALNUM}]([${CPB_ALNUM}.-]*[${CPB_ALNUM}])?(:[${CPB_DIGIT}]{1,5})?(/[${CPB_ALNUM}._+-]*)+\$"

# cpb_https_url_ok <url>: a plain https URL with a host and a path; no user
# information, query, fragment, percent escapes or dot segments.
cpb_https_url_ok() {
    local url="$1" path
    [[ "${url}" =~ ${CPB_HTTPS_URL_RE} ]] || return 1
    path="/${url#https://*/}"
    [[ "${path}/" != *'/../'* && "${path}/" != *'/./'* && "${path}" != *'//'* ]]
}

# cpb_manifest_read <file> <label> <php-minor>
# Sets CPB_VERSIONS (file order), CPB_VERSION_SHA256[v], CPB_VERSION_URL[v].
cpb_manifest_read() {
    local file="$1" label="$2" minor="$3" line version sha url archive v_minor
    local -i n=0
    local -a fields=()
    local -A line_of=() sha_owner=() url_owner=()
    CPB_VERSIONS=()
    declare -gA CPB_VERSION_SHA256=() CPB_VERSION_URL=()
    cpb_check_data_file "${file}" "${label}"
    while IFS= read -r line || [[ -n "${line}" ]]; do
        n+=1
        [[ "${line}" != *$'\r'* ]] || _cpb_profile_fail "${label}:${n}: carriage return (use Unix line endings)"
        [[ "${line}" =~ ^[[:space:]]*(#.*)?$ ]] && continue
        read -r -a fields <<<"${line}"
        ((${#fields[@]} == 3)) ||
            _cpb_profile_fail "${label}:${n}: expected 3 fields (version sha256 url), found ${#fields[@]}"
        version="${fields[0]}" sha="${fields[1]}" url="${fields[2]}"

        v_minor="$(cpb_version_minor "${version}")" ||
            _cpb_profile_fail "${label}:${n}: malformed version '${version}'"
        [[ "${v_minor}" == "${minor}" ]] ||
            _cpb_profile_fail "${label}:${n}: version ${version} does not belong to PHP ${minor}"
        [[ -z "${line_of[${version}]:-}" ]] ||
            _cpb_profile_fail "${label}:${n}: duplicate version ${version} (first at line ${line_of[${version}]})"

        [[ "${sha}" =~ ${CPB_SHA256_RE} ]] ||
            _cpb_profile_fail "${label}:${n}: malformed sha256 '${sha}' (expected 64 lower-case hex digits)"
        [[ -n "${sha//${sha:0:1}/}" ]] ||
            _cpb_profile_fail "${label}:${n}: placeholder sha256 '${sha}'"
        [[ -z "${sha_owner[${sha}]:-}" ]] ||
            _cpb_profile_fail "${label}:${n}: sha256 already declared for ${sha_owner[${sha}]}"

        cpb_https_url_ok "${url}" ||
            _cpb_profile_fail "${label}:${n}: source URL must be a plain https:// URL: '${url}'"
        archive="${url##*/}"
        [[ "${archive}" =~ ^php-(.+)\.tar\.(gz|bz2|xz)$ && "${BASH_REMATCH[1]}" == "${version}" ]] ||
            _cpb_profile_fail "${label}:${n}: archive name does not match version ${version}: '${url}'"
        [[ -z "${url_owner[${url}]:-}" ]] ||
            _cpb_profile_fail "${label}:${n}: source URL already declared for ${url_owner[${url}]}"

        line_of[${version}]="${n}"
        sha_owner[${sha}]="${version}"
        url_owner[${url}]="${version}"
        CPB_VERSIONS+=("${version}")
        CPB_VERSION_SHA256[${version}]="${sha}"
        CPB_VERSION_URL[${version}]="${url}"
    done <"${file}"
    ((${#CPB_VERSIONS[@]} > 0)) || _cpb_profile_fail "${label}: no versions"
}

# cpb_manifest_find <version>: sets CPB_SOURCE_SHA256 and CPB_SOURCE_URL for
# an exactly listed version; otherwise exits with CPB_EXIT_RESOLVE.
cpb_manifest_find() {
    local version="$1"
    if [[ -z "${CPB_VERSION_SHA256[${version}]:-}" ]]; then
        cpb_die "${CPB_EXIT_RESOLVE}" "unknown PHP version ${version} (known for ${version%.*}: ${CPB_VERSIONS[*]})"
    fi
    # shellcheck disable=SC2034 # outputs, read by the caller
    CPB_SOURCE_SHA256="${CPB_VERSION_SHA256[${version}]}"
    # shellcheck disable=SC2034
    CPB_SOURCE_URL="${CPB_VERSION_URL[${version}]}"
}
