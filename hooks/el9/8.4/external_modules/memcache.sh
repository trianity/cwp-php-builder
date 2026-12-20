#!/bin/bash
set -euo pipefail

echo ""
echo "=== memcache.sh ==="

# ---- PHP-FPM 8.4 target ----
PHPFPM="/opt/alt/php-fpm84"
if [ ! -x "${PHPFPM}/usr/bin/php-config" ]; then
    echo "No php-fpm84 installation found. Skipping memcache."
    exit 0
fi

PHPCONFIG="${PHPFPM}/usr/bin/php-config"
PHPIZE="${PHPFPM}/usr/bin/phpize"
PHPINIDIR="${PHPFPM}/usr/php/php.d"

echo "Using PHP from: ${PHPFPM}"

# ---- Install memcached daemon (EL9) ----
echo "Installing memcached service..."
dnf -y install memcached libmemcached libmemcached-devel || true
systemctl enable memcached --now || true

# ---- Build memcache extension ----
cd /usr/local/src
rm -rf memcache* || true

MEMCACHE_VERSION="8.2"

echo "Downloading PECL memcache ${MEMCACHE_VERSION}..."
curl -L "https://pecl.php.net/get/memcache-${MEMCACHE_VERSION}.tgz" -o memcache.tgz

tar -xf memcache.tgz
cd "memcache-${MEMCACHE_VERSION}"

echo "Running phpize..."
$PHPIZE

echo "Configuring memcache..."
./configure --with-php-config="$PHPCONFIG"

echo "Building memcache..."
make -j"$(nproc)"
make install

# ---- Locate extension dir ----
PHPEXTDIR="$($PHPCONFIG --extension-dir)"

if [ ! -e "$PHPEXTDIR/memcache.so" ]; then
    echo "ERROR: Missing extension file: $PHPEXTDIR/memcache.so"
    exit 0
fi

# ---- Create INI ----
echo "Enabling memcache extension..."
rm -f "${PHPINIDIR}/memcache.ini" 2>/dev/null || true
echo "extension=memcache.so" > "${PHPINIDIR}/memcache.ini"

echo "memcache installation completed."
exit 0
