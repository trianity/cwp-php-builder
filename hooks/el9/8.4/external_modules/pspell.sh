#!/bin/bash
set -euo pipefail

echo "=== pspell.sh ==="

PHPFPM="/opt/alt/php-fpm84"
PHPBIN="${PHPFPM}/usr/bin/php"
PHPCONFIG="${PHPFPM}/usr/bin/php-config"
PHPIZE="${PHPFPM}/usr/bin/phpize"
PHPINIDIR="${PHPFPM}/usr/php/php.d"
PSPELL_VERSION="1.0.1"

if [ ! -x "${PHPCONFIG}" ] || [ ! -x "${PHPIZE}" ]; then
    echo "No php-fpm84 development tools found - skipping pspell extension build."
    exit 0
fi

if "${PHPBIN}" -m 2>/dev/null | grep -qi '^pspell$'; then
    echo "pspell extension is already loaded for PHP-FPM 8.4."
    exit 0
fi

dnf -y install aspell aspell-devel make gcc autoconf pkgconf

mkdir -p "${PHPINIDIR}"

cd /usr/local/src
rm -rf "pspell-${PSPELL_VERSION}" pspell.tgz

echo "Downloading PECL pspell-${PSPELL_VERSION}..."
curl -fL "https://pecl.php.net/get/pspell-${PSPELL_VERSION}.tgz" -o pspell.tgz

tar -xzf pspell.tgz
cd "pspell-${PSPELL_VERSION}"

"${PHPIZE}"

./configure \
    --with-php-config="${PHPCONFIG}" \
    --with-pspell=/usr

make -j"$(nproc)"
make install

PHPEXTDIR="$("${PHPCONFIG}" --extension-dir)"

if [ ! -f "${PHPEXTDIR}/pspell.so" ]; then
    echo "ERROR: pspell.so was not installed to ${PHPEXTDIR}"
    exit 1
fi

echo "extension=pspell.so" > "${PHPINIDIR}/pspell.ini"

if "${PHPBIN}" -m 2>/dev/null | grep -qi '^pspell$'; then
    echo "pspell extension installed and enabled for PHP-FPM 8.4."
else
    echo "ERROR: pspell.ini was created, but PHP does not load the pspell extension."
    "${PHPBIN}" -d display_errors=1 -m
    exit 1
fi
