# Discovery: the CWP environment (architecture §18-§20, §22; AC-53, AC-55).
# shellcheck shell=bash
#
# Read-only throughout: systemd is queried with show and list-units, /proc
# is read, NSS is asked through getent, Monit only with "summary" (as root),
# CSF files are read. Nothing is started, stopped, reloaded, enabled,
# created or removed.
#
# The panel FPM services are identified by their systemd unit names (O-07).
# Their executable, configuration, version and libraries are discovered
# from the running master each time: no directory name, version or library
# file name is assumed (O-20), because a CWP update may change all of them.

readonly -a CPB_PANEL_UNITS=(cwp-phpfpm.service cwpsrv-phpfpm.service)
readonly CPB_CWP_ACCOUNT=cwpsvc
readonly -a CPB_GLOBAL_PHP=(/usr/local/bin/php /usr/bin/php)
readonly CPB_MONIT_TEMPLATE_DIR='/usr/local/cwpsrv/htdocs/resources/conf/monit.d' # policy-allow: CPB002 read-only reference to the vendor template, never written

declare -gA CPB_UNIT=()
CPB_PANEL_EXES=() CPB_PANEL_LIBS=()

# _cpb_cwp_show <unit>: CPB_UNIT from systemctl show (key=value lines).
_cpb_cwp_show() {
    local line
    CPB_UNIT=()
    cpb_capture systemctl show -p Id,LoadState,ActiveState,SubState,MainPID,ExecStart,FragmentPath,Restart,OnFailure,DropInPaths,ActiveEnterTimestamp -- "$1" || return 1
    while IFS= read -r line; do
        # property names only: a line without a valid name is ignored
        [[ "${line}" =~ ^([${CPB_ALNUM}]{1,64})= ]] || continue
        CPB_UNIT["${BASH_REMATCH[1]}"]="${line#*=}"
    done <<<"${CPB_OUT}"
}

# _cpb_cwp_execstart_path: the program of ExecStart ("{ path=X ; ...").
_cpb_cwp_execstart_path() {
    local es="${CPB_UNIT[ExecStart]:-}"
    if [[ "${es}" =~ path=([^[:space:];]+) ]]; then
        printf '%s\n' "${BASH_REMATCH[1]}"
    fi
}

# _cpb_cwp_config <words...>: the FPM configuration from a command line.
_cpb_cwp_config() {
    local next=0 w
    for w in "$@"; do
        if ((next)); then
            printf '%s\n' "${w}"
            return 0
        fi
        case "${w}" in
        --fpm-config | -y) next=1 ;;
        --fpm-config=*) printf '%s\n' "${w#*=}" && return 0 ;;
        esac
    done
    printf '%s\n' 'built-in default of the executable'
}

