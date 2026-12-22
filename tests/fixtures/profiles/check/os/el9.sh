# shellcheck shell=bash
# shellcheck disable=SC2034 # profile data, read by lib/resolve.sh
# Fixture OS profile for the check tests: the basic fixture with every
# blocking item decided, so that a healthy fixture host can pass check.

OS_ID=el9
OS_NAME="Fixture Linux 9"
OS_ARCH=x86_64
OS_LIBDIR=lib64

# id|policy|description
OS_REPOSITORIES=(
    "baseos|distribution|fixture base repository"
    "appstream|distribution|fixture application stream"
    "epel|approved|fixture approved extra repository"
)

# name|class|repo|repo-basis|need-basis|for
OS_PACKAGES=(
    "make|build-tool|baseos|assumed|upstream|build"
    "gcc|build-tool|appstream|assumed|upstream|build"
    "autoconf|build-tool|appstream|assumed|upstream|phpize"
    "openssl-devel|devel-header|appstream|assumed|upstream|opt:--with-openssl"
    "libsodium-devel|devel-header|epel|assumed|upstream|opt:--with-sodium"
    "libtidy-devel|devel-header|appstream|assumed|upstream|opt:--with-tidy"
    "zlib-devel|devel-header|baseos|assumed|upstream|opt:--with-zlib,ext:memcache"
    "libmemcached-devel|ext-dependency|epel|assumed|upstream|ext:memcached"
    "c-client-devel|ext-dependency|epel|assumed|dep-map|ext:imap"
)

# name|strategy|repo|provided-by|note
OS_RUNTIME_LIBRARIES=(
    "openssl-libs|distribution-rpm|baseos|openssl-devel|system OpenSSL"
    "libsodium|approved-repo-rpm|epel|libsodium-devel|"
    "c-client|approved-repo-rpm|epel|c-client-devel|fixture: decided"
)

OS_OBSERVATION_SOURCE="fixture observation, point in time"
OS_OBSERVED_PRESENT=(gcc make automake)
OS_OBSERVED_ABSENT=(autoconf bison)

# package|vendor|note
OS_PROTECTED_PACKAGES=(
    "vendor-libs|fixture-vendor|fixture protected vendor package"
)

# capability|package|executable|note
OS_TEST_BACKENDS=(
    "cache|memcached|memcached|fixture disposable backend"
)

# id|status|text
OS_OPEN_ITEMS=(
    "FX-1|confirmed|fixture: c-client source decided"
    "FX-2|observation|fixture: repositories not observed"
    "FX-4|confirmed|fixture: confirmed observation"
)
