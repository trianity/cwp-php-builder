# Four-phase dependency provenance: evidence classifier and discovery
# (architecture §5.5, AC-62 discovery, D-PCRE-01..05, F-20, F-21).
# shellcheck shell=bash
#
# Phases: 1 metadata (pkg-config), 2 compiler header, 3 link input,
# 4 runtime library. check discovers what is knowable without compiling:
# the metadata pkg-config resolves, the compiler's and the linker's
# built-in search orders, and the global linker configuration. A copy
# earlier in a search order that would shadow the RPM-owned file is a host
# finding; it does not prove which file a build will select. The actual
# header and link selection (P05) and the runtime resolution of the staged
# binary (P06) stay pending. Comparisons use exact directories, never
# prefixes: /usr/local/include is under /usr but is not /usr/include.
#
# Finding classes (D-PCRE-05) are kept apart: host contamination (an
# unowned copy), protected vendor dependency (owned by a protected vendor
# package; an unrelated vendor dependency), unexpected candidate dependency
# (owned by another package), unverified required dependency (fails
# closed), legitimate transitive system dependency, and build input
# contamination (lib/integrity.sh).

# --- classifier ---------------------------------------------------------------

readonly CPB_DEP_KEY_RE='^(dependency|verdict|build|run|rpm\.version|host\.shadow|failure|expected\.(provider|includedir|libdir|version|jit|runtime)|(metadata|header|link|runtime)\.(path|version|owner|includedir|libdir|soname|state|jit|abi|tool|pcfile|pcfile\.rpm\.verify|rpm\.verify|devsymlink|devsymlink\.abi|devsymlink\.expected\.abi|devsymlink\.rpm\.verify)|[a-z]\.(path|soname|owner|sha256)|php\.(needed\.pcre2|pcre\.bundled|pcre\.jit)|transitive\.(library|via|path|owner)|fpm\.(test|error)|pcre\.(functional|jit))$'

# shellcheck disable=SC2034 # DEP_VERDICT and DEP_REASONS are the outputs
# cpb_dep_classify <evidence file>: sets DEP_VERDICT (pass, pending,
# host-warning, violation, fail-closed, ambiguous-provider, reported,
# not-pcre2, pcre2-failure, malformed) and DEP_REASONS.
cpb_dep_classify() {
    local line key value
    local -A ev=()
    DEP_VERDICT='' DEP_REASONS=()
    while IFS= read -r line || [[ -n "${line}" ]]; do
        [[ -z "${line}" || "${line}" == '#'* ]] && continue
        key="${line%%=*}" value="${line#*=}"
        if [[ "${line}" != *=* || ! "${key}" =~ ${CPB_DEP_KEY_RE} ]]; then
            DEP_VERDICT=malformed DEP_REASONS=("unknown evidence: ${line}")
            return 0
        fi
        ev[${key}]="${value}"
    done <"$1"
    if [[ -n "${ev["a.path"]+set}" ]]; then
        _cpb_dep_providers ev
    elif [[ -n "${ev[failure]+set}" ]]; then
        if [[ "${ev["pcre.functional"]:-}" == ok && "${ev["pcre.jit"]:-}" == 1 ]]; then
            DEP_VERDICT=not-pcre2 DEP_REASONS=("failure ${ev[failure]}: PCRE works with JIT, so it is not a PCRE2 failure")
        else
            DEP_VERDICT=pcre2-failure DEP_REASONS=("failure ${ev[failure]} with a broken PCRE capability")
        fi
    elif [[ -n "${ev["php.needed.pcre2"]+set}" ]]; then
        if [[ "${ev["php.needed.pcre2"]}" == no && "${ev["php.pcre.bundled"]:-}" == yes ]]; then
            DEP_VERDICT=reported
            DEP_REASONS=("legitimate transitive system dependency: ${ev["transitive.library"]:-?} via ${ev["transitive.via"]:-?} from ${ev["transitive.owner"]:-?}; PHP uses its bundled PCRE2")
        else
            DEP_VERDICT=violation DEP_REASONS=('PHP itself needs an external PCRE2 or is not proven bundled (D-PCRE-01)')
        fi
    else
        _cpb_dep_phases ev
    fi
}

