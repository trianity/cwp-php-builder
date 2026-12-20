#!/bin/bash
set -euo pipefail

# Build the maintained IMAP fork for CWP PHP-FPM 8.5.
# Usage: sudo bash imap-setup.sh
# Rebuild after replacing PHP: sudo env FORCE_REBUILD=1 bash imap-setup.sh

PHPFPM="/opt/alt/php-fpm85"
PHPBIN="${PHPFPM}/usr/bin/php"
PHPCONFIG="${PHPFPM}/usr/bin/php-config"
PHPIZE="${PHPFPM}/usr/bin/phpize"
PHPINIDIR="${PHPFPM}/usr/php/php.d"
SERVICE="php-fpm85"

IMAP_VERSION="1.1.2"
IMAP_COMMIT="99fd6f14f725b1c6e03cab7a53a7ea5dcf754a30"
IMAP_SOURCE_URL="https://github.com/SirLouen/pecl-mail-imap/archive/${IMAP_COMMIT}.tar.gz"
FORCE_REBUILD="${FORCE_REBUILD:-0}"
BUILD_DIR=""

cleanup() {
    if [ -n "${BUILD_DIR}" ]; then
        rm -rf -- "${BUILD_DIR}"
    fi
}
trap cleanup EXIT
trap 'echo "ERROR: IMAP setup failed at line ${LINENO}." >&2' ERR

if [ "${EUID}" -ne 0 ]; then
    echo "ERROR: Run this script as root." >&2
    exit 1
fi

case "${FORCE_REBUILD}" in
    0|1) ;;
    *) echo "ERROR: FORCE_REBUILD must be 0 or 1." >&2; exit 1 ;;
esac

echo ""
echo "===== PHP-FPM 8.5 IMAP ${IMAP_VERSION} setup ====="

echo "Installing IMAP build dependencies..."
dnf -y install uw-imap-devel krb5-devel openssl-devel \
    pkgconf make gcc autoconf curl tar gzip

if [ ! -x "${PHPBIN}" ] || [ ! -x "${PHPCONFIG}" ] || [ ! -x "${PHPIZE}" ]; then
    echo "PHP-FPM 8.5 build tools are not available yet."
    echo "Dependencies are installed; rerun after PHP-FPM 8.5 is installed."
    exit 0
fi

PHP_SERIES="$("${PHPBIN}" -r 'echo PHP_MAJOR_VERSION, ".", PHP_MINOR_VERSION;')"
if [ "${PHP_SERIES}" != "8.5" ]; then
    echo "ERROR: Expected PHP 8.5, found ${PHP_SERIES}." >&2
    exit 1
fi

CURRENT_IMAP_VERSION="$("${PHPBIN}" -r '
    if (extension_loaded("imap")) {
        echo phpversion("imap");
    }
')"

if [ "${CURRENT_IMAP_VERSION}" = "${IMAP_VERSION}" ] && [ "${FORCE_REBUILD}" != "1" ]; then
    echo "IMAP ${IMAP_VERSION} is already loaded for PHP-FPM 8.5."
    echo "Use FORCE_REBUILD=1 to rebuild it against the current PHP installation."
    exit 0
fi

echo "Installed IMAP version: ${CURRENT_IMAP_VERSION:-not loaded}"
echo "Target IMAP version: ${IMAP_VERSION}"

mkdir -p /usr/local/src
BUILD_DIR="$(mktemp -d /usr/local/src/php85-imap.XXXXXXXX)"

echo "Downloading IMAP ${IMAP_VERSION} (${IMAP_COMMIT})..."
curl --fail --location --show-error --retry 3 \
    "${IMAP_SOURCE_URL}" -o "${BUILD_DIR}/imap.tar.gz"

mkdir "${BUILD_DIR}/source"
tar -xzf "${BUILD_DIR}/imap.tar.gz" \
    --strip-components=1 -C "${BUILD_DIR}/source"
cd "${BUILD_DIR}/source"

echo "Running phpize..."
"${PHPIZE}"

echo "Configuring IMAP extension..."
./configure \
    --with-php-config="${PHPCONFIG}" \
    --with-libdir=lib64 \
    --with-imap=/usr \
    --with-imap-ssl \
    --with-kerberos

echo "Building IMAP extension..."
make -j"$(nproc)"

# Validate the newly built module before replacing the installed extension.
# -n ignores php.ini and scanned INI files, avoiding the already loaded IMAP.
echo "Checking the newly built module..."
"${PHPBIN}" -n -d "extension=${PWD}/modules/imap.so" -r '
    if (!extension_loaded("imap") || phpversion("imap") !== $argv[1]) {
        fwrite(STDERR, "ERROR: Built IMAP module failed the version/load check.\n");
        exit(1);
    }
' "${IMAP_VERSION}"

echo "Installing IMAP extension..."
make install

PHPEXTDIR="$("${PHPCONFIG}" --extension-dir)"
if [ ! -f "${PHPEXTDIR}/imap.so" ]; then
    echo "ERROR: imap.so was not installed to ${PHPEXTDIR}." >&2
    exit 1
fi

mkdir -p "${PHPINIDIR}"
printf '%s\n' 'extension=imap.so' > "${PHPINIDIR}/imap.ini"

echo "Checking the installed module with the normal PHP configuration..."
if ! "${PHPBIN}" -r '
    exit(extension_loaded("imap") && phpversion("imap") === $argv[1] ? 0 : 1);
' "${IMAP_VERSION}"; then
    echo "ERROR: PHP does not load the expected IMAP ${IMAP_VERSION}." >&2
    "${PHPBIN}" --ini
    "${PHPBIN}" --ri imap
    exit 1
fi

if command -v systemctl >/dev/null 2>&1; then
    echo "Restarting ${SERVICE}..."
    systemctl restart "${SERVICE}"
    systemctl is-active --quiet "${SERVICE}"
else
    echo "systemctl is unavailable; restart PHP-FPM 8.5 manually."
fi

"${PHPBIN}" --ri imap
echo "===== PHP-FPM 8.5 IMAP setup completed ====="
