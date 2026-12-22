# Discovery: enabled repositories and the state of every selected package
# (AC-51, dependency-strategy §3.4).
# shellcheck shell=bash
#
# Passive (CR-P04-001): "rpm -q" queries and "rpm -V --noscript" (no
# package verify script runs). dnf is never run, as root or not: EL9 dnf
# opens and creates its log files and takes its log and cache metadata
# locks even in cache-only mode (-C), so no dnf mode is free of side
# effects. Enabled repositories are read from their configuration
# (/etc/yum.repos.d); a dnf.conf that moves the repository directory
# leaves them unverified. The availability of a missing package needs
# repository metadata, so check reports it as required evidence that it
# does not establish (no successful preflight with a missing package); the
# build phase resolves it with dnf under the lock.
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

# _cpb_repo_reposdir: 0 when dnf reads repositories from /etc/yum.repos.d
# only as far as its configuration shows (no reposdir in dnf.conf); sets
# REPOSDIR_DETAIL otherwise.
_cpb_repo_reposdir() {
    local line
    REPOSDIR_DETAIL=''
    if ! cpb_read_file /etc/dnf/dnf.conf; then
        [[ "${CPB_EV}" == absent ]] && return 0
        REPOSDIR_DETAIL="/etc/dnf/dnf.conf cannot be read (${CPB_EV})"
        return 1
    fi
    while IFS= read -r line; do
        line="${line%%#*}"
        line="${line//[[:space:]]/}"
        if [[ "${line,,}" == reposdir=* ]]; then
            REPOSDIR_DETAIL="/etc/dnf/dnf.conf sets reposdir (${line#*=}); only /etc/yum.repos.d is read"
            return 1
        fi
    done <<<"${CPB_OUT}"
}

cpb_packages_repositories() {
    local record id policy source='/etc/yum.repos.d, configuration only' ev=present
    CPB_REPO_ENABLED=()
    if ! _cpb_repo_files; then
        cpb_find UNVERIFIED repositories.config denied '/etc/yum.repos.d cannot be read'
        ev=insufficient
    elif ! _cpb_repo_reposdir; then
        cpb_find UNVERIFIED repositories.config insufficient "${REPOSDIR_DETAIL}: enabled repositories not established"
        ev=insufficient
    fi
    for record in "${CPB_REPOSITORIES[@]}"; do
        IFS='|' read -r id policy _ <<<"${record}"
        if [[ "${CPB_REPO_ENABLED[${id}]:-0}" == 1 ]]; then
            cpb_find PASS "repositories.${id}" "${ev}" "${policy} repository enabled in /etc/yum.repos.d (configuration only; check never runs dnf, so metadata is not inspected)"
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

# _cpb_pkg_report_missing <name> <class> <repo>: one missing package.
# Missing packages have three availability states, kept apart (operator
# decision, P04-A): confirmed available, confirmed unavailable, and
# unverified. Both confirmed states need repository metadata, which check
# does not read (P04-D5, decision Q-15 pending), so check reports
# "unverified" (required evidence, exit 2) and never presents unknown
# availability as unavailability. A private-decision package without an
# approved source is a plan blocker by policy; its message names that
# basis, not repository metadata.
_cpb_pkg_report_missing() {
    local name="$1" class="$2" repo="$3"
    if [[ "${class}" == private-decision ]]; then
        cpb_state "packages.${name}.availability" no-approved-source
        cpb_find FAIL "packages.${name}" absent 'missing, no approved source: private-decision package (plan blocker); repository availability not inspected'
        return 0
    fi
    cpb_state "packages.${name}.availability" unverified
    cpb_find UNVERIFIED "packages.${name}" insufficient "missing, availability unverified: not established from ${repo}, so neither confirmed available nor confirmed unavailable; check never runs dnf (it writes logs and takes locks even cache-only); the build phase resolves it under the lock"
}

cpb_packages_state() {
    local record class name repo line evr arch
    local -a names=() missing=()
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
    _cpb_pkg_runtime_installed
    for name in "${names[@]}"; do
        if [[ -n "${installed[${name}]:-}" ]]; then
            _cpb_pkg_report_installed "${name}" "${installed[${name}]}"
        elif [[ -n "${absent[${name}]:-}" ]]; then
            CPB_PKG_STATE[${name}]=missing
            cpb_state "packages.${name}" missing
            missing+=("${name}")
            _cpb_pkg_report_missing "${name}" "${klass[${name}]}" "${prepo[${name}]}"
        else
            CPB_PKG_STATE[${name}]=unknown
            cpb_find FAIL "packages.${name}" malformed 'rpm returned no recognizable state for this package'
        fi
    done
    if ((${#missing[@]} == 0)); then
        cpb_find INFO packages.install - 'to install: none (installed packages are never reinstalled)'
    else
        cpb_find INFO packages.install - "to install (additive, with signature checks, by the build phase, once their availability is established): ${missing[*]}"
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
    cpb_capture rpm -V --noscript -- "${name}" || true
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
