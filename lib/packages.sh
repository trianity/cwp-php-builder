# Discovery: enabled repositories and the state of every selected package
# (AC-51, dependency-strategy §3.4).
# shellcheck shell=bash
#
# Read-only: "rpm -q" and "rpm -V" queries, and dnf only as root, only
# cache-only (-C) and only repolist and repoquery. Repository metadata is
# never refreshed; missing metadata is reported. An unprivileged run never
# runs dnf (it would create a per-user cache) and reads the repository
# configuration instead.
#
# Package states: installed and compatible, installed but incompatible,
# missing but available, missing and unavailable, conflicting versions.
# Compatibility is judged from package metadata (architecture, the
# package's own dependency verification, exact-version requirements), never
# from observed or hard-coded versions. Compatible packages are never
# listed for installation, so a second run with the same state plans
# nothing new.

# CPB_PKG_STATE, CPB_RPMV_OUT and CPB_RPMV_EV are read by lib/integrity.sh.
# shellcheck disable=SC2034
declare -gA CPB_REPO_ENABLED=() CPB_PKG_STATE=() CPB_RPMV_OUT=() CPB_RPMV_EV=()
readonly CPB_RPM_QF='%{NAME}|%{EPOCHNUM}:%{VERSION}-%{RELEASE}|%{ARCH}\n'
readonly CPB_PKG_LINE_RE="^([${CPB_ALNUM}._+-]+)\|([${CPB_DIGIT}]+:[^|[:space:]]+)\|([${CPB_ALNUM}_]+)\$"

