# Resolve phase: support matrix, profiles and version manifest to a
# validated build model. Reads data only; executes nothing.
# shellcheck shell=bash
#
# The profile contract is documented in docs/architecture/profiles.md. This
# file holds the generic rules; OS- and PHP-specific decisions are data in
# profiles/os/<id>.sh and profiles/php/<minor>.sh.
#
# Outputs (globals), all in a deterministic order:
#   CPB_TARGET_OS CPB_TARGET_MINOR CPB_TARGET_VERSION
#   CPB_SOURCE_SHA256 CPB_SOURCE_URL
#   CPB_LABEL_MATRIX CPB_LABEL_OS CPB_LABEL_PHP CPB_LABEL_VERSIONS
#   CPB_CONFIGURE            configure arguments, profile order
#   CPB_REPOSITORIES         id|policy|description, profile order
#   CPB_SEL_PACKAGES         class|name|repo|repo-basis|need-basis|for,
#                            sorted by class, then name
#   CPB_OMITTED              name|reason, sorted by name
#   CPB_RUNTIME              runtime-library records whose package is selected
#   CPB_OBSERVED             name|state, observation order
#   CPB_EXTENSIONS           extension records, profile order
#   CPB_CAPABILITIES         requirements contract records, contract order
#   CPB_BACKENDS             capability|package|executable|note, profile order
#   CPB_PROTECTED            package|vendor|note, profile order
#   CPB_OPEN_ITEMS           id|status|text, OS profile first
#   CPB_BLOCKERS             id|text
#   CPB_COMPLETE             yes | no

readonly -a CPB_OS_KEYS=(
    OS_ID:scalar OS_NAME:scalar OS_ARCH:scalar OS_LIBDIR:scalar
    OS_REPOSITORIES:array OS_PACKAGES:array OS_RUNTIME_LIBRARIES:array
    OS_OBSERVATION_SOURCE:scalar OS_OBSERVED_PRESENT:array OS_OBSERVED_ABSENT:array
    OS_TEST_BACKENDS:array OS_PROTECTED_PACKAGES:array OS_OPEN_ITEMS:array
)
# The *_REQUIRED and *_NONEMPTY lists are passed by name to _cpb_require_keys.
# shellcheck disable=SC2034
readonly -a CPB_OS_REQUIRED=(OS_ID OS_NAME OS_ARCH OS_LIBDIR OS_REPOSITORIES OS_PACKAGES)
# shellcheck disable=SC2034
readonly -a CPB_OS_NONEMPTY=(OS_REPOSITORIES OS_PACKAGES)

readonly -a CPB_PHP_KEYS=(
    PHP_MINOR:scalar PHP_SUPPORTED_OS:array PHP_THREAD_SAFETY:scalar
    PHP_SOURCE_URL_PREFIX:scalar PHP_PREFIX:scalar PHP_INI_DIR:scalar
    PHP_INI_SCAN_DIR:scalar PHP_FPM_CONF:scalar PHP_FPM_POOL_DIR:scalar
    PHP_FPM_USERS_DIR:scalar PHP_SOCKET_DIR:scalar PHP_SERVICE:scalar
    PHP_UNIT_FILE:scalar PHP_CONFIGURE_ARGS:array PHP_UNSUPPORTED_OPTIONS:array
    PHP_EXTENSIONS:array PHP_BUNDLED_LIBRARIES:array PHP_OPEN_ITEMS:array
)

# Requirements contract: profiles/requirements/<os>-<minor>.sh, maintained by
# the operator independently of the implementation profiles.
readonly -a CPB_REQ_KEYS=(REQ_OS:scalar REQ_PHP_MINOR:scalar REQ_CAPABILITIES:array)
# shellcheck disable=SC2034
readonly -a CPB_REQ_REQUIRED=(REQ_OS REQ_PHP_MINOR REQ_CAPABILITIES)
# shellcheck disable=SC2034
readonly -a CPB_REQ_NONEMPTY=(REQ_CAPABILITIES)
readonly CPB_CAPABILITY_RE="^[${CPB_LOWER}][${CPB_LOWER}${CPB_DIGIT}-]{0,31}\$"
# shellcheck disable=SC2034
readonly -a CPB_PHP_REQUIRED=(
    PHP_MINOR PHP_SUPPORTED_OS PHP_THREAD_SAFETY PHP_SOURCE_URL_PREFIX PHP_PREFIX
    PHP_INI_DIR PHP_INI_SCAN_DIR PHP_FPM_CONF PHP_FPM_POOL_DIR PHP_FPM_USERS_DIR
    PHP_SOCKET_DIR PHP_SERVICE PHP_UNIT_FILE PHP_CONFIGURE_ARGS PHP_EXTENSIONS
)
# shellcheck disable=SC2034
readonly -a CPB_PHP_NONEMPTY=(PHP_SUPPORTED_OS PHP_CONFIGURE_ARGS PHP_EXTENSIONS)
readonly -a CPB_PHP_PATH_KEYS=(
    PHP_INI_DIR PHP_INI_SCAN_DIR PHP_FPM_CONF PHP_FPM_POOL_DIR PHP_FPM_USERS_DIR PHP_SOCKET_DIR
)

readonly -a CPB_PACKAGE_CLASSES=(build-tool devel-header ext-dependency private-decision)
readonly CPB_NAME_RE="^[${CPB_ALNUM}][${CPB_ALNUM}._+-]{0,99}\$"
readonly CPB_REPO_ID_RE="^[${CPB_LOWER}${CPB_DIGIT}][${CPB_LOWER}${CPB_DIGIT}_.-]{0,63}\$"
readonly CPB_ITEM_ID_RE="^[${CPB_UPPER}]{1,3}-[${CPB_DIGIT}]{1,3}\$"
readonly CPB_EXT_NAME_RE="^[${CPB_LOWER}][${CPB_LOWER}${CPB_DIGIT}_]{0,31}\$"
readonly CPB_OPTION_NAME_RE="^--[${CPB_LOWER}${CPB_DIGIT}][${CPB_LOWER}${CPB_DIGIT}-]*\$"
readonly CPB_PATH_RE="^(/[${CPB_ALNUM}._+-]+)+\$"
readonly CPB_TEXT_RE="^[^|]+\$"

