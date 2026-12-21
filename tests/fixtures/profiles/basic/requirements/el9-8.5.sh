# shellcheck shell=bash
# shellcheck disable=SC2034 # requirements data, read by lib/resolve.sh
#
# Fixture requirements contract for el9 8.5 (tests only).

REQ_OS=el9
REQ_PHP_MINOR=8.5

# capability|requirement|extensions|configure|packages|runtime|basis
REQ_CAPABILITIES=(
    "tls|required|openssl|--with-openssl|openssl-devel|openssl-libs|fixture: TLS requirement"
    "crypto|required|sodium|--with-sodium|libsodium-devel|libsodium|fixture: crypto requirement"
    "cache|required|apcu,memcache|--with-zlib|zlib-devel|-|fixture: cache requirement"
    "mail|conditional|imap|-|c-client-devel|c-client|fixture: conditional on FX-1"
)
