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
# state lines) passes cpb_sanitize first. Keys are matched without regard
# to case anywhere inside a key word (DB_Password, X-Api-Key,
# client_SECRET). Supported forms and what is redacted:
#   key=value  key: value  key = value  key := value  key => value
#   "key": "value"  --key value  --key=value  -key value
#     separators may be surrounded by any blanks (spaces, tabs, line ends);
#   a quoted value ("..." with \" escapes, or '...'): the quoted text,
#     across lines; an unterminated quote: everything to the end of the
#     text;
#   an unquoted value: everything from its first character to the end of
#     its line, so a value of several words (or a command line logged
#     without its quotes) is never partly shown; a value that starts with
#     "-" is a value too;
#   a key and separator at the end of a line with no value: the next
#     line (the value may follow it);
#   Bearer <token>, Basic <token> (8 or more token characters);
#   scheme://user:<password>@host (URL user information);
#   -----BEGIN ... PRIVATE KEY----- blocks, up to their END line.
# Key words: password passwd passphrase secret token api_key apikey api-key
# access_key accesskey access-key private_key privatekey private-key
# credential authorization cookie.
# The stream filter of lib/log.sh keeps an open quoted value or a pending
# value across lines (at most CPB_REDACT_CARRY_LINES lines or
# CPB_REDACT_CARRY_BYTES bytes; beyond that, the rest of the stream is
# withheld, never shown raw).
# Limits: this is pattern matching, not universal detection. A secret
# without a recognizable key word, scheme or PEM header is not found;
# everything after a key word on its line is lost from the output (over-
# redaction is chosen over exposure); words that merely contain a key word
# are redacted too. The best protection is not collecting secrets:
# discovery reads no credential or authentication file and runs every
# program with an empty environment.
readonly CPB_SECRET_WORDS='password|passwd|passphrase|secret|token|api_key|apikey|api-key|access_key|accesskey|access-key|private_key|privatekey|private-key|credential|authorization|cookie'
# a value: double-quoted (with escapes), single-quoted, either one
# unterminated (to the end of the text), or unquoted (to the end of the line)
readonly CPB_SECRET_VALUE_RE="\"([^\"\\\\]|\\\\.)*(\"|\$)|'[^']*('|\$)|[^\"'[:space:]][^"$'\n'"]*"
readonly CPB_SECRET_SEP_RE="[[:space:]]*(:=|=>|[=:])[[:space:]]*"
readonly CPB_SECRET_KEY_HEAD_RE="(^|[^${CPB_ALNUM}_-])([${CPB_ALNUM}_-]*(${CPB_SECRET_WORDS})[${CPB_ALNUM}_-]*)([\"']?)(${CPB_SECRET_SEP_RE})"
readonly CPB_SECRET_OPTION_HEAD_RE="(^|[[:space:]])(--?[${CPB_ALNUM}_-]*(${CPB_SECRET_WORDS})[${CPB_ALNUM}_-]*)([[:space:]]+)"
# the value is group 7 of KEY_RE and group 5 of OPTION_RE
readonly CPB_SECRET_KEY_RE="${CPB_SECRET_KEY_HEAD_RE}(${CPB_SECRET_VALUE_RE})"
readonly CPB_SECRET_OPTION_RE="${CPB_SECRET_OPTION_HEAD_RE}(${CPB_SECRET_VALUE_RE})"
# a text that ends inside a secret value: an open quote, or a key or
# option with its value still to come
readonly CPB_SECRET_OPEN_RE="(${CPB_SECRET_KEY_HEAD_RE}|(^|[[:space:]])--?[${CPB_ALNUM}_-]*(${CPB_SECRET_WORDS})[${CPB_ALNUM}_-]*[[:space:]]*)(\"([^\"\\\\]|\\\\.)*|'[^']*)?\$"
readonly CPB_SECRET_SCHEME_RE="(^|[^${CPB_ALNUM}_-])(bearer|basic)([[:space:]]+)([${CPB_ALNUM}._~+/=-]{8,})"
readonly CPB_SECRET_URL_RE="([${CPB_ALNUM}][${CPB_ALNUM}+.-]*://[^/:@[:space:]]*:)([^/@[:space:]]+)@"
readonly CPB_SECRET_PEM_RE='-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----'
readonly CPB_REDACT_CARRY_LINES=256 CPB_REDACT_CARRY_BYTES=65536

# _cpb_redact_re <variable> <regex> <group> <trailer>: replace group
# <group> of every match of <regex> in <variable> by "<redacted>"; the
# group ends the match except for the literal <trailer>.
_cpb_redact_re() {
    local -n _text="$1"
    local re="$2" group="$3" trailer="$4" rest="${_text}" out='' whole value
    while [[ "${rest}" =~ ${re} ]]; do
        whole="${BASH_REMATCH[0]}" value="${BASH_REMATCH[${group}]}"
        [[ -n "${whole}" ]] || break
        out+="${rest%%"${whole}"*}${whole%"${value}${trailer}"}<redacted>${trailer}"
        rest="${rest#*"${whole}"}"
    done
    _text="${out}${rest}"
}

# cpb_secret_open <text>: true when <text> ends inside a secret value (an
# unterminated quote, or a key or option whose value has not started).
cpb_secret_open() {
    local nocase=0 rc=1
    shopt -q nocasematch && nocase=1
    shopt -s nocasematch
    [[ "$1" =~ ${CPB_SECRET_OPEN_RE} ]] && rc=0
    ((nocase == 1)) || shopt -u nocasematch
    return "${rc}"
}

# cpb_sanitize_to <variable> <text>: <text> as one line, secrets redacted,
# then control characters escaped. Redaction runs on the raw text, so tabs
# and line ends separate keys and values as blanks do.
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
    shopt -q nocasematch && nocase=1
    shopt -s nocasematch
    _cpb_redact_re text "${CPB_SECRET_SCHEME_RE}" 4 ''
    _cpb_redact_re text "${CPB_SECRET_URL_RE}" 2 @
    _cpb_redact_re text "${CPB_SECRET_OPTION_RE}" 5 ''
    _cpb_redact_re text "${CPB_SECRET_KEY_RE}" 7 ''
    ((nocase == 1)) || shopt -u nocasematch
    text="${text//\\/\\\\}"
    text="${text//$'\n'/\\n}"
    text="${text//$'\r'/\\r}"
    text="${text//$'\t'/\\t}"
    text="${text//[[:cntrl:]]/?}"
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