# _cpb_in <word> <item...>: true if <word> is one of the items.
_cpb_in() {
    local word="$1" item
    shift
    for item in "$@"; do
        [[ "${item}" == "${word}" ]] && return 0
    done
    return 1
}

# _cpb_fields <label> <key> <record> <count> <field-names>: split a record on
# "|" into _CPB_F, keeping empty fields, and check the field count.
_cpb_fields() {
    local label="$1" key="$2" record="$3" count="$4" names="$5"
    IFS='|' read -r -a _CPB_F <<<"${record}|."
    unset '_CPB_F[-1]'
    ((${#_CPB_F[@]} == count)) ||
        _cpb_profile_fail "${label}: ${key} record '${record}': expected ${count} fields (${names})"
}

# _cpb_require_keys <label> <required-name> <nonempty-name>
_cpb_require_keys() {
    local label="$1" key
    local -n required="$2" nonempty="$3"
    for key in "${required[@]}"; do
        cpb_has "${key}" || _cpb_profile_fail "${label}: missing required key ${key}"
    done
    for key in "${nonempty[@]}"; do
        ((${CPB_COUNT[${key}]:-0} > 0)) || _cpb_profile_fail "${label}: ${key} must not be empty"
    done
}

# _cpb_profile_file <path> <label>: a file the support matrix refers to.
_cpb_profile_file() {
    local path="$1" label="$2"
    if [[ ! -e "${path}" && ! -L "${path}" ]]; then
        _cpb_profile_fail "invalid profile reference: support-matrix lists '${CPB_TARGET_OS} ${CPB_TARGET_MINOR}' but ${label}: not a regular file"
    fi
}

# _cpb_scan_cwp_locations: no profile value may point into CWP-managed trees.
_cpb_scan_cwp_locations() {
    local key value
    local -a keys=()
    mapfile -t keys < <(printf '%s\n' "${!CPB_KIND[@]}" | LC_ALL=C sort)
    for key in "${keys[@]}"; do
        if [[ "${CPB_KIND[${key}]}" == scalar ]]; then
            value="${CPB_SCALAR[${key}]}"
        else
            value="${CPB_ARRAY[${key}]}"
        fi
        if [[ "${value}" == */usr/local/cwp* ]]; then
            _cpb_profile_fail "${CPB_WHERE[${key}]%:*}: ${key} references a CWP-managed location"
        fi
    done
}

_cpb_validate_os() {
    local label="$1" record id policy name class repo rbasis nbasis tokens token
    local -a items=() list=()
    [[ "$(cpb_get OS_ID)" == "${CPB_TARGET_OS}" ]] ||
        _cpb_profile_fail "${label}: OS_ID '$(cpb_get OS_ID)' does not match the profile name '${CPB_TARGET_OS}'"
    [[ "$(cpb_get OS_NAME)" =~ ^[${CPB_ALNUM}\ ._()+-]{1,64}$ ]] ||
        _cpb_profile_fail "${label}: invalid OS_NAME '$(cpb_get OS_NAME)'"
    [[ "$(cpb_get OS_ARCH)" =~ ^[${CPB_LOWER}${CPB_DIGIT}_]{1,16}$ ]] ||
        _cpb_profile_fail "${label}: invalid OS_ARCH '$(cpb_get OS_ARCH)'"
    _cpb_in "$(cpb_get OS_LIBDIR)" lib lib64 ||
        _cpb_profile_fail "${label}: invalid OS_LIBDIR '$(cpb_get OS_LIBDIR)' (expected lib or lib64)"

    declare -gA CPB_REPO_POLICY=() CPB_PACKAGE_CLASS=()
    CPB_REPOSITORIES=()
    cpb_get_array OS_REPOSITORIES items
    for record in "${items[@]}"; do
        _cpb_fields "${label}" OS_REPOSITORIES "${record}" 3 'id|policy|description'
        id="${_CPB_F[0]}" policy="${_CPB_F[1]}"
        [[ "${id}" =~ ${CPB_REPO_ID_RE} ]] || _cpb_profile_fail "${label}: invalid repository id '${id}'"
        _cpb_in "${policy}" distribution approved ||
            _cpb_profile_fail "${label}: invalid repository policy '${policy}' for ${id} (expected distribution or approved)"
        [[ "${_CPB_F[2]}" =~ ${CPB_TEXT_RE} ]] || _cpb_profile_fail "${label}: repository ${id} needs a description"
        [[ -z "${CPB_REPO_POLICY[${id}]:-}" ]] || _cpb_profile_fail "${label}: duplicate repository ${id}"
        CPB_REPO_POLICY[${id}]="${policy}"
        CPB_REPOSITORIES+=("${record}")
    done

    cpb_get_array OS_PACKAGES items
    for record in "${items[@]}"; do
        _cpb_fields "${label}" OS_PACKAGES "${record}" 6 'name|class|repo|repo-basis|need-basis|for'
        name="${_CPB_F[0]}" class="${_CPB_F[1]}" repo="${_CPB_F[2]}"
        rbasis="${_CPB_F[3]}" nbasis="${_CPB_F[4]}" tokens="${_CPB_F[5]}"
        [[ "${name}" =~ ${CPB_NAME_RE} ]] || _cpb_profile_fail "${label}: invalid package name '${name}'"
        [[ -z "${CPB_PACKAGE_CLASS[${name}]:-}" ]] || _cpb_profile_fail "${label}: duplicate package ${name}"
        _cpb_in "${class}" "${CPB_PACKAGE_CLASSES[@]}" ||
            _cpb_profile_fail "${label}: invalid class '${class}' for package ${name}"
        if [[ "${class}" == private-decision ]]; then
            [[ "${repo}" == - ]] || _cpb_profile_fail "${label}: private-decision package ${name} must not name a repository"
        elif [[ "${repo}" == - ]]; then
            _cpb_profile_fail "${label}: package ${name} needs a repository (only private-decision packages may use -)"
        else
            [[ -n "${CPB_REPO_POLICY[${repo}]:-}" ]] ||
                _cpb_profile_fail "${label}: package ${name} references undeclared repository '${repo}'"
        fi
        _cpb_in "${rbasis}" observed assumed ||
            _cpb_profile_fail "${label}: invalid repo basis '${rbasis}' for package ${name}"
        _cpb_in "${nbasis}" upstream builder dep-map assumed ||
            _cpb_profile_fail "${label}: invalid need basis '${nbasis}' for package ${name}"
        IFS=',' read -r -a list <<<"${tokens}"
        ((${#list[@]} > 0)) || _cpb_profile_fail "${label}: package ${name} needs at least one for token"
        for token in "${list[@]}"; do
            if ! _cpb_in "${token}" build fetch phpize core &&
                ! [[ "${token}" == opt:* && "${token#opt:}" =~ ${CPB_OPTION_NAME_RE} ]] &&
                ! [[ "${token}" == ext:* && "${token#ext:}" =~ ${CPB_EXT_NAME_RE} ]]; then
                _cpb_profile_fail "${label}: invalid for token '${token}' for package ${name}"
            fi
        done
        CPB_PACKAGE_CLASS[${name}]="${class}"
    done

    _cpb_validate_runtime "${label}"
    _cpb_validate_observations "${label}"
}

_cpb_validate_runtime() {
    local label="$1" record name strategy repo pkg
    local -a items=()
    local -A seen=()
    cpb_get_array OS_RUNTIME_LIBRARIES items
    for record in "${items[@]}"; do
        _cpb_fields "${label}" OS_RUNTIME_LIBRARIES "${record}" 5 'name|strategy|repo|provided-by|note'
        name="${_CPB_F[0]}" strategy="${_CPB_F[1]}" repo="${_CPB_F[2]}" pkg="${_CPB_F[3]}"
        [[ "${name}" =~ ${CPB_NAME_RE} ]] || _cpb_profile_fail "${label}: invalid runtime library name '${name}'"
        [[ -z "${seen[${name}]:-}" ]] || _cpb_profile_fail "${label}: duplicate runtime library ${name}"
        seen[${name}]=1
        _cpb_in "${strategy}" distribution-rpm approved-repo-rpm local-rpm private pending ||
            _cpb_profile_fail "${label}: invalid runtime strategy '${strategy}' for ${name}"
        case "${strategy}" in
        distribution-rpm)
            [[ "${CPB_REPO_POLICY[${repo}]:-}" == distribution ]] ||
                _cpb_profile_fail "${label}: runtime library ${name}: strategy ${strategy} needs a distribution repository"
            ;;
        approved-repo-rpm)
            [[ "${CPB_REPO_POLICY[${repo}]:-}" == approved ]] ||
                _cpb_profile_fail "${label}: runtime library ${name}: strategy ${strategy} needs an approved repository"
            ;;
        *)
            [[ "${repo}" == - ]] ||
                _cpb_profile_fail "${label}: runtime library ${name}: strategy ${strategy} must not name a repository"
            ;;
        esac
        [[ -n "${CPB_PACKAGE_CLASS[${pkg}]:-}" ]] ||
            _cpb_profile_fail "${label}: runtime library ${name} references undeclared package '${pkg}'"
    done
}

_cpb_validate_observations() {
    local label="$1" name kind
    local -a items=()
    local -A seen=()
    for kind in PRESENT ABSENT; do
        cpb_get_array "OS_OBSERVED_${kind}" items
        for name in "${items[@]}"; do
            [[ "${name}" =~ ${CPB_NAME_RE} ]] || _cpb_profile_fail "${label}: invalid observed package name '${name}'"
            if [[ "${seen[${name}]:-}" == "${kind}" ]]; then
                _cpb_profile_fail "${label}: duplicate observed package ${name}"
            elif [[ -n "${seen[${name}]:-}" ]]; then
                _cpb_profile_fail "${label}: conflicting declarations: ${name} is observed both present and absent"
            fi
            seen[${name}]="${kind}"
        done
    done
    if ((${#seen[@]} > 0)) && [[ -z "$(cpb_get OS_OBSERVATION_SOURCE)" ]]; then
        _cpb_profile_fail "${label}: OS_OBSERVATION_SOURCE is required when observations are listed"
    fi
}

# _cpb_read_open_items <label> <key>: append to CPB_OPEN_ITEMS.
_cpb_read_open_items() {
    local label="$1" key="$2" record id status
    local -a items=()
    cpb_get_array "${key}" items
    for record in "${items[@]}"; do
        _cpb_fields "${label}" "${key}" "${record}" 3 'id|status|text'
        id="${_CPB_F[0]}" status="${_CPB_F[1]}"
        [[ "${id}" =~ ${CPB_ITEM_ID_RE} ]] || _cpb_profile_fail "${label}: invalid open item id '${id}'"
        _cpb_in "${status}" blocking pending observation confirmed ||
            _cpb_profile_fail "${label}: invalid open item status '${status}' for ${id}"
        [[ "${_CPB_F[2]}" =~ ${CPB_TEXT_RE} ]] || _cpb_profile_fail "${label}: open item ${id} needs a text"
        [[ -z "${CPB_ITEM_STATUS[${id}]:-}" ]] || _cpb_profile_fail "${label}: duplicate open item ${id}"
        CPB_ITEM_STATUS[${id}]="${status}"
        CPB_OPEN_ITEMS+=("${record}")
    done
}

_cpb_validate_php() {
    local label="$1" minor="${CPB_TARGET_MINOR}" digits key value prefix service record name
    local -a items=()
    local -A seen=()
    [[ "$(cpb_get PHP_MINOR)" == "${minor}" ]] ||
        _cpb_profile_fail "${label}: PHP_MINOR '$(cpb_get PHP_MINOR)' does not match the profile name '${minor}'"
    [[ "$(cpb_get PHP_THREAD_SAFETY)" == nts ]] ||
        _cpb_profile_fail "${label}: invalid PHP_THREAD_SAFETY '$(cpb_get PHP_THREAD_SAFETY)' (supported: nts)"

    cpb_get_array PHP_SUPPORTED_OS items
    for value in "${items[@]}"; do
        [[ "${value}" =~ ${CPB_OS_ID_RE} ]] || _cpb_profile_fail "${label}: invalid OS id '${value}' in PHP_SUPPORTED_OS"
        [[ -z "${seen[${value}]:-}" ]] || _cpb_profile_fail "${label}: duplicate OS id ${value} in PHP_SUPPORTED_OS"
        seen[${value}]=1
    done
    [[ -n "${seen[${CPB_TARGET_OS}]:-}" ]] ||
        _cpb_profile_fail "conflicting declarations: support-matrix lists '${CPB_TARGET_OS} ${minor}' but PHP_SUPPORTED_OS in ${label} does not include ${CPB_TARGET_OS}"

    # CWP contract: /opt/alt/php-fpm<MAJOR><MINOR>/usr and php-fpm<MAJOR><MINOR>.
    digits="${minor%.*}${minor#*.}"
    prefix="/opt/alt/php-fpm${digits}/usr" service="php-fpm${digits}"
    [[ "$(cpb_get PHP_PREFIX)" == "${prefix}" ]] || _cpb_profile_fail "${label}: PHP_PREFIX must be ${prefix}"
    [[ "$(cpb_get PHP_SERVICE)" == "${service}" ]] || _cpb_profile_fail "${label}: PHP_SERVICE must be ${service}"
    [[ "$(cpb_get PHP_UNIT_FILE)" == "/usr/lib/systemd/system/${service}.service" ]] ||
        _cpb_profile_fail "${label}: PHP_UNIT_FILE must be /usr/lib/systemd/system/${service}.service"
    for key in "${CPB_PHP_PATH_KEYS[@]}"; do
        value="$(cpb_get "${key}")"
        if ! [[ "${value}" =~ ${CPB_PATH_RE} && "${value}" == "${prefix}"/* &&
            "${value}/" != *'/./'* && "${value}/" != *'/../'* ]]; then
            _cpb_profile_fail "${label}: ${key} must be a normalized absolute path inside PHP_PREFIX: '${value}'"
        fi
    done
    value="$(cpb_get PHP_SOURCE_URL_PREFIX)"
    if [[ "${value}" != */ ]] || ! cpb_https_url_ok "${value}x"; then
        _cpb_profile_fail "${label}: PHP_SOURCE_URL_PREFIX must be an https:// URL ending with /: '${value}'"
    fi

    declare -gA CPB_UNSUPPORTED_REASON=()
    cpb_get_array PHP_UNSUPPORTED_OPTIONS items
    for record in "${items[@]}"; do
        _cpb_fields "${label}" PHP_UNSUPPORTED_OPTIONS "${record}" 2 'option|reason'
        name="${_CPB_F[0]}"
        [[ "${name}" =~ ${CPB_OPTION_NAME_RE} ]] || _cpb_profile_fail "${label}: invalid unsupported option '${name}'"
        [[ "${_CPB_F[1]}" =~ ${CPB_TEXT_RE} ]] || _cpb_profile_fail "${label}: unsupported option ${name} needs a reason"
        [[ -z "${CPB_UNSUPPORTED_REASON[${name}]:-}" ]] || _cpb_profile_fail "${label}: duplicate unsupported option ${name}"
        CPB_UNSUPPORTED_REASON[${name}]="${_CPB_F[1]}"
    done

    cpb_get_array PHP_CONFIGURE_ARGS CPB_CONFIGURE
    cpb_configure_validate "${label}" "$(cpb_get PHP_THREAD_SAFETY)" "${minor}" \
        "--prefix=${prefix}" \
        "--with-config-file-path=$(cpb_get PHP_INI_DIR)" \
        "--with-config-file-scan-dir=$(cpb_get PHP_INI_SCAN_DIR)" \
        "--with-libdir=$(cpb_get OS_LIBDIR)" \
        --enable-fpm \
        -- "${CPB_CONFIGURE[@]}"
}

_cpb_validate_extensions() {
    local label="$1" record name build req version source pin open id arg
    local -a items=() refs=()
    local -A options=()
    declare -gA CPB_EXT_SELECTED=() CPB_EXT_REQUIREMENT=()
    CPB_EXTENSIONS=()
    for arg in "${CPB_CONFIGURE[@]}"; do
        options[${arg%%=*}]=1
    done
    cpb_get_array PHP_EXTENSIONS items
    for record in "${items[@]}"; do
        _cpb_fields "${label}" PHP_EXTENSIONS "${record}" 7 'name|build|requirement|version|source|pin|open'
        name="${_CPB_F[0]}" build="${_CPB_F[1]}" req="${_CPB_F[2]}" version="${_CPB_F[3]}"
        source="${_CPB_F[4]}" pin="${_CPB_F[5]}" open="${_CPB_F[6]}"
        [[ "${name}" =~ ${CPB_EXT_NAME_RE} ]] || _cpb_profile_fail "${label}: invalid extension name '${name}'"
        [[ -z "${CPB_EXT_SELECTED[${name}]:-}" ]] || _cpb_profile_fail "${label}: duplicate extension ${name}"
        _cpb_in "${build}" builtin bundled pecl git || _cpb_profile_fail "${label}: extension ${name}: invalid build '${build}'"
        _cpb_in "${req}" required conditional optional ||
            _cpb_profile_fail "${label}: extension ${name}: invalid requirement '${req}'"

        if [[ "${open}" != - ]]; then
            IFS=',' read -r -a refs <<<"${open}"
            for id in "${refs[@]}"; do
                [[ -n "${CPB_ITEM_STATUS[${id}]:-}" ]] ||
                    _cpb_profile_fail "${label}: extension ${name} references undeclared open item ${id}"
            done
        elif [[ "${req}" == conditional ]]; then
            _cpb_profile_fail "${label}: conditional extension ${name} needs an open item that states its condition"
        fi

        case "${build}" in
        builtin)
            [[ "${version}|${source}|${pin}" == '-|-|-' ]] ||
                _cpb_profile_fail "${label}: extension ${name}: builtin extensions take no version, source or pin"
            ;;
        bundled)
            [[ "${version}|${pin}" == '-|-' && "${source}" =~ ${CPB_OPTION_NAME_RE} ]] ||
                _cpb_profile_fail "${label}: extension ${name}: a bundled extension names its configure option as source"
            [[ -n "${options[${source}]:-}" ]] ||
                _cpb_profile_fail "${label}: bundled extension ${name} needs configure option ${source}"
            ;;
        pecl | git)
            if [[ "${req}" != optional || "${version}|${source}|${pin}" != '-|-|-' ]]; then
                _cpb_validate_ext_source "${label}" "${name}" "${build}" "${version}" "${source}" "${pin}"
            fi
            ;;
        esac
        CPB_EXT_REQUIREMENT[${name}]="${req}"
        CPB_EXT_SELECTED[${name}]=no
        [[ "${req}" == optional ]] || CPB_EXT_SELECTED[${name}]=yes
        CPB_EXTENSIONS+=("${record}")
    done
}

# _cpb_validate_ext_source <label> <name> <build> <version> <source> <pin>
_cpb_validate_ext_source() {
    local label="$1" name="$2" build="$3" version="$4" source="$5" pin="$6" base
    [[ "${version}" =~ ^[${CPB_DIGIT}][${CPB_ALNUM}.]{0,31}$ ]] ||
        _cpb_profile_fail "${label}: extension ${name}: invalid version '${version}'"
    base="${source##*/}"
    if ! cpb_https_url_ok "${source}" ||
        { [[ "${build}" == pecl ]] && [[ "${base}" != *"-${version}.tgz" ]]; } ||
        { [[ "${build}" == git ]] && ! [[ "${base}" =~ ^[${CPB_DIGIT}abcdef]{40}\.tar\.gz$ ]]; }; then
        _cpb_profile_fail "${label}: extension ${name}: invalid source '${source}' (pecl: https URL of <name>-<version>.tgz; git: https URL of <40-hex commit>.tar.gz)"
    fi
    local hex="${pin#sha256:}"
    if [[ "${pin}" != pending ]]; then
        if ! [[ "${pin}" == sha256:* && "${hex}" =~ ${CPB_SHA256_RE} && -n "${hex//${hex:0:1}/}" ]]; then
            _cpb_profile_fail "${label}: extension ${name}: invalid pin '${pin}' (expected pending or sha256:<64 hex digits>)"
        fi
    fi
}

# _cpb_select_packages: choose the packages the resolved build needs.
_cpb_select_packages() {
    local record name class token reason why phpize=no
    local -a items=() tokens=() lines=()
    local -A options=()
    for record in "${CPB_EXTENSIONS[@]}"; do
        IFS='|' read -r name class _ <<<"${record}"
        if [[ "${CPB_EXT_SELECTED[${name}]}" == yes ]] && _cpb_in "${class}" pecl git; then
            phpize=yes
        fi
    done
    for token in "${CPB_CONFIGURE[@]}"; do
        options[${token%%=*}]=1
    done

    CPB_SEL_PACKAGES=() CPB_OMITTED=()
    declare -gA CPB_PACKAGE_SELECTED=()
    cpb_get_array OS_PACKAGES items
    for record in "${items[@]}"; do
        IFS='|' read -r name class _ _ _ token <<<"${record}"
        IFS=',' read -r -a tokens <<<"${token}"
        reason='' why=''
        for token in "${tokens[@]}"; do
            case "${token}" in
            build | fetch | core) reason=selected ;;
            phpize)
                if [[ "${phpize}" == yes ]]; then reason=selected; else why="${why:-no separately compiled extension is selected}"; fi
                ;;
            opt:*)
                if [[ -n "${options[${token#opt:}]:-}" ]]; then reason=selected; else why="${why:-configure option ${token#opt:} is not used}"; fi
                ;;
            ext:*)
                case "${CPB_EXT_SELECTED[${token#ext:}]:-}" in
                yes) reason=selected ;;
                no) why="${why:-extension ${token#ext:} is optional and not selected}" ;;
                *) why="${why:-extension ${token#ext:} is not declared by the PHP profile}" ;;
                esac
                ;;
            esac
        done
        if [[ "${reason}" == selected ]]; then
            CPB_PACKAGE_SELECTED[${name}]=1
            local i
            for i in "${!CPB_PACKAGE_CLASSES[@]}"; do
                [[ "${CPB_PACKAGE_CLASSES[i]}" == "${class}" ]] && break
            done
            lines+=("${i}|${name}|${record}")
        else
            CPB_OMITTED+=("${name}|${why}")
        fi
    done
    if ((${#lines[@]} > 0)); then
        local repo rbasis nbasis
        mapfile -t lines < <(printf '%s\n' "${lines[@]}" | LC_ALL=C sort -t'|' -k1,1n -k2,2)
        for record in "${lines[@]}"; do
            IFS='|' read -r _ _ name class repo rbasis nbasis token <<<"${record}"
            CPB_SEL_PACKAGES+=("${class}|${name}|${repo}|${rbasis}|${nbasis}|${token}")
        done
    fi
    if ((${#CPB_OMITTED[@]} > 0)); then
        mapfile -t CPB_OMITTED < <(printf '%s\n' "${CPB_OMITTED[@]}" | LC_ALL=C sort -t'|' -k1,1)
    fi
}

_cpb_select_runtime_and_observations() {
    local record name kind
    local -a items=()
    local -A needed_runtime=()
    CPB_RUNTIME=() CPB_OBSERVED=()
    cpb_get_array OS_RUNTIME_LIBRARIES items
    for record in "${items[@]}"; do
        IFS='|' read -r _ _ _ name _ <<<"${record}"
        if [[ -n "${CPB_PACKAGE_SELECTED[${name}]:-}" ]]; then
            CPB_RUNTIME+=("${record}")
            needed_runtime[${record%%|*}]=1
        fi
    done
    # An observed name is needed if it is a selected build package or the
    # runtime library of one.
    for kind in present absent; do
        cpb_get_array "OS_OBSERVED_${kind^^}" items
        for name in "${items[@]}"; do
            if [[ -n "${CPB_PACKAGE_SELECTED[${name}]:-}" || -n "${needed_runtime[${name}]:-}" ]]; then
                CPB_OBSERVED+=("${name}|${kind}")
            else
                CPB_OBSERVED+=("${name}|${kind}-not-required")
            fi
        done
    done
}

_cpb_collect_blockers() {
    local record id status text name class version pin
    CPB_BLOCKERS=()
    for record in "${CPB_OPEN_ITEMS[@]}"; do
        IFS='|' read -r id status text <<<"${record}"
        [[ "${status}" == blocking ]] && CPB_BLOCKERS+=("${id}|${text}")
    done
    for record in "${CPB_SEL_PACKAGES[@]}"; do
        IFS='|' read -r class name _ <<<"${record}"
        [[ "${class}" == private-decision ]] &&
            CPB_BLOCKERS+=("package:${name}|private-decision package has no approved source")
    done
    for record in "${CPB_EXTENSIONS[@]}"; do
        IFS='|' read -r name class _ version _ pin _ <<<"${record}"
        if [[ "${CPB_EXT_SELECTED[${name}]}" == yes && "${pin}" == pending ]]; then
            CPB_BLOCKERS+=("pin:${name}|source pin missing for ${name} ${version}")
        fi
    done
    CPB_COMPLETE=yes
    ((${#CPB_BLOCKERS[@]} == 0)) || CPB_COMPLETE=no
}

# _cpb_list_items <label> <capability> <kind> <regex> <list>: split a
# comma-separated contract list ("-" for none) into _CPB_LIST and check
# every item against <regex>.
_cpb_list_items() {
    local label="$1" id="$2" kind="$3" re="$4" csv="$5" item
    _CPB_LIST=()
    [[ "${csv}" == - ]] && return 0
    IFS=',' read -r -a _CPB_LIST <<<"${csv}"
    ((${#_CPB_LIST[@]} > 0)) || _cpb_profile_fail "${label}: capability ${id}: empty ${kind} list"
    for item in "${_CPB_LIST[@]}"; do
        [[ "${item}" =~ ${re} ]] || _cpb_profile_fail "${label}: capability ${id}: invalid ${kind} '${item}'"
    done
}

# _cpb_validate_contract <label>: the requirements contract is valid, and
# the implementation profiles satisfy it: every capability's extensions are
# declared with a sufficient requirement, its configure arguments are listed,
# its build packages are declared and selected, and its runtime libraries
# are declared and selected. Generic: no extension or package name is known
# to this function.
_cpb_validate_contract() {
    local label="$1" record id req exts conf pkgs rts basis item have
    local php="${CPB_LABEL_PHP}" os="${CPB_LABEL_OS}"
    local -a items=()
    local -A seen=() arg_listed=() pkg_declared=() pkg_selected=() rt_declared=() rt_selected=()
    [[ "$(cpb_get REQ_OS)" == "${CPB_TARGET_OS}" ]] ||
        _cpb_profile_fail "${label}: REQ_OS '$(cpb_get REQ_OS)' does not match the target ${CPB_TARGET_OS}"
    [[ "$(cpb_get REQ_PHP_MINOR)" == "${CPB_TARGET_MINOR}" ]] ||
        _cpb_profile_fail "${label}: REQ_PHP_MINOR '$(cpb_get REQ_PHP_MINOR)' does not match the target ${CPB_TARGET_MINOR}"

    for item in "${CPB_CONFIGURE[@]}"; do arg_listed[${item}]=1; done
    cpb_get_array OS_PACKAGES items
    for record in "${items[@]}"; do pkg_declared[${record%%|*}]=1; done
    for record in "${CPB_SEL_PACKAGES[@]}"; do
        IFS='|' read -r _ item _ <<<"${record}"
        pkg_selected[${item}]=1
    done
    items=()
    cpb_has OS_RUNTIME_LIBRARIES && cpb_get_array OS_RUNTIME_LIBRARIES items
    for record in "${items[@]}"; do rt_declared[${record%%|*}]=1; done
    for record in "${CPB_RUNTIME[@]}"; do rt_selected[${record%%|*}]=1; done

    CPB_CAPABILITIES=()
    cpb_get_array REQ_CAPABILITIES items
    for record in "${items[@]}"; do
        _cpb_fields "${label}" REQ_CAPABILITIES "${record}" 7 \
            'capability|requirement|extensions|configure|packages|runtime|basis'
        id="${_CPB_F[0]}" req="${_CPB_F[1]}" exts="${_CPB_F[2]}" conf="${_CPB_F[3]}"
        pkgs="${_CPB_F[4]}" rts="${_CPB_F[5]}" basis="${_CPB_F[6]}"
        [[ "${id}" =~ ${CPB_CAPABILITY_RE} ]] || _cpb_profile_fail "${label}: invalid capability name '${id}'"
        _cpb_in "${req}" required conditional ||
            _cpb_profile_fail "${label}: invalid requirement '${req}' for capability ${id}"
        [[ "${basis}" =~ ${CPB_TEXT_RE} ]] || _cpb_profile_fail "${label}: capability ${id} needs a basis"
        [[ -z "${seen[${id}]:-}" ]] || _cpb_profile_fail "${label}: duplicate capability ${id}"
        seen[${id}]=1
        [[ "${exts}|${conf}|${pkgs}|${rts}" != '-|-|-|-' ]] ||
            _cpb_profile_fail "${label}: capability ${id} declares nothing"

        _cpb_list_items "${label}" "${id}" 'extension name' "${CPB_EXT_NAME_RE}" "${exts}"
        for item in "${_CPB_LIST[@]}"; do
            have="${CPB_EXT_REQUIREMENT[${item}]:-}"
            [[ -n "${have}" ]] ||
                _cpb_profile_fail "${label}: capability ${id} requires extension ${item}, which ${php} does not declare"
            if [[ "${req}" == required && "${have}" != required ]]; then
                _cpb_profile_fail "${label}: capability ${id} requires extension ${item} as required, not ${have}"
            elif [[ "${req}" == conditional && "${have}" == optional ]]; then
                _cpb_profile_fail "${label}: capability ${id} requires extension ${item} as required or conditional, not optional"
            fi
        done
        _cpb_list_items "${label}" "${id}" 'configure argument' "${CPB_CONFIGURE_ARG_RE}" "${conf}"
        for item in "${_CPB_LIST[@]}"; do
            [[ -n "${arg_listed[${item}]:-}" ]] ||
                _cpb_profile_fail "${label}: capability ${id} requires configure argument ${item}, which ${php} does not list"
        done
        _cpb_list_items "${label}" "${id}" 'package name' "${CPB_NAME_RE}" "${pkgs}"
        for item in "${_CPB_LIST[@]}"; do
            [[ -n "${pkg_declared[${item}]:-}" ]] ||
                _cpb_profile_fail "${label}: capability ${id} requires package ${item}, which ${os} does not declare"
            [[ -n "${pkg_selected[${item}]:-}" ]] ||
                _cpb_profile_fail "${label}: capability ${id} requires package ${item}, which ${os} declares but does not select"
        done
        _cpb_list_items "${label}" "${id}" 'runtime library name' "${CPB_NAME_RE}" "${rts}"
        for item in "${_CPB_LIST[@]}"; do
            [[ -n "${rt_declared[${item}]:-}" ]] ||
                _cpb_profile_fail "${label}: capability ${id} requires runtime library ${item}, which ${os} does not declare"
            [[ -n "${rt_selected[${item}]:-}" ]] ||
                _cpb_profile_fail "${label}: capability ${id} requires runtime library ${item}, which ${os} declares but does not select"
        done
        CPB_CAPABILITIES+=("${record}")
    done
}

# _cpb_validate_backends <label>: OS_TEST_BACKENDS names, per contract
# capability, the disposable backend that the integration harness starts
# (package and executable). The builder never installs or starts them.
_cpb_validate_backends() {
    local label="$1" record cap pkg exe
    local -a items=()
    local -A caps=() seen=()
    CPB_BACKENDS=()
    for record in "${CPB_CAPABILITIES[@]}"; do caps[${record%%|*}]=1; done
    cpb_has OS_TEST_BACKENDS || return 0
    cpb_get_array OS_TEST_BACKENDS items
    for record in "${items[@]}"; do
        _cpb_fields "${label}" OS_TEST_BACKENDS "${record}" 4 'capability|package|executable|note'
        cap="${_CPB_F[0]}" pkg="${_CPB_F[1]}" exe="${_CPB_F[2]}"
        [[ -n "${caps[${cap}]:-}" ]] ||
            _cpb_profile_fail "${label}: test backend for ${cap}, which is not a capability of ${CPB_LABEL_REQ}"
        [[ "${pkg}" =~ ${CPB_NAME_RE} ]] || _cpb_profile_fail "${label}: test backend for ${cap}: invalid package '${pkg}'"
        [[ "${exe}" =~ ${CPB_NAME_RE} ]] || _cpb_profile_fail "${label}: test backend for ${cap}: invalid executable '${exe}'"
        [[ -z "${seen[${cap}]:-}" ]] || _cpb_profile_fail "${label}: duplicate test backend for ${cap}"
        seen[${cap}]=1
        CPB_BACKENDS+=("${record}")
    done
}

# _cpb_validate_protected <label>: OS_PROTECTED_PACKAGES names vendor
# packages that the builder must never install, replace, remove or link
# against; P04 and P11A verify them with rpm -V and file hashes. A protected
# package can therefore not also be a build package or a runtime library.
_cpb_validate_protected() {
    local label="$1" record name vendor key
    local -a items=()
    local -A declared=() seen=()
    CPB_PROTECTED=()
    cpb_has OS_PROTECTED_PACKAGES || return 0
    for key in OS_PACKAGES OS_RUNTIME_LIBRARIES; do
        cpb_has "${key}" || continue
        cpb_get_array "${key}" items
        for record in "${items[@]}"; do declared[${record%%|*}]="${key}"; done
    done
    cpb_get_array OS_PROTECTED_PACKAGES items
    for record in "${items[@]}"; do
        _cpb_fields "${label}" OS_PROTECTED_PACKAGES "${record}" 3 'package|vendor|note'
        name="${_CPB_F[0]}" vendor="${_CPB_F[1]}"
        [[ "${name}" =~ ${CPB_NAME_RE} ]] || _cpb_profile_fail "${label}: protected package: invalid name '${name}'"
        [[ -n "${vendor}" ]] || _cpb_profile_fail "${label}: protected package ${name} needs a vendor"
        [[ "${vendor}" =~ ${CPB_NAME_RE} ]] ||
            _cpb_profile_fail "${label}: protected package ${name}: invalid vendor '${vendor}'"
        [[ -z "${declared[${name}]:-}" ]] ||
            _cpb_profile_fail "${label}: protected package ${name} is also declared in ${declared[${name}]}"
        [[ -z "${seen[${name}]:-}" ]] || _cpb_profile_fail "${label}: duplicate protected package ${name}"
        seen[${name}]=1
        CPB_PROTECTED+=("${record}")
    done
}

# cpb_resolve <profile-root> <label-root> <version> <os-id or empty>
# <label-root> replaces <profile-root> in diagnostics and output, so that no
# host-specific path appears in the plan.
cpb_resolve() {
    local root="$1" lroot="$2" version="$3" os="$4" url
    CPB_TARGET_VERSION="${version}"
    CPB_TARGET_MINOR="$(cpb_version_minor "${version}")" ||
        cpb_die "${CPB_EXIT_USAGE}" "malformed version '${version}'"

    CPB_LABEL_MATRIX="${lroot}/support-matrix"
    cpb_matrix_read "${root}/support-matrix" "${CPB_LABEL_MATRIX}"
    cpb_matrix_select "${CPB_TARGET_MINOR}" "${os}"

    # Both path components were validated by cpb_matrix_read/select.
    CPB_LABEL_OS="${lroot}/os/${CPB_TARGET_OS}.sh"
    CPB_LABEL_PHP="${lroot}/php/${CPB_TARGET_MINOR}.sh"
    CPB_LABEL_VERSIONS="${lroot}/php/${CPB_TARGET_MINOR}.versions"
    CPB_LABEL_REQ="${lroot}/requirements/${CPB_TARGET_OS}-${CPB_TARGET_MINOR}.sh"
    local os_file="${root}/os/${CPB_TARGET_OS}.sh"
    local php_file="${root}/php/${CPB_TARGET_MINOR}.sh"
    local versions_file="${root}/php/${CPB_TARGET_MINOR}.versions"
    _cpb_profile_file "${os_file}" "${CPB_LABEL_OS}"
    _cpb_profile_file "${php_file}" "${CPB_LABEL_PHP}"
    _cpb_profile_file "${versions_file}" "${CPB_LABEL_VERSIONS}"
    local req_file="${root}/requirements/${CPB_TARGET_OS}-${CPB_TARGET_MINOR}.sh"
    _cpb_profile_file "${req_file}" "${CPB_LABEL_REQ}"

    cpb_profile_reset
    cpb_profile_read "${os_file}" "${CPB_LABEL_OS}" "${CPB_OS_KEYS[@]}"
    cpb_profile_read "${php_file}" "${CPB_LABEL_PHP}" "${CPB_PHP_KEYS[@]}"
    cpb_profile_read "${req_file}" "${CPB_LABEL_REQ}" "${CPB_REQ_KEYS[@]}"
    _cpb_require_keys "${CPB_LABEL_OS}" CPB_OS_REQUIRED CPB_OS_NONEMPTY
    _cpb_require_keys "${CPB_LABEL_PHP}" CPB_PHP_REQUIRED CPB_PHP_NONEMPTY
    _cpb_require_keys "${CPB_LABEL_REQ}" CPB_REQ_REQUIRED CPB_REQ_NONEMPTY
    _cpb_scan_cwp_locations

    declare -gA CPB_ITEM_STATUS=()
    CPB_OPEN_ITEMS=()
    _cpb_validate_os "${CPB_LABEL_OS}"
    _cpb_read_open_items "${CPB_LABEL_OS}" OS_OPEN_ITEMS
    _cpb_read_open_items "${CPB_LABEL_PHP}" PHP_OPEN_ITEMS
    _cpb_validate_php "${CPB_LABEL_PHP}"
    _cpb_validate_extensions "${CPB_LABEL_PHP}"

    cpb_manifest_read "${versions_file}" "${CPB_LABEL_VERSIONS}" "${CPB_TARGET_MINOR}"
    local listed
    for listed in "${CPB_VERSIONS[@]}"; do
        url="${CPB_VERSION_URL[${listed}]}"
        [[ "${url}" == "$(cpb_get PHP_SOURCE_URL_PREFIX)"* ]] ||
            _cpb_profile_fail "${CPB_LABEL_VERSIONS}: conflicting declarations: source URL of ${listed} is not below PHP_SOURCE_URL_PREFIX"
    done
    cpb_manifest_find "${CPB_TARGET_VERSION}"

    _cpb_select_packages
    _cpb_select_runtime_and_observations
    _cpb_validate_contract "${CPB_LABEL_REQ}"
    _cpb_validate_backends "${CPB_LABEL_OS}"
    _cpb_validate_protected "${CPB_LABEL_OS}"
    _cpb_collect_blockers
}

# cpb_resolve_dump: the resolved model as plain lines, for tests.
cpb_resolve_dump() {
    local record name class repo build req version source pin open state
    printf 'target os=%s arch=%s php=%s minor=%s\n' \
        "${CPB_TARGET_OS}" "$(cpb_get OS_ARCH)" "${CPB_TARGET_VERSION}" "${CPB_TARGET_MINOR}"
    printf 'source sha256=%s url=%s\n' "${CPB_SOURCE_SHA256}" "${CPB_SOURCE_URL}"
    printf 'profile os=%s php=%s versions=%s\n' "${CPB_LABEL_OS}" "${CPB_LABEL_PHP}" "${CPB_LABEL_VERSIONS}"
    printf 'configure %s\n' "${CPB_CONFIGURE[@]}"
    for record in "${CPB_SEL_PACKAGES[@]}"; do
        IFS='|' read -r class name repo _ <<<"${record}"
        printf 'package %s %s %s\n' "${class}" "${name}" "${repo}"
    done
    for record in "${CPB_OMITTED[@]}"; do
        printf 'omitted %s: %s\n' "${record%%|*}" "${record#*|}"
    done
    for record in "${CPB_RUNTIME[@]}"; do
        IFS='|' read -r name state repo class _ <<<"${record}"
        printf 'runtime %s %s %s %s\n' "${name}" "${state}" "${repo}" "${class}"
    done
    for record in "${CPB_OBSERVED[@]}"; do
        printf 'observed %s %s\n' "${record%%|*}" "${record#*|}"
    done
    for record in "${CPB_EXTENSIONS[@]}"; do
        IFS='|' read -r name build req version source pin open <<<"${record}"
        case "${build}" in
        builtin) printf 'extension %s %s %s\n' "${name}" "${build}" "${req}" ;;
        bundled) printf 'extension %s %s %s %s\n' "${name}" "${build}" "${req}" "${source}" ;;
        *)
            if [[ "${req}" == optional ]]; then
                printf 'extension %s %s %s not-selected\n' "${name}" "${build}" "${req}"
            else
                state=pinned
                [[ "${pin}" == pending ]] && state=pending
                [[ "${open}" == - ]] && open='' || open=" ${open}"
                printf 'extension %s %s %s %s %s%s\n' "${name}" "${build}" "${req}" "${version}" "${state}" "${open}"
            fi
            ;;
        esac
    done
    for record in "${CPB_CAPABILITIES[@]}"; do
        IFS='|' read -r name req source version pin state open <<<"${record}"
        printf 'capability %s %s ext=%s configure=%s packages=%s runtime=%s\n' \
            "${name}" "${req}" "${source}" "${version}" "${pin}" "${state}"
    done
    for record in "${CPB_BACKENDS[@]}"; do
        IFS='|' read -r name source version _ <<<"${record}"
        printf 'backend %s %s %s\n' "${name}" "${source}" "${version}"
    done
    for record in "${CPB_PROTECTED[@]}"; do
        IFS='|' read -r name source _ <<<"${record}"
        printf 'protected %s %s\n' "${name}" "${source}"
    done
    for record in "${CPB_BLOCKERS[@]}"; do
        printf 'blocker %s %s\n' "${record%%|*}" "${record#*|}"
    done
    printf 'complete %s\n' "${CPB_COMPLETE}"
}
