#!/bin/bash
set -euo pipefail

echo ""
echo "=== memcached.sh ==="

# ---- PHP-FPM 8.4 target ----
PHPFPM="/opt/alt/php-fpm84"
if [ ! -x "${PHPFPM}/usr/bin/php-config" ]; then
    echo "No php-fpm84 found. Skipping."
    exit 0
fi

PHPCONFIG="${PHPFPM}/usr/bin/php-config"
PHPIZE="${PHPFPM}/usr/bin/phpize"
PHPINIDIR="${PHPFPM}/usr/php/php.d"

echo "Using PHP from: ${PHPFPM}"

# ---- Install system libs for the PECL memcached extension ----
echo "Installing system memcached libraries..."
dnf -y install \
    memcached \
    libmemcached \
    libmemcached-devel \
    libevent \
    libevent-devel \
    zlib-devel \
    cyrus-sasl-devel \
    openssl-devel \
    || true

systemctl enable memcached --now || true

# ---- Build the PECL memcached extension ----
cd /usr/local/src
rm -rf memcached* || true

MEMCACHED_VERSION="3.4.0"

echo "Downloading PECL memcached ${MEMCACHED_VERSION}..."
curl -L "https://pecl.php.net/get/memcached-${MEMCACHED_VERSION}.tgz" -o memcached.tgz

tar -xf memcached.tgz
cd "memcached-${MEMCACHED_VERSION}"

echo "Running phpize..."
$PHPIZE

echo "Configuring memcached extension..."
./configure --with-php-config="$PHPCONFIG" \
  --disable-memcached-sasl \
  --enable-memcached-json \
  --with-libmemcached-dir=/usr

echo "Building memcached..."
make -j"$(nproc)"
make install

# ---- Identify extension dir ----
PHPEXTDIR="$($PHPCONFIG --extension-dir)"

if [ ! -e "$PHPEXTDIR/memcached.so" ]; then
    echo "ERROR: memcached.so not found in $PHPEXTDIR"
    exit 0
fi

# ---- Create INI file ----
echo "Enabling memcached extension..."
rm -f "${PHPINIDIR}/memcached.ini" 2>/dev/null || true
echo "extension=memcached.so" > "${PHPINIDIR}/memcached.ini"

echo "memcached extension installed successfully."

exit 0
