# Plan rendering: the resolved model as a human-readable, deterministic plan.
# shellcheck shell=bash
#
# Output rules: ASCII only, fixed column widths, no timestamps, no run ids,
# no host-specific paths (profile locations are shown by label), every list
# in profile order or sorted with LC_ALL=C. Builder-wide planning data that
# is not OS- or PHP-specific (state locations, phases, build environment)
# is defined here.

readonly CPB_STATE_DIR=/var/lib/cwp-php-builder

# phase|description|roadmap prompt (architecture section 5)
readonly -a CPB_BUILD_PHASES=(
    'resolve|profiles, version and dependencies (this command)|P03'
    'preflight|OS, architecture, root, lock, repositories, disk|P04'
    'packages|install the selected packages (additive only)|P05'
    'fetch|download into the cache and verify sha256|P05'
    'configure|clean environment, arguments listed above|P05'
    'compile|make with the job count computed at build time|P05'
    'stage_install|make install into the staging root|P06'
    'extensions|phpize builds against the staged PHP|P07-P08'
    'stage_verify|stage tests, see verification phases|P06-P08'
    'render|php.ini, php.d, unit; live pools preserved|P10'
    'candidate|prepare the candidate on the target filesystem|P10'
    'candidate_test|isolated temporary FPM instance, FastCGI checks|P10'
    'artifact|manifest, artifact and configuration identity|P10'
    'cleanup|remove the workspace; keep candidate and artifact|P10'
)

# Activation lifecycle (docs/architecture/standalone-builder.md section 11):
# phase|what it does|roadmap prompt
readonly -a CPB_ACTIVATION_PHASES=(
    'lock_journal|exclusive lock, durable operation journal|P11A'
    'inventory|live installation, service, hashes, ownership|P11A'
    'recheck|live configuration unchanged since the build|P11A'
    'suspend|workers, scheduled jobs, the target'"'"'s Monit check|P11B'
    'drain|graceful worker drain, bounded timeout|P11B'
    'stop|graceful stop of the target FPM service|P11A'
    'swap|directory swap, permissions, SELinux contexts|P11A'
    'start|start the target FPM service|P11A'
    'live_verify|pools, sockets, FastCGI, CLI, panel PHP|P11A'
    'resume|restore workers, jobs, recorded Monit state|P11B'
    'integrate|csf.pignore and Monit only on explicit opt-in|P11C'
    'report|final health checks, report, keep previous tree|P11A'
)

# phase|what it checks
readonly -a CPB_VERIFY_PHASES=(
    'stage_verify|version, NTS, CLI start, PCRE JIT; DT_NEEDED, RPATH and RUNPATH of CLI, FPM and every shared extension, direct and transitive: OpenSSL 3 only (header and runtime major 3, no 1.1, no mixed majors, nothing from a private OpenSSL), cURL SSL backend, PHP PCRE2 proven bundled; a transitive libpcre or libpcre2 of a system library reported with its provider, not rejected; ldd ownership; each extension (P06-P08)'
    'candidate_test|php-fpm -t, php -m and FastCGI requests to an isolated temporary FPM instance (P10)'
    'live_verify|service active, pools, sockets, FastCGI, CLI, mapped OpenSSL of the running FPM master and workers, IMAP over TLS; CWP panel PHP: both panel FPM services not restarted, mapped libraries, hashes and linker configuration unchanged, panel answers (P11A)'
    'verify|post-install suite against the live installation (P11A)'
)

# _cpb_kv <label> <value>: one aligned "label: value" line.
_cpb_kv() {
    printf '  %-21s%s\n' "$1:" "$2"
}

# _cpb_item <id> <text>: one aligned open item line.
_cpb_item() {
    printf '  %-23s %s\n' "$1" "$2"
}

_cpb_plan_status() {
    local blockers="${#CPB_BLOCKERS[@]}" noun=items
    ((blockers == 1)) && noun=item
    printf 'Status\n'
    _cpb_kv plan valid
    if [[ "${CPB_COMPLETE}" == yes ]]; then
        _cpb_kv complete yes
    else
        _cpb_kv complete "no, ${blockers} blocking ${noun} (see \"Blocking items\")"
    fi
    _cpb_kv 'host prerequisites' 'not verified by plan (the check command verifies them, roadmap P04)'
    if [[ "${CPB_COMPLETE}" == yes ]]; then
        _cpb_kv execution-ready 'not determined by plan (requires the check command, roadmap P04)'
    else
        _cpb_kv execution-ready no
    fi
    printf '\n'
}