# _cpb_dep_providers <assoc name>: several files with one SONAME.
_cpb_dep_providers() {
    local -n e="$1"
    local k id
    local -a ids=()
    local -A digests=()
    for k in "${!e[@]}"; do
        [[ "${k}" =~ ^([a-z])\.path$ ]] && ids+=("${BASH_REMATCH[1]}")
    done
    mapfile -t ids < <(printf '%s\n' "${ids[@]}" | LC_ALL=C sort)
    for id in "${ids[@]}"; do
        digests[${e["${id}.sha256"]:-?}]=1
        if [[ "${e["${id}.owner"]:-}" == - || -z "${e["${id}.owner"]:-}" ]]; then
            DEP_REASONS+=("${id}: ${e["${id}.path"]} has no owning package: never a candidate input")
        else
            DEP_REASONS+=("${id}: ${e["${id}.path"]} owned by ${e["${id}.owner"]} (sha256 ${e["${id}.sha256"]:-unknown})")
        fi
    done
    if ((${#ids[@]} > 1 && ${#digests[@]} > 1)); then DEP_VERDICT=ambiguous-provider; else DEP_VERDICT=pass; fi
}

# _cpb_dep_phases <assoc name>: compare each phase with the expectation.
# shellcheck disable=SC2034 # DEP_VERDICT is an output
_cpb_dep_phases() {
    local -n e="$1"
    local p want_dir got_dir want_ver ver_label
    local -a violation=() closed=() pending=()
    want_ver="${e["expected.version"]:-${e["rpm.version"]:-}}"
    ver_label=''
    [[ -n "${e["expected.version"]+set}" || -z "${e["rpm.version"]+set}" ]] || ver_label='the installed RPM version '
    for p in metadata header link runtime; do
        case "${e["${p}.state"]:-}" in
        pending) pending+=("${p}: pending") ;;
        unavailable) closed+=("${p}: provenance unavailable") ;;
        esac
        case "${p}" in
        metadata) want_dir="${e["expected.includedir"]:-}" got_dir="${e["metadata.includedir"]:-}" ;;
        header)
            want_dir="${e["expected.includedir"]:-}" got_dir=''
            [[ -z "${e["header.path"]:-}" ]] || got_dir="${e["header.path"]%/*}"
            ;;
        *)
            want_dir="${e["expected.libdir"]:-}" got_dir=''
            [[ -z "${e["${p}.path"]:-}" ]] || got_dir="${e["${p}.path"]%/*}"
            ;;
        esac
        if [[ -n "${want_dir}" && -n "${got_dir}" && "${got_dir}" != "${want_dir}" ]]; then
            violation+=("${p}: directory ${got_dir} is not ${want_dir}")
        fi
        if [[ -n "${want_ver}" && -n "${e["${p}.version"]:-}" && "${e["${p}.version"]}" != "${want_ver}" ]]; then
            violation+=("${p}: version ${e["${p}.version"]} is not ${ver_label}${want_ver}")
        fi
        if [[ -n "${e["${p}.owner"]+set}" ]]; then
            if [[ -z "${e["${p}.owner"]}" ]]; then
                closed+=("${p}: provenance unavailable (no owner recorded)")
            elif [[ "${e["${p}.owner"]}" == - ]]; then
                violation+=("${p}: no owning package")
            fi
        fi
        if [[ "${e["${p}.rpm.verify"]:-}" == modified || "${e["${p}.pcfile.rpm.verify"]:-}" == modified ||
            "${e["${p}.devsymlink.rpm.verify"]:-}" == modified ]]; then
            violation+=("${p}: RPM-owned file modified")
        fi
    done
    if [[ -n "${e["link.devsymlink.abi"]:-}" && -n "${e["link.devsymlink.expected.abi"]:-}" &&
        "${e["link.devsymlink.abi"]}" != "${e["link.devsymlink.expected.abi"]}" ]]; then
        violation+=("link: development symlink ABI ${e["link.devsymlink.abi"]} is not ${e["link.devsymlink.expected.abi"]}")
    fi
    if [[ -n "${e["expected.jit"]:-}" && -n "${e["runtime.jit"]:-}" && "${e["runtime.jit"]}" != "${e["expected.jit"]}" ]]; then
        violation+=("runtime: jit ${e["runtime.jit"]} is not ${e["expected.jit"]}")
    fi
    if ((${#violation[@]} > 0)); then
        DEP_VERDICT=violation DEP_REASONS=("${violation[@]}" "${closed[@]}")
    elif ((${#closed[@]} > 0)); then
        DEP_VERDICT=fail-closed DEP_REASONS=("${closed[@]}")
    elif ((${#pending[@]} > 0)); then
        DEP_VERDICT=pending DEP_REASONS=("${pending[@]}")
    elif [[ -n "${e["host.shadow"]:-}" ]]; then
        DEP_VERDICT=host-warning DEP_REASONS=("host copy ${e["host.shadow"]} is not used by the candidate")
    else
        DEP_VERDICT=pass
    fi
}

# shellcheck disable=SC2034 # the RPMV_* counts are the outputs
# cpb_rpmv_compare <before> <after>: RPMV_PREEXISTING (in both),
# RPMV_CAUSED (only after: made by the run), RPMV_RESOLVED (only before:
# also a change made by the run).
cpb_rpmv_compare() {
    local -a before after
    mapfile -t before < <(grep -v -E '^(#|$)' "$1" | LC_ALL=C sort -u)
    mapfile -t after < <(grep -v -E '^(#|$)' "$2" | LC_ALL=C sort -u)
    RPMV_PREEXISTING="$(LC_ALL=C comm -12 <(printf '%s\n' "${before[@]}") <(printf '%s\n' "${after[@]}") | grep -c .)" || true
    RPMV_CAUSED="$(LC_ALL=C comm -13 <(printf '%s\n' "${before[@]}") <(printf '%s\n' "${after[@]}") | grep -c .)" || true
    RPMV_RESOLVED="$(LC_ALL=C comm -23 <(printf '%s\n' "${before[@]}") <(printf '%s\n' "${after[@]}") | grep -c .)" || true
}

# --- discovery ----------------------------------------------------------------

CPB_INC_ORDER=() CPB_LINK_ORDER=() CPB_LOADER_DIRS=() CPB_LOADER_FILES=() CPB_INC_EV='' CPB_LINK_EV=''
readonly -a CPB_LOADER_DEFAULT_DIRS=(/lib64 /usr/lib64)

# _cpb_owner <path>: owning package or nothing.
_cpb_owner() {
    if cpb_capture rpm -qf --qf '%{NAME}\n' -- "$1"; then
        printf '%s\n' "${CPB_OUT%%$'\n'*}"
    fi
}

# _cpb_is_protected <package>
_cpb_is_protected() {
    local record
    for record in "${CPB_PROTECTED[@]}"; do
        [[ "${record%%|*}" == "$1" ]] && return 0
    done
    return 1
}

# _cpb_copy_class <path>: "protected vendor dependency (owner)", "host
# contamination (no owning package)" or "other package <owner>".
_cpb_copy_class() {
    local owner
    owner="$(_cpb_owner "$1")"
    if [[ -z "${owner}" ]]; then
        printf 'host contamination: %s has no owning package' "$1"
    elif _cpb_is_protected "${owner}"; then
        printf 'protected vendor dependency: %s (%s)' "$1" "${owner}"
    else
        printf 'unexpected candidate dependency: %s owned by %s' "$1" "${owner}"
    fi
}

_cpb_deps_compiler() {
    local line in=0
    CPB_INC_ORDER=()
    if ! cpb_capture gcc -E -Wp,-v -xc /dev/null; then
        if [[ "${CPB_EV}" == tool-missing ]]; then
            CPB_INC_EV=tool-missing
            cpb_find UNVERIFIED deps.compiler tool-missing 'no C compiler installed: built-in include search order unknown (gcc is a selected build package)'
            return 0
        fi
    fi
    while IFS= read -r line; do
        case "${line}" in
        '#include <...> search starts here:') in=1 ;;
        'End of search list.') in=0 ;;
        *) ((in == 0)) || CPB_INC_ORDER+=("${line#"${line%%[![:space:]]*}"}") ;;
        esac
    done <<<"${CPB_ERR}"
    if ((${#CPB_INC_ORDER[@]} == 0)); then
        CPB_INC_EV=malformed
        cpb_find UNVERIFIED deps.compiler malformed 'compiler include search order not found in gcc -E -Wp,-v output'
        return 0
    fi
    CPB_INC_EV=ok
    cpb_state deps.compiler.include_order "${CPB_INC_ORDER[*]}"
    cpb_find INFO deps.compiler ok "built-in include search order: ${CPB_INC_ORDER[*]}"
}

_cpb_deps_linker() {
    local line dir rest
    local -a dirs=()
    local -A seen=()
    if cpb_capture gcc -print-search-dirs; then
        while IFS= read -r line; do
            [[ "${line}" == libraries:* ]] || continue
            rest="${line#libraries: }"
            rest="${rest#=}"
            IFS=: read -r -a dirs <<<"${rest}"
        done <<<"${CPB_OUT}"
    fi
    if cpb_capture ld --verbose; then
        rest="${CPB_OUT}"
        while [[ "${rest}" =~ SEARCH_DIR\(\"=?([^\"]+)\"\) ]]; do
            dirs+=("${BASH_REMATCH[1]}")
            rest="${rest#*"${BASH_REMATCH[0]}"}"
        done
    fi
    CPB_LINK_ORDER=()
    for dir in "${dirs[@]}"; do
        [[ "${dir}" == / ]] || dir="${dir%/}"
        [[ -n "${dir}" && -z "${seen[${dir}]:-}" ]] || continue
        seen[${dir}]=1
        CPB_LINK_ORDER+=("${dir}")
    done
    if ((${#CPB_LINK_ORDER[@]} == 0)); then
        CPB_LINK_EV=tool-missing
        cpb_find UNVERIFIED deps.linker tool-missing 'no compiler or linker installed: link search order unknown'
        return 0
    fi
    CPB_LINK_EV=ok
    cpb_state deps.linker.search_order "${CPB_LINK_ORDER[*]}"
    cpb_find INFO deps.linker ok "link search order (compiler, then linker defaults): ${CPB_LINK_ORDER[*]}"
}

# _cpb_ldconf_read <absolute host path>: append directories; returns 1 when
# a file or an include directory cannot be read.
_cpb_ldconf_read() {
    local file="$1" mapped line pattern f ok=0
    mapped="$(cpb_host_path "${file}")"
    [[ -e "${mapped}" ]] || return 0
    [[ -r "${mapped}" ]] || return 1
    CPB_LOADER_FILES+=("${file}")
    while IFS= read -r line || [[ -n "${line}" ]]; do
        line="${line%%#*}"
        line="${line#"${line%%[![:space:]]*}"}"
        line="${line%"${line##*[![:space:]]}"}"
        [[ -n "${line}" ]] || continue
        if [[ "${line}" == include[[:space:]]* ]]; then
            pattern="${line#include}"
            pattern="${pattern#"${pattern%%[![:space:]]*}"}"
            [[ "${pattern}" == /* ]] || pattern="${file%/*}/${pattern}"
            local pdir="${pattern%/*}"
            [[ -r "$(cpb_host_path "${pdir}")" && -x "$(cpb_host_path "${pdir}")" ]] || {
                ok=1
                continue
            }
            for f in $(cpb_host_path "${pattern}"); do
                [[ -f "${f}" ]] || continue
                _cpb_ldconf_read "${f#"${CPB_TEST_ROOT}"}" || ok=1
            done
        else
            CPB_LOADER_DIRS+=("${line%/}")
        fi
    done <"${mapped}"
    return "${ok}"
}

_cpb_deps_loader() {
    CPB_LOADER_DIRS=() CPB_LOADER_FILES=()
    if ! _cpb_ldconf_read /etc/ld.so.conf; then # policy-allow: CPB011 read-only discovery of the global linker configuration
        cpb_find UNVERIFIED deps.loader denied 'the global linker configuration cannot be read completely'
    fi
    cpb_state deps.loader.config_dirs "${CPB_LOADER_DIRS[*]:-none}"
    cpb_find INFO deps.loader ok "directories added by the global linker configuration: ${CPB_LOADER_DIRS[*]:-none}; never changed by the builder"
}

# _cpb_shadows <order name> <file> <basename list...>: print "copy before
# file" for every same-named file in a directory earlier than <file>'s
# own directory in the order.
_cpb_shadows() {
    local -n order="$1"
    local file="$2" dir own rel name
    shift 2
    own=''
    for dir in "${order[@]}"; do
        if [[ "${file}" == "${dir}/"* && ${#dir} -gt ${#own} ]]; then own="${dir}"; fi
    done
    [[ -n "${own}" ]] || return 0
    rel="${file#"${own}"/}"
    for dir in "${order[@]}"; do
        [[ "${dir}" == "${own}" ]] && break
        for name in "${rel}" "$@"; do
            [[ -n "${name}" ]] || continue
            if [[ -e "$(cpb_host_path "${dir}/${name}")" ]]; then
                printf '%s before %s\n' "${dir}/${name}" "${file}"
            fi
        done
    done
}

# _cpb_report_shadows <id> <phase note> <found lines>
_cpb_report_shadows() {
    local id="$1" note="$2" found="$3" first class count
    count="$(grep -c . <<<"${found}")"
    first="${found%%$'\n'*}"
    class="$(_cpb_copy_class "${first%% before *}")"
    cpb_find WARN "${id}" present "${class%%:*}: ${count} shadowing file(s) earlier in the search order: $(tr '\n' ';' <<<"${found}" | sed 's/;$//; s/;/; /g'); ${note}"
}

# _cpb_dep_one <runtime> <strategy> <repo> <devel>
_cpb_dep_one() {
    local rt="$1" strategy="$2" repo="$3" devel="$4" f pc mod res found shadows status msg
    local -a files=() pcs=() headers=() devlinks=() rtlibs=()
    local dstate="${CPB_PKG_STATE[${devel}]:-unknown}" rtevr="${CPB_PKG_INSTALLED_EVR[${rt}]:-}"
    cpb_find INFO "deps.${rt}.provider" - "${strategy} from ${repo}: runtime ${rt} (${rtevr:-not installed}), build input ${devel} (${dstate})"
    if [[ "${dstate}" != installed ]]; then
        for f in metadata header link; do
            cpb_find PENDING "deps.${rt}.${f}" pending "${devel} is not installed: discovered after the build phase installs it (P05)"
        done
    else
        cpb_capture rpm -ql -- "${devel}" || true
        mapfile -t files <<<"${CPB_OUT}"
        for f in "${files[@]}"; do
            case "${f}" in
            *.pc) pcs+=("${f}") ;;
            */include/*) headers+=("${f}") ;;
            */lib*/lib*.so) devlinks+=("${f}") ;;
            esac
        done
        # phase 1: metadata
        status=PASS msg=''
        if ((${#pcs[@]} == 0)); then
            cpb_find INFO "deps.${rt}.metadata" - "${devel} ships no pkg-config metadata"
        else
            for pc in "${pcs[@]}"; do
                mod="${pc##*/}"
                mod="${mod%.pc}"
                if ! cpb_capture pkg-config --path "${mod}"; then
                    if [[ "${CPB_EV}" == tool-missing ]]; then
                        status=UNVERIFIED msg='pkg-config is not installed: metadata resolution unknown'
                        break
                    fi
                    status=FAIL msg+="unverified required dependency (D-PCRE-05): pkg-config cannot resolve ${mod} although ${devel} owns ${pc}; "
                    continue
                fi
                res="${CPB_OUT%%$'\n'*}"
                if [[ "${res}" == "${pc}" ]]; then
                    cpb_capture pkg-config --modversion "${mod}" || true
                    cpb_state "deps.${rt}.metadata" "${pc} ${CPB_OUT}"
                    msg+="pkg-config resolves ${mod} to ${pc} (${devel}), version ${CPB_OUT}; "
                else
                    [[ "${status}" == FAIL ]] || status=WARN
                    cpb_state "deps.${rt}.metadata" "${res} (expected ${pc})"
                    msg+="$(_cpb_copy_class "${res}"); the default search resolves ${mod} to it instead of ${pc} (${devel}); the build must not use it (enforced in P05); "
                fi
            done
            msg="${msg%; }"
            case "${status}" in
            UNVERIFIED) cpb_find UNVERIFIED "deps.${rt}.metadata" tool-missing "${msg}" ;;
            FAIL) cpb_find FAIL "deps.${rt}.metadata" insufficient "${msg}" ;;
            WARN) cpb_find WARN "deps.${rt}.metadata" present "${msg}" ;;
            *) cpb_find PASS "deps.${rt}.metadata" ok "${msg}" ;;
            esac
        fi
        # phase 2: compiler header (search order only)
        if [[ "${CPB_INC_EV}" != ok ]]; then
            cpb_find PENDING "deps.${rt}.header" "${CPB_INC_EV:-tool-missing}" 'compiler search order unknown; the actual header selection is verified with compilation (P05)'
        else
            found=''
            for f in "${headers[@]}"; do
                shadows="$(_cpb_shadows CPB_INC_ORDER "${f}")"
                [[ -z "${shadows}" ]] || found+="${shadows}"$'\n'
            done
            found="${found%$'\n'}"
            if [[ -n "${found}" ]]; then
                _cpb_report_shadows "deps.${rt}.header" 'search order alone does not prove which header a build selects; verified with compilation (P05)' "${found}"
            else
                cpb_find PENDING "deps.${rt}.header" pending "no shadowing header earlier in the compiler search order; the actual header selection is verified with compilation (P05)"
            fi
        fi
        # phase 3: link input (search order only)
        if [[ "${CPB_LINK_EV}" != ok ]]; then
            cpb_find PENDING "deps.${rt}.link" "${CPB_LINK_EV:-tool-missing}" 'link search order unknown; the actual link input is verified with the link trace (P05)'
        else
            found=''
            for f in "${devlinks[@]}"; do
                local base="${f##*/}"
                shadows="$(_cpb_shadows CPB_LINK_ORDER "${f}" "${base%.so}.a")"
                [[ -z "${shadows}" ]] || found+="${shadows}"$'\n'
            done
            found="${found%$'\n'}"
            if [[ -n "${found}" ]]; then
                _cpb_report_shadows "deps.${rt}.link" 'search order alone does not prove the link input; verified with the link trace (P05)' "${found}"
            else
                cpb_find PENDING "deps.${rt}.link" pending 'no shadowing library earlier in the link search order; the actual link input is verified with the link trace (P05)'
            fi
        fi
    fi
    # phase 4: runtime (exposure through the global linker configuration)
    if [[ -z "${rtevr}" ]]; then
        cpb_find PENDING "deps.${rt}.runtime" pending "${rt} is not installed; runtime resolution is verified on the staged binary (P06)"
        return 0
    fi
    cpb_capture rpm -ql -- "${rt}" || true
    for f in ${CPB_OUT}; do
        [[ "${f}" == */lib*/lib*.so.* ]] && rtlibs+=("${f}")
    done
    found=''
    local dir copy
    for f in "${rtlibs[@]}"; do
        for dir in "${CPB_LOADER_DIRS[@]}"; do
            [[ "${dir}" != "${f%/*}" ]] || continue
            copy="${dir}/${f##*/}"
            [[ -e "$(cpb_host_path "${copy}")" ]] && found+="$(_cpb_copy_class "${copy}")"$'\n'
        done
    done
    found="$(LC_ALL=C sort -u <<<"${found%$'\n'}")"
    if [[ -n "${found}" ]]; then
        cpb_find WARN "deps.${rt}.runtime" present "$(tr '\n' ';' <<<"${found}" | sed 's/;$//; s/;/; /g'); exposed by the global linker configuration, never changed; the candidate's runtime resolution is verified on the staged binary (P06)"
    else
        cpb_find PENDING "deps.${rt}.runtime" pending 'no copy in the directories of the global linker configuration; the runtime resolution is verified on the staged binary (P06)'
    fi
}

# _cpb_dep_bundled <name>: host copies of a library PHP bundles (PCRE2).
_cpb_dep_bundled() {
    local name="$1" dir f path real owner soname req
    local -a host=() vendor=() transitive=()
    local -A seen=()
    for dir in "${CPB_LOADER_DIRS[@]}" "${CPB_LOADER_DEFAULT_DIRS[@]}"; do
        for f in "$(cpb_host_path "${dir}")"/lib"${name}"-*.so* "$(cpb_host_path "${dir}")"/lib"${name}".so*; do
            [[ -e "${f}" && ! -L "${f}" ]] || continue
            real="$(realpath -e -- "${f}" 2>/dev/null)" || continue
            [[ -z "${seen[${real}]:-}" ]] || continue
            seen[${real}]=1
            path="${f#"${CPB_TEST_ROOT}"}"
            owner="$(_cpb_owner "${path}")"
            if [[ -z "${owner}" ]]; then
                host+=("${path}")
            elif _cpb_is_protected "${owner}"; then
                vendor+=("${path} (${owner})")
            else
                soname="${path##*/}"
                soname="$(sed -E 's/^(.*\.so\.[0-9]+).*/\1/' <<<"${soname}")"
                req=''
                if cpb_capture rpm -q --whatrequires -- "${soname}()(64bit)"; then
                    req="; required by $(tr '\n' ' ' <<<"${CPB_OUT}" | sed 's/ $//')"
                fi
                transitive+=("${path} from ${owner}${req}")
            fi
        done
    done
    ((${#vendor[@]} == 0)) ||
        cpb_find WARN "deps.${name}.host" present "unrelated vendor dependency (protected vendor package, D-PCRE-05): ${vendor[*]}; exposed by the global linker configuration; not a violation by itself; never changed"
    ((${#host[@]} == 0)) ||
        cpb_find WARN "deps.${name}.host" present "host contamination: ${host[*]} with no owning package; not used by PHP's bundled ${name}; never changed"
    ((${#transitive[@]} == 0)) ||
        cpb_find INFO "deps.${name}.transitive" present "legitimate transitive system dependency: ${transitive[*]}"
    cpb_find PENDING "deps.${name}.bundled" pending "PHP's own ${name} is proven bundled with JIT on the staged binary (P06, D-PCRE-01); a ${name} library pulled in by another dependency is never read as PHP using an external ${name}"
}

cpb_deps_discover() {
    local record rt strategy repo devel
    local -a bundled=()
    _cpb_deps_compiler
    _cpb_deps_linker
    _cpb_deps_loader
    for record in "${CPB_RUNTIME[@]}"; do
        IFS='|' read -r rt strategy repo devel _ <<<"${record}"
        _cpb_dep_one "${rt}" "${strategy}" "${repo}" "${devel}"
    done
    cpb_get_array PHP_BUNDLED_LIBRARIES bundled
    for record in "${bundled[@]}"; do
        _cpb_dep_bundled "${record%%|*}"
    done
}
