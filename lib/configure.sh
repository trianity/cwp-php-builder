# PHP configure arguments: generic rules that hold for every profile.
# shellcheck shell=bash
#
# PHP-specific choices (which options, which are obsolete for a minor
# version) live in profiles/php/<minor>.sh. The rules here are builder-wide
# invariants: argument shape, the CWP layout contract, bundled PCRE2 with
# JIT, NTS, and no dependence on /usr/local.
#
# Each argument is one array element of the form --name or --name=value.
# Values use a conservative character set without whitespace, quotes or
# shell metacharacters, so an argument can never split into several, and
# environment assignments such as CFLAGS=... cannot be smuggled in.

readonly CPB_CONFIGURE_ARG_RE="^--([${CPB_LOWER}${CPB_DIGIT}][${CPB_LOWER}${CPB_DIGIT}-]*)(=([${CPB_ALNUM}._/,:+@-]*))?\$"

# cpb_configure_name <arg>: print "--name" of "--name[=value]".
cpb_configure_name() {
    printf '%s\n' "${1%%=*}"
}

# cpb_configure_feature <--name>: the feature an option controls, without its
# enable/disable/with/without prefix.
cpb_configure_feature() {
    local name="${1#--}"
    case "${name}" in
    enable-* | with-*) name="${name#*-}" ;;
    disable-* | without-*) name="${name#*-}" ;;
    esac
    printf '%s\n' "${name}"
}

# cpb_configure_prohibited <arg> <thread-safety>: print why <arg> is never
# allowed, or return 1.
cpb_configure_prohibited() {
    local arg="$1" ts="$2" name value=''
    name="${arg%%=*}"
    [[ "${arg}" == *=* ]] && value="${arg#*=}"
    case "${name}" in
    --with-external-pcre) # policy-allow: CPB013 the validator rejects this option
        printf 'PHP uses its bundled PCRE2 with JIT\n'
        return 0
        ;;
    --without-pcre-jit)
        printf 'PCRE JIT must stay enabled\n'
        return 0
        ;;
    --enable-zts | --enable-maintainer-zts)
        if [[ "${ts}" == nts ]]; then
            printf 'the profile builds NTS PHP\n'
            return 0
        fi
        ;;
    esac
    if [[ "${value}" == */usr/local* ]]; then
        printf 'no configure input may come from /usr/local\n'
        return 0
    fi
    if [[ "${value}" == *opensslso* ]]; then
        printf 'the legacy CWP OpenSSL build is not used\n'
        return 0
    fi
    return 1
}

# cpb_configure_validate <label> <thread-safety> <minor> <required...> -- <arg...>
# <required> items are "--name" (must be present without a value) or
# "--name=value" (must be present with exactly this value). Unsupported
# options come from CPB_UNSUPPORTED_REASON[--name]. Exits with
# CPB_EXIT_PROFILE on the first violation.
cpb_configure_validate() {
    local label="$1" ts="$2" minor="$3"
    shift 3
    local -a required=()
    while (($# > 0)) && [[ "$1" != -- ]]; do
        required+=("$1")
        shift
    done
    shift
    local arg name feature reason want
    local -A by_name=() by_feature=()
    for arg in "$@"; do
        [[ "${arg}" =~ ${CPB_CONFIGURE_ARG_RE} ]] ||
            _cpb_profile_fail "${label}: malformed configure argument '${arg}' (expected one --name or --name=value)"
        if reason="$(cpb_configure_prohibited "${arg}" "${ts}")"; then
            _cpb_profile_fail "${label}: prohibited configure option ${arg}: ${reason}"
        fi
        name="$(cpb_configure_name "${arg}")"
        if [[ -n "${CPB_UNSUPPORTED_REASON[${name}]:-}" ]]; then
            _cpb_profile_fail "${label}: configure option ${arg} is not supported by PHP ${minor}: ${CPB_UNSUPPORTED_REASON[${name}]}"
        fi
        feature="$(cpb_configure_feature "${name}")"
        if [[ -n "${by_feature[${feature}]:-}" ]]; then
            _cpb_profile_fail "${label}: conflicting configure options ${by_feature[${feature}]} and ${arg}"
        fi
        by_feature[${feature}]="${arg}"
        by_name[${name}]="${arg}"
    done
    for want in "${required[@]}"; do
        name="${want%%=*}"
        arg="${by_name[${name}]:-}"
        [[ -n "${arg}" ]] || _cpb_profile_fail "${label}: required configure option missing: ${name}"
        [[ "${arg}" == "${want}" ]] || _cpb_profile_fail "${label}: configure option ${arg} must be ${want}"
    done
}
