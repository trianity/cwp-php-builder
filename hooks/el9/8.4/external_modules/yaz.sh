#!/bin/bash
set -euo pipefail

echo ""
echo "===== Building YAZ extension ====="

# --- PHP-FPM 8.4 target ---
PHPMAJOR="84"
PHPFPM="/opt/alt/php-fpm84"
if [ ! -x "${PHPFPM}/usr/bin/php-config" ]; then
    echo "ERROR: php-fpm84 not found. Skipping YAZ."
    exit 0
fi

PHPBIN="${PHPFPM}/usr/bin/php"
PHPCONFIG="${PHPFPM}/usr/bin/php-config"
PHPEXTDIR="$(${PHPCONFIG} --extension-dir)"

echo "Detected PHP ${PHPMAJOR}"
echo "Extension dir: $PHPEXTDIR"

cd /usr/local/src

# --- Cleaning ---
rm -rf yaz* yaz.tar.gz yaz.tgz

# ---- YAZ library ----
# (Indexdata official repo)
YAZ_LIBRARY_VERSION="5.37.0"
YAZ_EXTENSION_VERSION="1.2.4"

curl -L "https://download.indexdata.com/pub/yaz/yaz-${YAZ_LIBRARY_VERSION}.tar.gz" -o yaz.tar.gz || \
curl -L "https://ftp.indexdata.com/pub/yaz/yaz-${YAZ_LIBRARY_VERSION}.tar.gz" -o yaz.tar.gz

tar -zxvf yaz.tar.gz
cd "yaz-${YAZ_LIBRARY_VERSION}"
./configure
make -j"$(nproc)"
make install

ldconfig 2>/dev/null || true

cd /usr/local/src

# ---- Downloading PHP YAZ extension (PECL) ----
curl -L "https://pecl.php.net/get/yaz-${YAZ_EXTENSION_VERSION}.tgz" -o yaz.tgz
tar -zxvf yaz.tgz
cd "yaz-${YAZ_EXTENSION_VERSION}"

${PHPFPM}/usr/bin/phpize
./configure --with-php-config="${PHPCONFIG}"
make -j"$(nproc)"
make install

# --- Creating INI file ---
INI_FILE="${PHPFPM}/usr/php/php.d/yaz.ini"

if [ -f "${PHPEXTDIR}/yaz.so" ]; then
    echo "extension=yaz.so" > "${INI_FILE}"
    echo "YAZ extension successfully installed for PHP ${PHPMAJOR}"
else
    echo "ERROR: yaz.so missing — build failed."
fi

echo "=============================================="
echo ""
