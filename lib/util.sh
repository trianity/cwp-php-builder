# Shared helpers: diagnostics and exit codes.
# shellcheck shell=bash

# Exit codes (see build.sh --help and docs/architecture/standalone-builder.md).
# shellcheck disable=SC2034 # used by the files that source this library
readonly CPB_EXIT_OK=0 CPB_EXIT_USAGE=1 CPB_EXIT_PREFLIGHT=2 CPB_EXIT_LOCK=6 \
    CPB_EXIT_RESOLVE=7 CPB_EXIT_PROFILE=8 CPB_EXIT_MANUAL=10

# Trusted program directories. build.sh sets PATH to exactly this list, so
# no program is taken from a directory inherited through the environment.
readonly CPB_TRUSTED_PATH=/usr/sbin:/usr/bin:/sbin:/bin

# Explicit ASCII character lists for regular expressions. Ranges such as
# [0-9] or [a-z] follow the caller's locale in Bash (in hu_HU.UTF-8, [0-9]
# matches U+0668 and [a-z] matches U+00E1), so validation never uses ranges.
readonly CPB_DIGIT='0123456789'
readonly CPB_LOWER='abcdefghijklmnopqrstuvwxyz'
readonly CPB_UPPER='ABCDEFGHIJKLMNOPQRSTUVWXYZ'
readonly CPB_ALNUM="${CPB_UPPER}${CPB_LOWER}${CPB_DIGIT}"

# Redaction (CR-P04-017; architecture §6, AC-35). Every text that leaves
# the process (log lines, the output of commands run under cpb_log_run,
# its replay on failure, error and hint messages, report findings and
# state lines) passes cpb_sanitize first. Supported forms, keys matched
# case-insensitively anywhere inside a key word (DB_Password, X-Api-Key,
# client_SECRET):
#   key=value  key: value  key = value  "key": "value"  key='a b'  key="a b"
#   --key value (a command-line option followed by its value)
#   Bearer <token>, Basic <token> (8 or more token characters)
#   scheme://user:<password>@host (URL user information)
#   -----BEGIN ... PRIVATE KEY----- blocks, up to their END line
# Key words: password passwd passphrase secret token api_key apikey api-key
# access_key accesskey access-key private_key privatekey private-key
# credential authorization cookie.
# Limits: a value is everything up to the next blank (an unquoted value
# with blanks keeps its later words), a secret without a recognizable key
# is not found, and words that contain a key word are redacted too
# (tokenizer=on). The best protection is not collecting secrets: discovery
# reads no credential or authentication file and runs every program with
# an empty environment.
readonly CPB_SECRET_WORDS='password|passwd|passphrase|secret|token|api_key|apikey|api-key|access_key|accesskey|access-key|private_key|privatekey|private-key|credential|authorization|cookie'
readonly CPB_SECRET_KEY_RE="(^|[^${CPB_ALNUM}_-])([${CPB_ALNUM}_-]*(${CPB_SECRET_WORDS})[${CPB_ALNUM}_-]*)([\"']?)([[:space:]]*[=:][[:space:]]*)(\"[^\"]*\"|'[^']*'|[^[:space:]]+)"
readonly CPB_SECRET_OPTION_RE="(^|[[:space:]])(--?[${CPB_ALNUM}_-]*(${CPB_SECRET_WORDS})[${CPB_ALNUM}_-]*)([[:space:]]+)([^[:space:]-][^[:space:]]*)"
readonly CPB_SECRET_SCHEME_RE="(^|[^${CPB_ALNUM}_-])(bearer|basic)([[:space:]]+)([${CPB_ALNUM}._~+/=-]{8,})"
readonly CPB_SECRET_URL_RE="([${CPB_ALNUM}][${CPB_ALNUM}+.-]*://[^/:@[:space:]]*:)([^/@[:space:]]+)@"
readonly CPB_SECRET_PEM_RE='-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----'

# _cpb_redact_re <variable> <regex> <trailer>: replace the last group of
# every match of <regex> in <variable> by "<redacted>"; <trailer> is the
# literal text the regex matches after that group.
_cpb_redact_re() {
    local -n _text="$1"
    local re="$2" trailer="$3" rest="${_text}" out='' whole value
    while [[ "${rest}" =~ ${re} ]]; do
        whole="${BASH_REMATCH[0]}" value="${BASH_REMATCH[${#BASH_REMATCH[@]} - 1]}"
        out+="${rest%%"${whole}"*}${whole%"${value}${trailer}"}<redacted>${trailer}"
        rest="${rest#*"${whole}"}"
    done
    _text="${out}${rest}"
}

# cpb_sanitize_to <variable> <text>: <text> as one line, control characters
# escaped, secrets redacted.
cpb_sanitize_to() {
    local -n _dest="$1"
    local text="$2" nocase=0 head
    # private key blocks first, while their lines are still lines
    while [[ "${text}" =~ ${CPB_SECRET_PEM_RE} ]]; do
        head="${text%%"${BASH_REMATCH[0]}"*}"
        text="${text#*"${BASH_REMATCH[0]}"}"
        if [[ "${text}" =~ -----END\ [A-Z0-9\ ]*PRIVATE\ KEY----- ]]; then
            text="${head}<redacted private key>${text#*"${BASH_REMATCH[0]}"}"
        else
            text="${head}<redacted private key>"
        fi
    done
    text="${text//\\/\\\\}"
    text="${text//$'\n'/\\n}"
    text="${text//$'\r'/\\r}"
    text="${text//$'\t'/\\t}"
    text="${text//[[:cntrl:]]/?}"
    shopt -q nocasematch && nocase=1
    shopt -s nocasematch
    _cpb_redact_re text "${CPB_SECRET_SCHEME_RE}" ''
    _cpb_redact_re text "${CPB_SECRET_URL_RE}" @
    _cpb_redact_re text "${CPB_SECRET_OPTION_RE}" ''
    _cpb_redact_re text "${CPB_SECRET_KEY_RE}" ''
    ((nocase == 1)) || shopt -u nocasematch
    _dest="${text}"
}

# cpb_sanitize <text>: print the sanitized text (no newline).
cpb_sanitize() {
    local clean
    cpb_sanitize_to clean "$1"
    printf '%s' "${clean}"
}

# cpb_err <message...>: print a diagnostic to stderr, sanitized.
cpb_err() {
    local clean
    cpb_sanitize_to clean "$*"
    printf 'build.sh: error: %s\n' "${clean}" >&2
}

# cpb_hint <message...>: print a follow-up hint to stderr, sanitized.
cpb_hint() {
    local clean
    cpb_sanitize_to clean "$*"
    printf 'build.sh: hint: %s\n' "${clean}" >&2
}

# cpb_die <exit-code> <message...>: print a diagnostic and exit.
cpb_die() {
    local code="$1"
    shift
    cpb_err "$@"
    exit "${code}"
}