_cpb_plan_target() {
    local source="$1"
    printf 'Target\n'
    _cpb_kv os "${CPB_TARGET_OS} ($(cpb_get OS_NAME))"
    _cpb_kv architecture "$(cpb_get OS_ARCH)"
    _cpb_kv 'php version' "${CPB_TARGET_VERSION}"
    _cpb_kv 'thread safety' "$(cpb_get PHP_THREAD_SAFETY)"
    printf '\nProfiles\n'
    _cpb_kv 'profile source' "${source}"
    _cpb_kv 'support matrix' "${CPB_LABEL_MATRIX} (entry: ${CPB_TARGET_OS} ${CPB_TARGET_MINOR})"
    _cpb_kv 'os profile' "${CPB_LABEL_OS}"
    _cpb_kv 'php profile' "${CPB_LABEL_PHP}"
    _cpb_kv 'version manifest' "${CPB_LABEL_VERSIONS}"
    _cpb_kv requirements "${CPB_LABEL_REQ}"
    printf '\nSource archive\n'
    _cpb_kv url "${CPB_SOURCE_URL}"
    _cpb_kv sha256 "${CPB_SOURCE_SHA256}"
    _cpb_kv 'verified by plan' 'no (the fetch phase verifies the digest before extraction, roadmap P05)'
    printf '\n'
}

_cpb_plan_installation() {
    local prefix
    prefix="$(cpb_get PHP_PREFIX)"
    printf 'Installation (CWP contract)\n'
    _cpb_kv prefix "${prefix}"
    _cpb_kv 'cli binary' "${prefix}/bin/php"
    _cpb_kv 'fpm binary' "${prefix}/sbin/php-fpm"
    _cpb_kv 'php.ini directory' "$(cpb_get PHP_INI_DIR)"
    _cpb_kv 'ini scan directory' "$(cpb_get PHP_INI_SCAN_DIR)"
    _cpb_kv 'fpm configuration' "$(cpb_get PHP_FPM_CONF)"
    _cpb_kv 'pool directory' "$(cpb_get PHP_FPM_POOL_DIR)"
    _cpb_kv 'user pools' "$(cpb_get PHP_FPM_USERS_DIR) (CWP-owned, never written)"
    _cpb_kv 'socket directory' "$(cpb_get PHP_SOCKET_DIR)"
    _cpb_kv service "$(cpb_get PHP_SERVICE)"
    _cpb_kv 'unit file' "$(cpb_get PHP_UNIT_FILE)"
    _cpb_kv 'target state' 'classified by check (P04) from evidence, never from directory existence alone'
    _cpb_kv 'state classes' 'FRESH_INSTALL CONFIG_ONLY EXISTING_CWP_BUILD EXISTING_CUSTOM_BUILD EXISTING_MANAGED_BUILD PARTIAL_INSTALL INCONSISTENT'
    _cpb_kv ownership 'builder-owned only with a valid builder manifest; never inferred from paths'
    _cpb_kv 'first installation' 'needs no previous runtime, service, socket or rollback directory; rollback restores the original absence'
    _cpb_kv 'directory creation' 'only by an authorized installation phase (P11A), never by plan or check'
    printf '\n'
}

_cpb_plan_repositories() {
    local record id policy text
    printf 'Repositories\n'
    for record in "${CPB_REPOSITORIES[@]}"; do
        IFS='|' read -r id policy text <<<"${record}"
        printf '  %-14s %-13s %s\n' "${id}" "${policy}" "${text}"
    done
    printf '  approved repositories are verified, never enabled, by the builder (Q-03)\n\n'
}

