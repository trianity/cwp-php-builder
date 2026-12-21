#!/bin/bash
# policy-file-allow: ALL this file defines the forbidden patterns
#
# L1 policy checks for new code. See CONTRIBUTING.md for the rule list.
#
# Usage: check-policy.sh [--root DIR] [PATH...]
#   Without PATHs, all project files below DIR are checked (legacy builders/
#   and hooks/, docs/ and .tools/ are excluded). With PATHs, exactly those
#   files are checked.
#
# Paths: every path (explicit or discovered) is canonicalized with realpath
#   (relative paths are taken relative to DIR; dot segments and symlinks are
#   resolved) before classification. Rules, test-only exceptions and workflow
#   checks apply to the canonical repository-relative path, which is also the
#   path reported. A path that resolves outside DIR is a usage error (exit 2).
#   Equivalent paths are checked once.
#
# Output: one line per violation, "path:line:RULE: message", sorted by path
#   and line number, then by the rest of the line. Distinct findings on the
#   same line are all kept; only identical lines are collapsed.
# Exit:   0 no violations, 1 violations found, 2 usage error.
#
# Suppression:
#   inline      <code>  # policy-allow: CPB010[,CPB011] <reason>
#   file level  # policy-file-allow: CPB010[,...]|ALL <reason>
#               (first 10 lines, honoured only for files under tests/)

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/lib/files.sh
source "${SCRIPT_DIR}/../lib/files.sh"

# Rule table: ID, extended regular expression, message.
RULE_IDS=()
RULE_RES=()
RULE_MSGS=()
add_rule() {
    RULE_IDS+=("$1")
    RULE_RES+=("$2")
    RULE_MSGS+=("$3")
}

add_rule CPB001 '/usr/local/cwp/\.conf' \
    'references generated CWP build configuration'
add_rule CPB002 '/usr/local/cwpsrv/htdocs/resources/conf|(^|[[:space:]"'"'"'=(])/scripts/[A-Za-z0-9_]+' \
    'references live CWP hook scripts'
add_rule CPB003 '(^|[[:space:]"'"'"'=/(.])(builders/build-php-fpm|hooks/el[0-9]+/)' \
    'uses legacy builder/hook material'
add_rule CPB010 '(^|[^[:alnum:]_])ldconfig([^[:alnum:]_]|$)' \
    'changes the global linker cache'
add_rule CPB011 '/usr/local/lib(64)?([/[:space:]"'"'"':]|$)|/etc/ld\.so\.(conf|preload)' \
    'touches global library locations'
add_rule CPB012 '(^|[^[:alnum:]_])LD_(LIBRARY_PATH|PRELOAD)([^[:alnum:]_]|$)' \
    'uses LD_LIBRARY_PATH or LD_PRELOAD'
add_rule CPB013 '--with-external-pcre' \
    'links PHP against an external PCRE2'
add_rule CPB020 'http://' \
    'uses plain HTTP'
add_rule CPB021 '(^|[[:space:]])curl([[:space:]].*)?[[:space:]](-[A-Za-z]*k[A-Za-z]*|--insecure)([[:space:]]|$)|--no-check-certificate|GIT_SSL_NO_VERIFY|sslverify[[:space:]]*=[[:space:]]*(0|false|no)' \
    'disables TLS certificate verification'
add_rule CPB022 '(^|[[:space:];|&])(wget|curl)[[:space:]]([^|;&]*[[:space:]])?["'"'"']?[A-Za-z0-9][A-Za-z0-9.-]*\.[A-Za-z]{2,}/' \
    'downloads from a URL without an explicit https:// scheme'
add_rule CPB023 'pecl\.php\.net/get/[A-Za-z0-9_]+(["'"'"'[:space:]]|$)' \
    'downloads an unpinned PECL package'
add_rule CPB030 '(^|[[:space:];&|(])eval([[:space:]]|$)' \
    'uses eval'
