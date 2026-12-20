#!/bin/bash
set -euo pipefail

echo ""
echo "=== memcache.sh ==="
echo "Skipping memcache: PECL memcache is not compatible with PHP 8.5 at this time."

# ---- PHP-FPM 8.5 target ----
PHPFPM="/opt/alt/php-fpm85"
if [ ! -x "${PHPFPM}/usr/bin/php-config" ]; then
    echo "No php-fpm85 installation found. Skipping memcache."
    exit 0
fi

PHPCONFIG="${PHPFPM}/usr/bin/php-config"
PHPIZE="${PHPFPM}/usr/bin/phpize"
PHPINIDIR="${PHPFPM}/usr/php/php.d"

echo "Using PHP from: ${PHPFPM}"
rm -f "${PHPINIDIR}/memcache.ini" 2>/dev/null || true
exit 0