# _cpb_repo_files: set CPB_REPO_ENABLED from /etc/yum.repos.d/*.repo
# (enabled defaults to 1). Returns 1 when the directory cannot be read.
_cpb_repo_files() {
    local dir f line section='' value
    dir="$(cpb_host_path /etc/yum.repos.d)"
    [[ -d "${dir}" && -r "${dir}" && -x "${dir}" ]] || return 1
    for f in "${dir}"/*.repo; do
        [[ -f "${f}" && -r "${f}" ]] || continue
        section=''
        while IFS= read -r line || [[ -n "${line}" ]]; do
            line="${line%%#*}"
            line="${line//[[:space:]]/}"
            if [[ "${line}" =~ ^\[([^]]+)\]$ ]]; then
                section="${BASH_REMATCH[1]}"
                CPB_REPO_ENABLED[${section}]=1
            elif [[ -n "${section}" && "${line}" == enabled=* ]]; then
                value="${line#enabled=}"
                case "${value,,}" in
                1 | true | yes) CPB_REPO_ENABLED[${section}]=1 ;;
                *) CPB_REPO_ENABLED[${section}]=0 ;;
                esac
            fi
        done <"${f}"
    done
}

cpb_packages_repositories() {
    local record id policy source ev line
    CPB_REPO_ENABLED=()
    if cpb_is_root; then
        if cpb_capture dnf -C -q --noplugins repolist --enabled; then
            local bad=0
            while IFS= read -r line; do
                [[ -z "${line}" || "${line}" == 'repo id'* ]] && continue
                if [[ "${line}" =~ ^([${CPB_ALNUM}_.:-]{1,128})([[:space:]]|$) ]]; then
                    CPB_REPO_ENABLED[${BASH_REMATCH[1]}]=1
                else
                    bad=$((bad + 1))
                fi
            done <<<"${CPB_OUT}"
            source='dnf, cache-only' ev=present
            ((bad == 0)) || cpb_find WARN repositories.dnf malformed "dnf repolist printed ${bad} unrecognized rows; they were ignored"
        elif [[ "${CPB_EV}" == tool-missing ]]; then
            cpb_find FAIL repositories.dnf tool-missing 'dnf is not available: repositories and package availability cannot be verified'
            _cpb_repo_files || true
            source='/etc/yum.repos.d, configuration only' ev=insufficient
        else
            cpb_find WARN repositories.dnf "${CPB_EV}" "dnf -C repolist failed ($(cpb_obs_detail)); falling back to the repository configuration"
            _cpb_repo_files || true
            source='/etc/yum.repos.d, configuration only' ev=insufficient
        fi
    else
        _cpb_repo_files || cpb_find UNVERIFIED repositories.config denied '/etc/yum.repos.d cannot be read'
        source='/etc/yum.repos.d, configuration only' ev=unprivileged
    fi
    for record in "${CPB_REPOSITORIES[@]}"; do
        IFS='|' read -r id policy _ <<<"${record}"
        if [[ "${CPB_REPO_ENABLED[${id}]:-0}" == 1 ]]; then
            if [[ "${ev}" == unprivileged ]]; then
                cpb_find PASS "repositories.${id}" "${ev}" "${policy} repository enabled in /etc/yum.repos.d (configuration only; metadata not inspected without root)"
            else
                cpb_find PASS "repositories.${id}" "${ev}" "${policy} repository enabled (${source})"
            fi
            cpb_state "repositories.${id}" enabled
        else
            if [[ -n "${CPB_REPO_ENABLED[${id}]+set}" ]]; then
                cpb_find FAIL "repositories.${id}" absent "${policy} repository ${id} is configured but disabled (${source}); the builder never enables repositories (Q-03); as the operator: dnf config-manager --set-enabled ${id}"
            else
                cpb_find FAIL "repositories.${id}" absent "${policy} repository ${id} is not configured (${source}); the builder never enables repositories (Q-03); as the operator: install its repository configuration, then dnf config-manager --set-enabled ${id}"
            fi
            cpb_state "repositories.${id}" 'not enabled'
        fi
    done
}

# _cpb_evr_bare <evr>: drop a zero epoch, so "0:1.0-1" equals "1.0-1".
_cpb_evr_bare() {
    local evr="$1"
    [[ "${evr}" == 0:* ]] && evr="${evr#0:}"
    printf '%s\n' "${evr}"
}

# _cpb_pkg_report_missing <name> <class> <repo> <dnf state>: classify one
# missing package; appends to the caller's to_install.
_cpb_pkg_report_missing() {
    local name="$1" class="$2" repo="$3" dnf_ok="$4" line cname cevr carch crepo
    local -a ok=() elsewhere=()
    if [[ "${class}" == private-decision ]]; then
        cpb_find FAIL "packages.${name}" absent 'missing and unavailable: private-decision package without an approved source (plan blocker)'
        return 0
    fi
    if ! cpb_is_root; then
        cpb_find UNVERIFIED "packages.${name}" unprivileged "missing; availability from ${repo} not verified without root (dnf is never run unprivileged)"
        return 0
    fi
    case "${dnf_ok}" in
    tool-missing)
        cpb_find FAIL "packages.${name}" tool-missing 'missing; availability cannot be verified without dnf'
        return 0
        ;;
    nocache)
        cpb_find FAIL "packages.${name}" insufficient "missing; availability unknown: no cached repository metadata (check never refreshes it; as the operator: dnf makecache, then check again)"
        return 0
        ;;
    esac
    while IFS='|' read -r cname cevr carch crepo; do
        [[ "${cname}" == "${name}" ]] || continue
        [[ "${carch}" == "$(cpb_get OS_ARCH)" || "${carch}" == noarch ]] || continue
        if [[ -n "${CPB_REPO_POLICY[${crepo}]:-}" && "${CPB_REPO_ENABLED[${crepo}]:-0}" == 1 ]]; then
            ok+=("${cevr}|${carch}|${crepo}")
        else
            elsewhere+=("${crepo}")
        fi
    done <<<"${CPB_DNF_AVAILABLE}"
    if ((${#ok[@]} == 0)); then
        local extra=''
        ((${#elsewhere[@]} == 0)) || extra="; available only from ${elsewhere[*]}, which the profile does not list"
        cpb_find FAIL "packages.${name}" absent "missing and unavailable: no enabled profile repository provides it (expected from ${repo})${extra}"
        return 0
    fi
    IFS='|' read -r cevr carch crepo <<<"${ok[0]}"
    if cpb_capture dnf -C -q --noplugins repoquery --available --requires -- "${name}"; then
        local req rname rver
        while IFS= read -r req; do
            [[ "${req}" =~ ^([${CPB_ALNUM}._+-]+)(\([^\)]*\))?[[:space:]]=[[:space:]]([^[:space:]]+)$ ]] || continue
            rname="${BASH_REMATCH[1]}" rver="${BASH_REMATCH[3]}"
            [[ -n "${CPB_PKG_INSTALLED_EVR[${rname}]:-}" ]] || continue
            if [[ "$(_cpb_evr_bare "${CPB_PKG_INSTALLED_EVR[${rname}]}")" != "$(_cpb_evr_bare "${rver}")" ]]; then
                cpb_find FAIL "packages.${name}" incompatible "conflicting versions: ${name} ${cevr} from ${crepo} requires ${req}, but ${rname} $(_cpb_evr_bare "${CPB_PKG_INSTALLED_EVR[${rname}]}") is installed; installed packages are never replaced"
                return 0
            fi
        done <<<"${CPB_OUT}"
    fi
    cpb_find INFO "packages.${name}" absent "missing but available from ${crepo} (${cevr} ${carch}): listed for installation"
    to_install+=("${name}")
}

cpb_packages_state() {
    local record class name repo line evr arch dnf_ok=ok
    local -a names=() to_install=() missing=()
    local -A installed=() absent=() klass=() prepo=()
    declare -gA CPB_PKG_INSTALLED_EVR=()
    # shellcheck disable=SC2034 # read by lib/integrity.sh
    CPB_PKG_STATE=() CPB_RPMV_OUT=() CPB_RPMV_EV=()
    for record in "${CPB_SEL_PACKAGES[@]}"; do
        IFS='|' read -r class name repo _ <<<"${record}"
        names+=("${name}")
        klass[${name}]="${class}" prepo[${name}]="${repo}"
    done
    cpb_capture rpm -q --qf "${CPB_RPM_QF}" -- "${names[@]}" || true
    if [[ "${CPB_EV}" == tool-missing || "${CPB_EV}" == denied || "${CPB_EV}" == timeout ]]; then
        cpb_find FAIL packages.rpm "${CPB_EV}" "the RPM database cannot be queried ($(cpb_obs_detail)): no package state is known"
        return 0
    fi
    while IFS= read -r line; do
        if [[ "${line}" =~ ^package\ ([^[:space:]]+)\ is\ not\ installed$ ]]; then
            absent[${BASH_REMATCH[1]}]=1
        elif [[ "${line}" =~ ${CPB_PKG_LINE_RE} ]]; then
            installed[${BASH_REMATCH[1]}]+="${BASH_REMATCH[2]}|${BASH_REMATCH[3]}"$'\n'
        fi
    done <<<"${CPB_OUT}"
    # installed versions of every package, for the conflict check
    for name in "${!installed[@]}"; do
        CPB_PKG_INSTALLED_EVR[${name}]="$(head -n1 <<<"${installed[${name}]}" | cut -d'|' -f1)"
    done
    if cpb_is_root && ((${#absent[@]} > 0)); then
        if ! cpb_capture dnf -C -q --noplugins repoquery --available --qf '%{name}|%{evr}|%{arch}|%{repoid}' -- "${!absent[@]}"; then
            if [[ "${CPB_EV}" == tool-missing ]]; then dnf_ok=tool-missing; else dnf_ok=nocache; fi
        fi
        CPB_DNF_AVAILABLE="${CPB_OUT}"
    fi
    _cpb_pkg_runtime_installed
    for name in "${names[@]}"; do
        if [[ -n "${installed[${name}]:-}" ]]; then
            _cpb_pkg_report_installed "${name}" "${installed[${name}]}"
        elif [[ -n "${absent[${name}]:-}" ]]; then
            CPB_PKG_STATE[${name}]=missing
            cpb_state "packages.${name}" missing
            missing+=("${name}")
            _cpb_pkg_report_missing "${name}" "${klass[${name}]}" "${prepo[${name}]}" "${dnf_ok}"
        else
            CPB_PKG_STATE[${name}]=unknown
            cpb_find FAIL "packages.${name}" malformed 'rpm returned no recognizable state for this package'
        fi
    done
    if ! cpb_is_root && ((${#missing[@]} > 0)); then
        cpb_find UNVERIFIED packages.install unprivileged "to install: not determined without root (${#missing[@]} selected packages missing)"
    elif ((${#to_install[@]} == 0)); then
        cpb_find INFO packages.install - 'to install: none (installed packages are never reinstalled)'
    else
        cpb_find INFO packages.install - "to install (additive, with signature checks, by the build phase): ${to_install[*]}"
    fi
}

# _cpb_pkg_runtime_installed: installed versions of the runtime packages and
# of anything an available package may require (conflict check).
_cpb_pkg_runtime_installed() {
    local record rt line
    local -a rts=()
    for record in "${CPB_RUNTIME[@]}"; do
        rt="${record%%|*}"
        [[ -n "${CPB_PKG_INSTALLED_EVR[${rt}]:-}" ]] || rts+=("${rt}")
    done
    ((${#rts[@]} > 0)) || return 0
    cpb_capture rpm -q --qf "${CPB_RPM_QF}" -- "${rts[@]}" || true
    while IFS= read -r line; do
        [[ "${line}" =~ ${CPB_PKG_LINE_RE} ]] || continue
        [[ -n "${CPB_PKG_INSTALLED_EVR[${BASH_REMATCH[1]}]:-}" ]] ||
            CPB_PKG_INSTALLED_EVR[${BASH_REMATCH[1]}]="${BASH_REMATCH[2]}"
    done <<<"${CPB_OUT}"
}

# _cpb_pkg_report_installed <name> <"evr|arch" lines>
_cpb_pkg_report_installed() {
    local name="$1" lines="$2" evr arch first='' deps line
    local -a versions=()
    while IFS='|' read -r evr arch; do
        [[ -n "${evr}" ]] || continue
        versions+=("${evr} ${arch}")
        [[ -n "${first}" ]] || first="${evr} ${arch}"
    done <<<"${lines}"
    cpb_state "packages.${name}" "installed ${versions[*]}"
    CPB_PKG_STATE[${name}]=installed
    if ((${#versions[@]} > 1)); then
        CPB_PKG_STATE[${name}]=conflicting
        cpb_find FAIL "packages.${name}" incompatible "conflicting versions installed: ${versions[*]}"
        return 0
    fi
    arch="${first#* }"
    if [[ "${arch}" != "$(cpb_get OS_ARCH)" && "${arch}" != noarch ]]; then
        CPB_PKG_STATE[${name}]=incompatible
        cpb_find FAIL "packages.${name}" incompatible "installed but incompatible: architecture ${arch}, expected $(cpb_get OS_ARCH) or noarch"
        return 0
    fi
    cpb_capture rpm -V -- "${name}" || true
    CPB_RPMV_OUT[${name}]="${CPB_OUT}" CPB_RPMV_EV[${name}]="${CPB_EV}"
    deps=''
    while IFS= read -r line; do
        [[ "${line}" =~ ^[[:space:]]+(.+)\ is\ needed\ by ]] && deps+="${deps:+; }${BASH_REMATCH[1]}"
    done <<<"${CPB_OUT}"
    if [[ -n "${deps}" ]]; then
        CPB_PKG_STATE[${name}]=incompatible
        cpb_find FAIL "packages.${name}" incompatible "installed but incompatible: unsatisfied dependencies: ${deps}"
        return 0
    fi
    cpb_find PASS "packages.${name}" present "installed and compatible (${first}); never reinstalled"
}