# CPB031: the shell name must end at a shell word boundary: whitespace, end
# of line, a bash metacharacter (; & | ( ) < >) or a closing backtick. Longer
# executable names (bashful, shellcheck, sh-installer, ...) do not match.
add_rule CPB031 '(curl|wget)[^|]*\|[[:space:]]*(sudo[[:space:]]+)?(ba|z|da)?sh([[:space:];&|()<>`]|$)' \
    'pipes a download into a shell'

ALLOW_INLINE_RE='#[[:space:]]*policy-allow:[[:space:]]*([A-Z0-9,]+)([[:space:]]+([^[:space:]].*))?$'
ALLOW_FILE_RE='^#[[:space:]]*policy-file-allow:[[:space:]]*([A-Z0-9,]+)([[:space:]]+([^[:space:]].*))?$'
COMMENT_RE='^[[:space:]]*#'

usage() {
    printf 'usage: %s [--root DIR] [PATH...]\n' "$0" >&2
    exit 2
}

# report <rel> <line> <rule> <message>
report() {
    printf '%s:%s:%s: %s\n' "$1" "$2" "$3" "$4"
}

# list_contains <csv> <item>
list_contains() {
    [[ ",$1," == *",$2,"* ]]
}

# check_workflow <root> <rel>: manual dispatch is the only allowed trigger.
check_workflow() {
    local root="$1" rel="$2" line key inline tok
    local -a toks
    local -i n=0 on_line=0 on_indent=-1 child_indent=-1 indent dispatch=0
    while IFS= read -r line || [[ -n "${line}" ]]; do
        n+=1
        [[ "${line}" =~ ^[[:space:]]*(#|$) ]] && continue
        line="${line%%$'\r'}"
        [[ "${line}" =~ ^([[:space:]]*) ]]
        indent=${#BASH_REMATCH[1]}
        if ((on_line == 0)); then
            if [[ "${line}" =~ ^([[:space:]]*)[\"\']?on[\"\']?:[[:space:]]*(.*)$ ]]; then
                on_line=n
                on_indent=${#BASH_REMATCH[1]}
                inline="${BASH_REMATCH[2]%%#*}"
                inline="${inline//[\[\]\"\' ]/}"
                if [[ -n "${inline}" ]]; then
                    IFS=',' read -r -a toks <<<"${inline}"
                    for tok in "${toks[@]}"; do
                        if [[ "${tok}" == workflow_dispatch ]]; then
                            dispatch=1
                        elif [[ -n "${tok}" ]]; then
                            report "${rel}" "${n}" CPB040 "workflow trigger '${tok}' is not allowed (manual dispatch only)"
                        fi
                    done
                    on_line=-1
                fi
            fi
            continue
        fi
        ((on_line > 0)) || continue
        if ((indent <= on_indent)); then
            on_line=-1
            continue
        fi
        if ((child_indent < 0)); then
            child_indent=indent
        fi
        ((indent == child_indent)) || continue
        if [[ "${line}" =~ ^[[:space:]]*[\"\']?([A-Za-z_]+)[\"\']?[[:space:]]*: ]]; then
            key="${BASH_REMATCH[1]}"
            if [[ "${key}" == workflow_dispatch ]]; then
                dispatch=1
            else
                report "${rel}" "${n}" CPB040 "workflow trigger '${key}' is not allowed (manual dispatch only)"
            fi
        fi
    done <"${root}/${rel}"
    if ((dispatch == 0)); then
        report "${rel}" 1 CPB041 'workflow has no workflow_dispatch trigger'
    fi
}

# check_file <root> <rel>
check_file() {
    local root="$1" rel="$2" file="$1/$2" line lineno text allowed=''
    local -i i n=0

    # File-level allow (first 10 lines).
    while IFS= read -r line && ((n < 10)); do
        n+=1
        [[ "${line}" =~ ${ALLOW_FILE_RE} ]] || continue
        if [[ "${rel}" != tests/* ]]; then
            report "${rel}" "${n}" CPB000 'policy-file-allow is only honoured under tests/'
        elif [[ -z "${BASH_REMATCH[3]}" ]]; then
            report "${rel}" "${n}" CPB000 'policy-file-allow requires a reason'
        else
            allowed="${BASH_REMATCH[1]}"
        fi
    done <"${file}"

    # Inline allows without a reason.
    while IFS=: read -r lineno text; do
        [[ "${text}" =~ ${ALLOW_INLINE_RE} ]] || continue
        if [[ -z "${BASH_REMATCH[3]}" ]]; then
            report "${rel}" "${lineno}" CPB000 'policy-allow requires a reason'
        fi
    done < <(grep -nE 'policy-allow:' -- "${file}" || true)

    for i in "${!RULE_IDS[@]}"; do
        if [[ -n "${allowed}" ]] && { [[ "${allowed}" == ALL ]] || list_contains "${allowed}" "${RULE_IDS[i]}"; }; then
            continue
        fi
        while IFS=: read -r lineno text; do
            [[ "${text}" =~ ${COMMENT_RE} ]] && continue
            if [[ "${text}" =~ ${ALLOW_INLINE_RE} && -n "${BASH_REMATCH[3]}" ]] &&
                list_contains "${BASH_REMATCH[1]}" "${RULE_IDS[i]}"; then
                continue
            fi
            report "${rel}" "${lineno}" "${RULE_IDS[i]}" "${RULE_MSGS[i]}"
        done < <(grep -nE -- "${RULE_RES[i]}" "${file}" || true)
    done

    case "${rel}" in
    .github/workflows/*.yml | .github/workflows/*.yaml) check_workflow "${root}" "${rel}" ;;
    esac
}

# canonical_rel <canonical-root> <path>
# Print the canonical root-relative path of an existing regular file. Exit 2
# when the path does not exist or resolves outside the root.
canonical_rel() {
    local root="$1" path="$2" abs
    [[ "${path}" == /* ]] || path="${root}/${path}"
    if ! abs="$(realpath -e -- "${path}" 2>/dev/null)" || [[ ! -f "${abs}" ]]; then
        printf 'check-policy: no such file: %s\n' "$2" >&2
        exit 2
    fi
    if [[ "${abs}" != "${root}"/* ]]; then
        printf 'check-policy: path resolves outside the repository root: %s\n' "$2" >&2
        exit 2
    fi
    printf '%s\n' "${abs#"${root}"/}"
}

main() {
    local root='' rel canon out
    local -a paths=() rels=()
    local -A seen=()

    while (($# > 0)); do
        case "$1" in
        --root)
            (($# >= 2)) || usage
            root="$2"
            shift 2
            ;;
        --help | -h) usage ;;
        -*) usage ;;
        *)
            paths+=("$1")
            shift
            ;;
        esac
    done
    root="${root:-$(cd "${SCRIPT_DIR}/../.." && pwd)}"
    [[ -d "${root}" ]] || {
        printf 'check-policy: not a directory: %s\n' "${root}" >&2
        exit 2
    }
    root="$(realpath -e -- "${root}")"

    if ((${#paths[@]} == 0)); then
        mapfile -t paths < <(cpb_project_files "${root}")
    fi
    for rel in "${paths[@]}"; do
        canon="$(canonical_rel "${root}" "${rel}")" || exit 2
        [[ -n "${seen[${canon}]:-}" ]] && continue
        seen[${canon}]=1
        rels+=("${canon}")
    done
    ((${#rels[@]} > 0)) || return 0

    out="$(
        for rel in "${rels[@]}"; do
            check_file "${root}" "${rel}"
        done | LC_ALL=C sort -t: -k1,1 -k2,2n -k3 -u
    )"
    if [[ -n "${out}" ]]; then
        printf '%s\n' "${out}"
        exit 1
    fi
}

main "$@"