_cpb_plan_packages() {
    local record class name repo rbasis nbasis last='' v1
    local -a observed=()
    local -A state=()
    for record in "${CPB_OBSERVED[@]}"; do
        state[${record%%|*}]="${record#*|}"
    done
    printf 'Build packages\n'
    for record in "${CPB_SEL_PACKAGES[@]}"; do
        IFS='|' read -r class name repo rbasis nbasis _ <<<"${record}"
        if [[ "${class}" != "${last}" ]]; then
            printf '  %s\n' "${class}"
            last="${class}"
        fi
        case "${state[${name}]:-}" in
        present) v1=installed ;;
        absent) v1=absent ;;
        *) v1='not observed' ;;
        esac
        printf '    %-27s %-10s need: %-9s V1: %s\n' "${name}" "${repo}" "${nbasis}" "${v1}"
        [[ "${rbasis}" == observed ]] && observed+=("${name}")
    done
    if ((${#observed[@]} == 0)); then
        printf '  repository assignments: assumed (none observed)\n\n'
    else
        printf '  repository assignments: assumed, except observed for: %s\n\n' "${observed[*]}"
    fi

    printf 'Declared but not needed\n'
    ((${#CPB_OMITTED[@]} > 0)) || printf '  none\n'
    for record in "${CPB_OMITTED[@]}"; do
        printf '  %s: %s\n' "${record%%|*}" "${record#*|}"
    done
    printf '\n'
}

_cpb_plan_observations() {
    local record kind
    local -A groups=()
    for record in "${CPB_OBSERVED[@]}"; do
        kind="${record#*|}"
        groups[${kind}]+="${groups[${kind}]:+ }${record%%|*}"
    done
    printf 'V1 observations\n'
    if ((${#CPB_OBSERVED[@]} == 0)); then
        printf '  none recorded\n\n'
        return
    fi
    printf '  %-26s%s\n' 'source:' "$(cpb_get OS_OBSERVATION_SOURCE)" \
        'installed, needed:' "${groups['present']:-none}" \
        'installed, not needed:' "${groups['present-not-required']:-none}" \
        'absent, needed:' "${groups['absent']:-none}" \
        'absent, not needed:' "${groups['absent-not-required']:-none}"
    printf '  an observation is not a verified prerequisite; the check command re-checks every package\n\n'
}

# Approved dependency assurance decisions (docs/architecture/standalone-builder.md
# section 5.5). Every declared runtime library is checked in four phases.
_cpb_plan_assurance() {
    local record
    local -a names=()
    for record in "${CPB_RUNTIME[@]}"; do names+=("${record%%|*}"); done
    printf 'Dependency assurance (approved: D-PCRE-01 to D-PCRE-05)\n'
    _cpb_kv 'PHP PCRE2' 'bundled, JIT required; external PCRE2 selection rejected; a transitive system PCRE2 is classified separately (D-PCRE-01)'
    _cpb_kv 'host state' 'vendor and system PCRE2, the linker configuration, vendor symlinks, unrelated headers, vendor libraries and the panel PHP are never modified; vendor repair and build hooks never run (D-PCRE-02)'
    _cpb_kv isolation 'sanitized environment plus controlled header, pkg-config, configure, link and runtime resolution; mechanism pending (D-11, P05: verified search paths, provider allowlists or an isolated EL9 build root such as Mock; none mandatory yet) (D-PCRE-03)'
    _cpb_kv 'input integrity' 'rpm -V of every selected build input: headers, pkg-config and CMake metadata, symlinks and library files; pre-existing differences kept apart from builder changes; a contaminated input is rejected or replaced by an independently verified isolated alternative; RPMs are never repaired (F-21)'
    _cpb_kv 'four-phase checks' "${names[*]:-none} (D-PCRE-04)"
    _cpb_kv compatibility 'per dependency: provenance and capabilities, not exact patch equality (D-PCRE-04)'
    _cpb_kv 'finding classes' 'host inconsistency, unrelated vendor dependency, unexpected candidate dependency, unverified required dependency, confirmed candidate incompatibility (D-PCRE-05)'
    _cpb_kv enforcement 'host findings are reported; a candidate is blocked by its own violations or when isolation, provenance or compatibility cannot be established (D-PCRE-05)'
    printf '\n'
}

_cpb_plan_runtime() {
    local record name strategy repo pkg note private=0 pending=0
    local -a bundled=()
    for record in "${CPB_RUNTIME[@]}"; do
        IFS='|' read -r _ strategy _ <<<"${record}"
        [[ "${strategy}" == private ]] && private=$((private + 1))
        [[ "${strategy}" == pending ]] && pending=$((pending + 1))
    done
    printf 'Runtime dependency strategy\n'
    printf '  order:  1 distribution RPM, 2 approved-repository RPM, 3 locally built versioned RPM, 4 isolated private library\n'
    local summary=none
    ((private > 0)) && summary="${private}"
    if ((pending == 1)); then
        summary+=' (1 pending decision)'
    elif ((pending > 1)); then
        summary+=" (${pending} pending decisions)"
    fi
    printf '  private runtime libraries planned: %s\n' "${summary}"
    for record in "${CPB_RUNTIME[@]}"; do
        IFS='|' read -r name strategy repo pkg note <<<"${record}"
        if [[ -n "${note}" ]]; then
            printf '  %-21s %-18s %-10s from %-18s %s\n' "${name}" "${strategy}" "${repo}" "${pkg}" "${note}"
        else
            printf '  %-21s %-18s %-10s from %s\n' "${name}" "${strategy}" "${repo}" "${pkg}"
        fi
    done
    cpb_get_array PHP_BUNDLED_LIBRARIES bundled
    for record in "${bundled[@]}"; do
        _cpb_fields "${CPB_LABEL_PHP}" PHP_BUNDLED_LIBRARIES "${record}" 2 'name|note'
        _cpb_kv 'bundled with PHP' "${_CPB_F[0]} (${_CPB_F[1]})"
    done
    printf '\n'
}

_cpb_plan_locations() {
    local prefix service work="${CPB_STATE_DIR}/work/<run-id>"
    prefix="$(cpb_get PHP_PREFIX)" service="$(cpb_get PHP_SERVICE)"
    printf 'Locations (planned; plan creates nothing)\n'
    _cpb_kv 'builder state' "${CPB_STATE_DIR}"
    _cpb_kv lock "${CPB_STATE_DIR}/lock"
    _cpb_kv 'source cache' "${CPB_STATE_DIR}/cache/${CPB_SOURCE_SHA256}"
    _cpb_kv workspace "${work}"
    _cpb_kv 'build tree' "${work}/build"
    _cpb_kv 'staging root' "${work}/stage"
    _cpb_kv candidate "${prefix%/usr}/usr.new-<build-id>"
    _cpb_kv previous "${prefix%/usr}/usr.prev-<operation-id>"
    _cpb_kv 'failed candidates' "${prefix%/usr}/usr.failed-<operation-id>"
    _cpb_kv 'build artifacts' "${CPB_STATE_DIR}/builds/<build-id>"
    _cpb_kv 'operation journal' "${CPB_STATE_DIR}/journal/<operation-id>"
    _cpb_kv manifests "${CPB_STATE_DIR}/manifests/${service}"
    _cpb_kv backups "${CPB_STATE_DIR}/backups/${service}/<run-id>"
    _cpb_kv logs "${CPB_STATE_DIR}/logs/<run-id>.log"
    _cpb_kv 'workspace choice' 'default above, or an explicitly configured alternative validated by check (P04)'
    _cpb_kv filesystems 'inspected by check (P04) at the nearest existing parent of a missing path, never assumed: mount identity, type, free space and inodes, read-only, noexec, quotas, SELinux, parent ownership and permissions, symlink safety'
    _cpb_kv storage 'peak need computed per filesystem by check (P04), shared mounts counted once'
    _cpb_kv activation 'candidate and previous trees stay on the filesystem of the live prefix; rename only, never a cross-filesystem copy'
    _cpb_kv SELinux 'mode detected by check (P04): Disabled, Permissive or Enforcing; never disabled or weakened; contexts preserved in staging, activation and rollback; Enforcing compatibility untested'
    _cpb_kv 'pre-operation state' 'recorded before every operation; never promoted to last known good'
    _cpb_kv 'last known good' 'a validated, activated build id with its verification evidence; rollback results are verified, incomplete recovery is reported'
    printf '\n'
}

_cpb_plan_build_environment() {
    printf 'Build environment (planned)\n'
    _cpb_kv environment 'env -i with PATH=/usr/bin:/usr/sbin, HOME, LANG=C.UTF-8, TMPDIR=<workspace>/tmp'
    _cpb_kv 'compiler flags' 'CFLAGS=-O2 -g0, LDFLAGS empty (architecture 5.1; reviewed in P05)'
    _cpb_kv 'inherited flags' 'none: compiler, linker and pkg-config variables of the caller are not passed'
    _cpb_kv pkg-config 'PKG_CONFIG_PATH and PKG_CONFIG_LIBDIR unset; system directories only; the /usr/local trees, including a private OpenSSL, are never searched'
    _cpb_kv phpize "<staging root>$(cpb_get PHP_PREFIX)/bin/phpize and php-config of the staged target, by absolute path; never an unqualified or global phpize or php-config"
    _cpb_kv 'dependency phases' 'metadata (pkg-config), compiler header, link input, runtime library; each compared with the expected provider, root and version (P04-P06)'
    _cpb_kv provenance 'canonical paths and package ownership, never file names or SONAMEs alone; pkg-config is not trusted alone; fail closed'
    _cpb_kv 'search paths' 'compiler and linker built-in search paths are discovered, never assumed cleared by env -i; host-wide configuration is never changed'
    _cpb_kv jobs 'computed at build time: max(1, min(nproc, MemAvailable MiB / 1200))'
    printf '\n'
}

_cpb_plan_configure() {
    local i
    printf 'Configure arguments (%d, one array element each, in order)\n' "${#CPB_CONFIGURE[@]}"
    for i in "${!CPB_CONFIGURE[@]}"; do
        printf '%4d  %s\n' "$((i + 1))" "${CPB_CONFIGURE[i]}"
    done
    printf '\n'
}

_cpb_plan_extensions() {
    local record name build req version source pin open shown
    local -a builtin=() bundled=() separate=() optional=()
    for record in "${CPB_EXTENSIONS[@]}"; do
        IFS='|' read -r name build req version source pin open <<<"${record}"
        if [[ "${req}" == optional ]]; then
            optional+=("$(printf '    %-11s %s' "${name}" "${build}")")
            continue
        fi
        case "${build}" in
        builtin) builtin+=("${name}") ;;
        bundled) bundled+=("$(printf '    %-11s %s' "${name}" "${source}")") ;;
        *)
            shown="${pin}"
            [[ "${pin}" == sha256:* ]] && shown="${pin:0:19}"
            [[ "${open}" == - ]] && open='' || open="  open: ${open//,/, }"
            separate+=("$(printf '    %-11s %-5s %-12s %-8s pin: %s%s' "${name}" "${build}" "${req}" "${version}" "${shown}" "${open}")")
            ;;
        esac
    done
    printf 'Extensions\n'
    _cpb_kv 'built in' "$(_cpb_join ', ' "${builtin[@]}")"
    printf '  bundled (%d, enabled by configure):\n' "${#bundled[@]}"
    ((${#bundled[@]} > 0)) || printf '    none\n'
    ((${#bundled[@]} == 0)) || printf '%s\n' "${bundled[@]}"
    printf '  separately compiled:\n'
    ((${#separate[@]} > 0)) || printf '    none\n'
    ((${#separate[@]} == 0)) || printf '%s\n' "${separate[@]}"
    printf '  optional, not selected:\n'
    ((${#optional[@]} > 0)) || printf '    none\n'
    ((${#optional[@]} == 0)) || printf '%s\n' "${optional[@]}"
    printf '\n'
}

# _cpb_contract_list <label> <comma list>: one indented list line, unless "-".
_cpb_contract_list() {
    [[ "$2" == - ]] || printf '    %-20s%s\n' "$1" "${2//,/ }"
}

_cpb_plan_contract() {
    local record id req exts conf pkgs rts basis line
    printf 'Requirements contract\n'
    _cpb_kv contract "${CPB_LABEL_REQ}"
    _cpb_kv status 'declared by the profiles; nothing is verified on a host by plan'
    for record in "${CPB_CAPABILITIES[@]}"; do
        IFS='|' read -r id req exts conf pkgs rts basis <<<"${record}"
        printf '  %-20s %-12s %s\n' "${id}" "${req}" "${basis}"
        _cpb_contract_list extensions: "${exts}"
        _cpb_contract_list configure: "${conf}"
        _cpb_contract_list 'build packages:' "${pkgs}"
        _cpb_contract_list 'runtime libraries:' "${rts}"
    done
    printf '\nIntegration test backends (disposable, harness only; never installed by the builder)\n'
    ((${#CPB_BACKENDS[@]} > 0)) || printf '  none\n'
    for record in "${CPB_BACKENDS[@]}"; do
        IFS='|' read -r id pkgs exts basis <<<"${record}"
        line="$(printf '  %-20s %-20s %-20s %s' "${id}" "${pkgs}" "${exts}" "${basis}")"
        printf '%s\n' "${line%"${line##*[! ]}"}"
    done
    printf '\nProtected vendor packages (never installed, replaced or removed; rpm -V and file hashes before and after, updates detected as drift)\n'
    ((${#CPB_PROTECTED[@]} > 0)) || printf '  none\n'
    for record in "${CPB_PROTECTED[@]}"; do
        IFS='|' read -r id pkgs basis <<<"${record}"
        line="$(printf '  %-20s %-20s %s' "${id}" "${pkgs}" "${basis}")"
        printf '%s\n' "${line%"${line##*[! ]}"}"
    done
    printf '\n'
}

_cpb_plan_phases() {
    local record phase text prompt
    local -i n=0
    printf 'Build phases\n'
    for record in "${CPB_BUILD_PHASES[@]}"; do
        IFS='|' read -r phase text prompt <<<"${record}"
        n+=1
        printf '%4d  %-15s %-50s %s\n' "${n}" "${phase}" "${text}" "${prompt}"
    done
    printf '\nActivation phases (activate <build-id>, journaled, separate from the build)\n'
    n=0
    for record in "${CPB_ACTIVATION_PHASES[@]}"; do
        IFS='|' read -r phase text prompt <<<"${record}"
        n+=1
        printf '%4d  %-15s %-50s %s\n' "${n}" "${phase}" "${text}" "${prompt}"
    done
    printf '\nVerification phases\n'
    for record in "${CPB_VERIFY_PHASES[@]}"; do
        printf '  %-15s %s\n' "${record%%|*}" "${record#*|}"
    done
    printf '\n'
}

_cpb_plan_open_items() {
    local record id status text
    local -a pending=() observation=() confirmed=()
    for record in "${CPB_OPEN_ITEMS[@]}"; do
        IFS='|' read -r id status text <<<"${record}"
        case "${status}" in
        pending) pending+=("${id}|${text}") ;;
        observation) observation+=("${id}|${text}") ;;
        confirmed) confirmed+=("${id}|${text}") ;;
        esac
    done
    printf 'Blocking items\n'
    ((${#CPB_BLOCKERS[@]} > 0)) || printf '  none\n'
    for record in "${CPB_BLOCKERS[@]}"; do
        _cpb_item "${record%%|*}" "${record#*|}"
    done
    printf '\nPending decisions (a documented default applies)\n'
    ((${#pending[@]} > 0)) || printf '  none\n'
    for record in "${pending[@]}"; do
        _cpb_item "${record%%|*}" "${record#*|}"
    done
    printf '\nOutstanding observations\n'
    ((${#observation[@]} > 0)) || printf '  none\n'
    for record in "${observation[@]}"; do
        _cpb_item "${record%%|*}" "${record#*|}"
    done
    printf '\nConfirmed observations\n'
    ((${#confirmed[@]} > 0)) || printf '  none\n'
    for record in "${confirmed[@]}"; do
        _cpb_item "${record%%|*}" "${record#*|}"
    done
}

# cpb_plan_render <profile source description>: print the plan for the
# model that cpb_resolve produced.
cpb_plan_render() {
    printf 'PHP-FPM build plan\n==================\n\n'
    _cpb_plan_status
    _cpb_plan_target "$1"
    _cpb_plan_installation
    _cpb_plan_repositories
    _cpb_plan_packages
    _cpb_plan_observations
    _cpb_plan_runtime
    _cpb_plan_assurance
    _cpb_plan_locations
    _cpb_plan_build_environment
    _cpb_plan_configure
    _cpb_plan_extensions
    _cpb_plan_contract
    _cpb_plan_phases
    _cpb_plan_open_items
}
