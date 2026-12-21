# File discovery shared by tests/run.sh and tests/policy/check-policy.sh.
# shellcheck shell=bash
#
# "Project files" are the files new code is judged by. Legacy reference
# material (builders/, hooks/) is excluded from every gate, as are docs and
# the locally fetched tools.

# Path prefixes (relative to the project root) that never take part in gates.
CPB_EXCLUDED_PREFIXES=(
    builders/
    hooks/
    docs/
    .tools/
    .idea/
    tests/reports/
)

# Legacy directories, used only for the informational baseline report.
CPB_LEGACY_PREFIXES=(
    builders/
    hooks/
)

# cpb_all_files <root>: every file in the tree, NUL-free, one per line,
# relative to <root>. Uses git (tracked + untracked, honouring .gitignore)
# when <root> is a work tree, otherwise find.
cpb_all_files() {
    local root="$1" rel
    if git -C "${root}" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        while IFS= read -r -d '' rel; do
            [[ -f "${root}/${rel}" ]] && printf '%s\n' "${rel}"
        done < <(git -C "${root}" ls-files -z --cached --others --exclude-standard)
    else
        (cd "${root}" && find . -path ./.git -prune -o -type f -print | sed 's|^\./||')
    fi | LC_ALL=C sort -u
}

# cpb_has_prefix <path> <prefix...>
cpb_has_prefix() {
    local path="$1" prefix
    shift
    for prefix in "$@"; do
        [[ "${path}" == "${prefix}"* ]] && return 0
    done
    return 1
}

# cpb_is_shell_file <root> <rel>
cpb_is_shell_file() {
    local root="$1" rel="$2" first=''
    case "${rel}" in
    *.sh | *.bash | *.bats) return 0 ;;
    *.*) return 1 ;;
    esac
    IFS= read -r first <"${root}/${rel}" 2>/dev/null || true
    [[ "${first}" =~ ^#!.*(/|[[:space:]])(bash|sh|bats)([[:space:]]|$) ]]
}

# cpb_project_files <root>: gated, non-markdown text files.
cpb_project_files() {
    local root="$1" rel
    while IFS= read -r rel; do
        cpb_has_prefix "${rel}" "${CPB_EXCLUDED_PREFIXES[@]}" && continue
        case "${rel}" in
        *.md) continue ;;
        esac
        grep -Iq . "${root}/${rel}" 2>/dev/null || continue
        printf '%s\n' "${rel}"
    done < <(cpb_all_files "${root}")
}

# cpb_project_shell_files <root>
cpb_project_shell_files() {
    local root="$1" rel
    while IFS= read -r rel; do
        cpb_is_shell_file "${root}" "${rel}" && printf '%s\n' "${rel}"
    done < <(cpb_project_files "${root}")
}

# cpb_legacy_shell_files <root>
cpb_legacy_shell_files() {
    local root="$1" rel
    while IFS= read -r rel; do
        cpb_has_prefix "${rel}" "${CPB_LEGACY_PREFIXES[@]}" || continue
        cpb_is_shell_file "${root}" "${rel}" && printf '%s\n' "${rel}"
    done < <(cpb_all_files "${root}")
}
