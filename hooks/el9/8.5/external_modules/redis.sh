#!/bin/bash
set -euo pipefail

echo ""
echo "=== redis.sh ==="

# --- PHP-FPM 8.5 target ---
PHPFPM="/opt/alt/php-fpm85"
if [ ! -x "${PHPFPM}/usr/bin/php-config" ]; then
    echo "No php-fpm85 found - skipping redis extension build."
    exit 0
fi

PHPCONFIG="${PHPFPM}/usr/bin/php-config"
PHPINIDIR="${PHPFPM}/usr/php/php.d"
PHPEXTDIR="$(${PHPCONFIG} --extension-dir)"

echo "Using PHP from: ${PHPFPM}"
echo "Extension dir: ${PHPEXTDIR}"

# --- Install Redis server (EL9) ---
dnf -y install redis || true
systemctl enable redis --now || true

# --- Compile PECL redis ---
cd /usr/local/src
rm -rf redis-* redis.tgz

curl -L https://pecl.php.net/get/redis -o redis.tgz
tar -xf redis.tgz
cd redis-*/

${PHPFPM}/usr/bin/phpize
./configure --with-php-config="${PHPCONFIG}"
make -j"$(nproc)"
make install

# --- Validate redis.so ---
if [ ! -f "${PHPEXTDIR}/redis.so" ]; then
    echo "ERROR: redis.so missing from ${PHPEXTDIR}"
    exit 0
fi

echo "redis.so successfully built."

# --- Write clean redis.ini ---
REDISINI="${PHPINIDIR}/redis.ini"
rm -f "${REDISINI}"

cat > "${REDISINI}" <<EOF
extension=redis.so

; Recommended settings for Redis extension (optional)
redis.arrays.autorehash=1
redis.pconnect.pooling_enabled=1
EOF

echo "redis.ini created successfully."

exit 0