# _cpb_cwp_panel <unit>: one running panel FPM service.
_cpb_cwp_panel() {
    local unit="$1" id="cwp.panel:$1" pid exe deleted='' config version='' status=PASS ev=ok
    local -a words=() anomalies=()
    if ! _cpb_cwp_show "${unit}"; then
        cpb_find UNVERIFIED "${id}" "${CPB_EV}" "systemctl show failed ($(cpb_obs_detail))"
        return 0
    fi
    pid="${CPB_UNIT[MainPID]:-0}"
    cpb_state "panel.${unit}.restart" "${CPB_UNIT[Restart]:-}"
    cpb_state "panel.${unit}.onfailure" "${CPB_UNIT[OnFailure]:-}"
    cpb_state "panel.${unit}.fragment" "${CPB_UNIT[FragmentPath]:-}"
    [[ -z "${CPB_UNIT[DropInPaths]:-}" ]] || cpb_state "panel.${unit}.dropins" "${CPB_UNIT[DropInPaths]}"
    cpb_state "panel.${unit}.main_pid" "${pid}" volatile
    if [[ "${CPB_UNIT[ActiveState]:-}" != active || ! "${pid}" =~ ^[1-9][${CPB_DIGIT}]*$ ]]; then
        cpb_find WARN "${id}" absent "not running (ActiveState=${CPB_UNIT[ActiveState]:-unknown}, MainPID=${pid}): executable and libraries cannot be read from a master process"
        return 0
    fi
    if [[ ! -d "$(cpb_host_path "/proc/${pid}")" ]]; then
        cpb_find UNVERIFIED "${id}" denied "MainPID ${pid} is not visible in /proc (hidepid or another PID namespace): not treated as absent"
        return 0
    fi
    if ! cpb_capture readlink -- "/proc/${pid}/exe"; then
        cpb_find UNVERIFIED "${id}" denied "the executable of MainPID ${pid} cannot be read (${CPB_EV}): ${CPB_ERR:-no detail}"
        return 0
    fi
    exe="${CPB_OUT%%$'\n'*}"
    if [[ "${exe}" == *' (deleted)' ]]; then
        exe="${exe% (deleted)}" deleted=1
        anomalies+=("the running executable was replaced or removed (deleted)")
    fi
    CPB_PANEL_EXES+=("${exe}")
    if [[ -r "$(cpb_host_path "/proc/${pid}/cmdline")" ]]; then
        mapfile -d '' -t words <"$(cpb_host_path "/proc/${pid}/cmdline")"
    fi
    config="$(_cpb_cwp_config "${words[@]}")"
    cpb_state "panel.${unit}.exe" "${exe}"
    cpb_state "panel.${unit}.config" "${config}"
    if [[ -z "${deleted}" ]] && cpb_capture sha256sum -- "${exe}"; then
        cpb_state "panel.${unit}.exe_sha256" "sha256:${CPB_OUT%% *}"
    fi
    _cpb_cwp_maps "${unit}" "${pid}"
    if [[ -z "${deleted}" ]]; then
        if cpb_trusted_exec "${exe}" -v; then
            [[ "${CPB_OUT}" =~ ^PHP\ ([${CPB_DIGIT}]+\.[${CPB_DIGIT}]+\.[${CPB_DIGIT}]+) ]] && version="PHP ${BASH_REMATCH[1]}"
            [[ -n "${version}" ]] || anomalies+=("unexpected -v output")
        elif [[ "${CPB_EV}" == untrusted ]]; then
            status=UNVERIFIED ev=untrusted version="version not read: ${CPB_TRUST_DETAIL}; not executed"
        else
            status=UNVERIFIED ev="${CPB_EV}" version="version not read (${CPB_EV})"
        fi
    fi
    [[ -z "${version}" || "${version}" != PHP* ]] || cpb_state "panel.${unit}.version" "${version}"
    if ((${#anomalies[@]} > 0)) && [[ "${status}" == PASS ]]; then
        status=WARN ev=incompatible
    fi
    local msg="MainPID ${pid}, exe ${exe}, config ${config}, ${version:-version unknown}, ${MAPS_COUNT} mapped libraries; Restart=${CPB_UNIT[Restart]:-}, OnFailure=${CPB_UNIT[OnFailure]:-none}"
    ((${#anomalies[@]} == 0)) || msg+="; $(printf '%s; ' "${anomalies[@]}")"
    cpb_find "${status}" "${id}" "${ev}" "${msg%; }"
}

# _cpb_cwp_maps <unit> <pid>: shared objects mapped by the master;
# MAPS_COUNT and anomalies for deleted mappings.
_cpb_cwp_maps() {
    local unit="$1" pid="$2" line inode path rest
    local -A seen=()
    MAPS_COUNT=0
    if ! cpb_read_file "/proc/${pid}/maps"; then
        anomalies+=("mapped libraries not readable (${CPB_EV})")
        return 0
    fi
    while IFS= read -r line; do
        read -r _ _ _ _ inode path rest <<<"${line}"
        [[ "${path}" == /*.so* ]] || continue
        if [[ "${rest}" == '(deleted)' ]]; then
            anomalies+=("${path} (deleted) is still mapped")
            continue
        fi
        [[ -z "${seen[${path}]+set}" ]] || continue
        seen[${path}]=1
        MAPS_COUNT=$((MAPS_COUNT + 1))
        CPB_PANEL_LIBS+=("${path}")
        cpb_state "panel.${unit}.map:${path##*/}" "${path} inode ${inode}"
    done <<<"${CPB_OUT}"
}

# _cpb_cwp_services: panel services and any other FPM service.
_cpb_cwp_services() {
    local line unit exe target found=0
    local -A listed=()
    if ! cpb_capture systemctl list-units --type=service --all --plain --no-legend --no-pager; then
        cpb_find UNVERIFIED cwp.services "${CPB_EV}" "service units cannot be listed ($(cpb_obs_detail)): panel and other FPM services unverified"
        return 0
    fi
    while IFS= read -r line; do
        unit="${line%% *}"
        [[ "${unit}" == *.service ]] && listed[${unit}]=1
    done <<<"${CPB_OUT}"
    for unit in "${CPB_PANEL_UNITS[@]}"; do
        [[ -n "${listed[${unit}]+set}" ]] || continue
        found=$((found + 1))
        _cpb_cwp_panel "${unit}"
    done
    if ((found == 0)); then
        cpb_find WARN cwp.panel absent "no CWP panel PHP-FPM service (${CPB_PANEL_UNITS[*]}) is loaded: the panel's protections cannot be verified"
    fi
    target="$(cpb_get PHP_SERVICE).service"
    for unit in "${!listed[@]}"; do
        [[ "${unit,,}" == *fpm* && "${unit}" != "${target}" ]] || continue
        local panel=0 p
        for p in "${CPB_PANEL_UNITS[@]}"; do [[ "${unit}" != "${p}" ]] || panel=1; done
        ((panel == 0)) || continue
        _cpb_cwp_show "${unit}" || continue
        exe="$(_cpb_cwp_execstart_path)"
        cpb_find INFO "cwp.fpm:${unit}" ok "${exe:-unknown executable}, ${CPB_UNIT[ActiveState]:-unknown}; another FPM service: never managed by the builder"
    done
}

# _cpb_cwp_nss <db> <name>: NSS_FIELDS, NSS_EV (ok, absent, malformed or a
# capture outcome) and NSS_DETAIL.
_cpb_cwp_nss() {
    NSS_FIELDS=() NSS_DETAIL=''
    if cpb_capture getent "$1" -- "$2"; then
        IFS=: read -r -a NSS_FIELDS <<<"${CPB_OUT%%$'\n'*}"
        if [[ "${NSS_FIELDS[0]:-}" != "$2" || ! "${NSS_FIELDS[2]:-}" =~ ^[${CPB_DIGIT}]+$ ]] ||
            [[ "$1" == passwd && ! "${NSS_FIELDS[3]:-}" =~ ^[${CPB_DIGIT}]+$ ]]; then
            NSS_EV=malformed NSS_DETAIL='unexpected getent output'
        else
            NSS_EV=ok
        fi
    elif [[ "${CPB_EV}" == failed ]] && ((CPB_RC == 2)); then
        NSS_EV=absent
    else
        NSS_EV="${CPB_EV}" NSS_DETAIL="getent: $(cpb_obs_detail)"
    fi
}

_cpb_cwp_account() {
    local name="${CPB_CWP_ACCOUNT}" id="cwp.account:${CPB_CWP_ACCOUNT}" uid gid
    _cpb_cwp_nss passwd "${name}"
    case "${NSS_EV}" in
    ok) uid="${NSS_FIELDS[2]}" gid="${NSS_FIELDS[3]}" ;;
    absent)
        cpb_find FAIL "${id}" absent "user ${name} is not known to NSS: CWP creates it; the builder never creates it or assumes its numbers"
        return 0
        ;;
    *)
        cpb_find FAIL "${id}" "${NSS_EV}" "user ${name} cannot be resolved through NSS (${NSS_DETAIL})"
        return 0
        ;;
    esac
    _cpb_cwp_nss group "${name}"
    case "${NSS_EV}" in
    ok) ;;
    absent)
        cpb_find FAIL "${id}" absent "group ${name} is not known to NSS: CWP creates it; the builder never creates it or assumes its numbers"
        return 0
        ;;
    *)
        cpb_find FAIL "${id}" "${NSS_EV}" "group ${name} cannot be resolved through NSS (${NSS_DETAIL})"
        return 0
        ;;
    esac
    cpb_state "cwp.${name}.user" "${name} uid ${uid} gid ${gid}"
    cpb_state "cwp.${name}.group" "${name} gid ${NSS_FIELDS[2]}"
    cpb_find PASS "${id}" ok "user ${name} uid ${uid} (primary gid ${gid}), group ${name} gid ${NSS_FIELDS[2]}: resolved through NSS when the pool is written"
}

_cpb_cwp_monit() {
    local svc installed active configured='no' monitored f
    svc="$(cpb_get PHP_SERVICE)"
    if cpb_capture rpm -q --qf "${CPB_RPM_QF}" -- monit; then
        installed="yes ($(cut -d'|' -f2 <<<"${CPB_OUT%%$'\n'*}"))"
    elif [[ "${CPB_EV}" == failed && "${CPB_OUT}" == *'not installed'* ]]; then
        cpb_find INFO cwp.monit absent "not installed: Monit is never installed, enabled or started by the builder"
        _cpb_cwp_monit_template "${svc}"
        return 0
    else
        installed="unverified (${CPB_EV})"
    fi
    if cpb_capture systemctl show -p ActiveState -- monit.service; then
        if [[ "${CPB_OUT}" == *ActiveState=active* ]]; then active=yes; else active=no; fi
    else
        active="unverified (${CPB_EV})"
    fi
    local -a files=()
    for f in "$(cpb_host_path /etc/monitrc)" "$(cpb_host_path /etc/monit.d)"/* "$(cpb_host_path /etc/monit/conf.d)"/*; do
        [[ -f "${f}" ]] && files+=("${f}")
    done
    for f in "${files[@]}"; do
        if [[ ! -r "${f}" ]]; then
            [[ "${configured}" == yes* ]] || configured="unverified (unreadable ${f#"${CPB_TEST_ROOT}"})"
            continue
        fi
        if grep -Eq "^[[:space:]]*check[[:space:]]+process[[:space:]]+${svc}([[:space:]]|\$)" "${f}"; then
            configured="yes (${f#"${CPB_TEST_ROOT}"})"
        fi
    done
    if ! cpb_is_root; then
        monitored='unverified (unprivileged)'
    elif [[ "${active}" != yes ]]; then
        monitored=no
    elif cpb_capture monit summary; then
        if grep -Fq "'${svc}'" <<<"${CPB_OUT}"; then monitored=yes; else monitored=no; fi
    else
        monitored="unverified (${CPB_EV})"
    fi
    cpb_state cwp.monit "installed=${installed} active=${active} configured=${configured} monitored=${monitored}"
    cpb_find INFO cwp.monit "$(cpb_is_root && echo ok || echo unprivileged)" \
        "installed: ${installed}, active: ${active}, configured: ${configured}, monitored: ${monitored}; never enabled, started or reloaded by check"
    _cpb_cwp_monit_template "${svc}"
}

_cpb_cwp_monit_template() {
    local t="${CPB_MONIT_TEMPLATE_DIR}/$1"
    if [[ -f "$(cpb_host_path "${t}")" ]]; then
        cpb_find INFO cwp.monit.template present "${t}: vendor template, reference only; never activated or edited"
    fi
}

_cpb_cwp_csf() {
    local line entry target lfd panel_listed=no dups='' n=0
    local -A count=()
    if [[ ! -d "$(cpb_host_path /etc/csf)" ]]; then
        cpb_find INFO cwp.csf absent "CSF not installed (/etc/csf absent)"
        return 0
    fi
    if ! cpb_read_file /etc/csf/csf.pignore; then
        cpb_find UNVERIFIED cwp.csf "${CPB_EV}" "/etc/csf/csf.pignore cannot be read (${CPB_EV})"
        return 0
    fi
    local -a order=()
    while IFS= read -r line; do
        entry="${line%%#*}"
        entry="${entry//[[:space:]]/}"
        [[ -n "${entry}" ]] || continue
        n=$((n + 1))
        [[ -n "${count[${entry}]+set}" ]] || order+=("${entry}")
        count[${entry}]=$((${count[${entry}]:-0} + 1))
    done <<<"${CPB_OUT}"
    for entry in "${order[@]}"; do
        ((count[${entry}] < 2)) || dups+="${entry} (${count[${entry}]} times), "
    done
    for entry in "${CPB_PANEL_EXES[@]}"; do
        [[ -z "${count["exe:${entry}"]+set}" ]] || panel_listed=yes
    done
    target="$(cpb_get PHP_PREFIX)/sbin/php-fpm"
    if cpb_capture systemctl show -p ActiveState -- lfd.service; then
        lfd="${CPB_OUT#*ActiveState=}" lfd="${lfd%%$'\n'*}"
    else
        lfd="unverified (${CPB_EV})"
    fi
    local msg="csf.pignore: ${n} entries"
    [[ -z "${dups}" ]] || msg+="; duplicate entries: ${dups%, }"
    msg+="; panel executable listed: ${panel_listed}"
    if [[ -n "${count["exe:${target}"]+set}" ]]; then msg+="; target entry exe:${target} present"; else msg+="; no entry for the target exe:${target}"; fi
    msg+="; lfd ${lfd}; entries are never removed, and added only with operator approval"
    cpb_state cwp.csf.pignore "entries=${n} target=$([[ -n "${count["exe:${target}"]+set}" ]] && echo yes || echo no)"
    if [[ -n "${dups}" ]]; then
        cpb_find WARN cwp.csf ok "${msg}"
    else
        cpb_find INFO cwp.csf ok "${msg}"
    fi
}

# _cpb_cwp_resolve <path>: RESOLVED, following symbolic links by their
# text (at most 10).
_cpb_cwp_resolve() {
    local p="$1" i link
    for ((i = 0; i < 10; i++)); do
        [[ -L "$(cpb_host_path "${p}")" ]] || break
        cpb_capture readlink -- "${p}" || return 1
        link="${CPB_OUT%%$'\n'*}"
        [[ "${link}" == /* ]] || link="${p%/*}/${link}"
        p="${link}"
    done
    RESOLVED="${p}"
}

_cpb_cwp_php() {
    local p php
    local -a found=()
    local -A seen=()
    for p in "${CPB_GLOBAL_PHP[@]}"; do
        [[ -e "$(cpb_host_path "${p}")" ]] || continue
        _cpb_cwp_resolve "${p}" || continue
        [[ -z "${seen[${RESOLVED}]+set}" ]] || continue
        seen[${RESOLVED}]=1
        found+=("${RESOLVED}")
    done
    if ((${#found[@]} == 0)); then
        cpb_find INFO cwp.php absent "no global PHP at ${CPB_GLOBAL_PHP[*]}: a first installation is supported"
        return 0
    fi
    for php in "${found[@]}"; do
        _cpb_cwp_php_one "${php}"
    done
}

_cpb_cwp_php_one() {
    local php="$1" id="cwp.php:$1" version='' line scan='' name f in=0
    local -a builtin=() problems=()
    local -A isbuiltin=() loads=()
    if ! cpb_trusted_exec "${php}" -v; then
        cpb_find UNVERIFIED "${id}" "${CPB_EV}" "not executed: ${CPB_TRUST_DETAIL:-${CPB_ERR}}"
        return 0
    fi
    [[ "${CPB_OUT}" =~ ^PHP\ ([${CPB_DIGIT}.]+) ]] && version="PHP ${BASH_REMATCH[1]}"
    if cpb_trusted_exec "${php}" -n -m; then
        while IFS= read -r line; do
            case "${line}" in
            '[PHP Modules]') in=1 ;;
            '' | '[Zend Modules]') in=0 ;;
            *) ((in == 0)) || builtin+=("${line}") ;;
            esac
        done <<<"${CPB_OUT}"
    fi
    for name in "${builtin[@]}"; do isbuiltin[${name,,}]=1; done
    if cpb_trusted_exec "${php}" --ini; then
        line="$(grep -E '^Scan for additional .ini files in:' <<<"${CPB_OUT}" || true)"
        scan="${line#*:}" scan="${scan#"${scan%%[![:space:]]*}"}"
    fi
    local directives=0
    if [[ -n "${scan}" && "${scan}" == /* ]]; then
        for f in "$(cpb_host_path "${scan}")"/*.ini; do
            [[ -f "${f}" && -r "${f}" ]] || continue
            while IFS= read -r line; do
                [[ "${line}" =~ ^[[:space:]]*(zend_)?extension[[:space:]]*=[[:space:]]*\"?([^\";[:space:]]+) ]] || continue
                name="${BASH_REMATCH[2]##*/}" name="${name%.so}"
                [[ -n "${name}" ]] || continue
                directives=$((directives + 1))
                loads[${name,,}]=$((${loads[${name,,}]:-0} + 1))
            done <"${f}"
        done
    fi
    for name in $(printf '%s\n' "${!loads[@]}" | LC_ALL=C sort); do
        [[ -z "${isbuiltin[${name}]+set}" ]] || problems+=("${name} is built in but loaded again")
        ((loads[${name}] < 2)) || problems+=("${name} loaded twice or more (${loads[${name}]} directives)")
    done
    cpb_state "cwp.php.version:${php}" "${version:-unknown}"
    cpb_state "cwp.php.builtin:${php}" "$(printf '%s ' "${builtin[@]}")"
    local msg="${version:-version unknown}, ${#builtin[@]} built-in modules (-n -m), scan directory ${scan:-unknown} with ${directives} extension directives"
    ((${#problems[@]} == 0)) || msg+="; $(printf '%s; ' "${problems[@]}")"
    msg="${msg%; }; the inherited configuration is reported only and never copied"
    if ((${#problems[@]} > 0)); then
        cpb_find WARN "${id}" ok "${msg}"
    else
        cpb_find INFO "${id}" ok "${msg}"
    fi
}

# cpb_cwp_discover: every CWP aspect, read-only.
cpb_cwp_discover() {
    CPB_PANEL_EXES=() CPB_PANEL_LIBS=()
    _cpb_cwp_services
    _cpb_cwp_account
    _cpb_cwp_monit
    _cpb_cwp_csf
    _cpb_cwp_php
}
