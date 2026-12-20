#!/bin/bash
set -euo pipefail

echo ""
echo "=== opcache.sh ==="

# ---- PHP-FPM 8.5 target ----
PHPFPM="/opt/alt/php-fpm85"
if [ ! -x "${PHPFPM}/usr/bin/php-config" ]; then
    echo "No php-fpm85 found. Skipping."
    exit 0
fi

PHPCONFIG="${PHPFPM}/usr/bin/php-config"
PHPINIDIR="${PHPFPM}/usr/php/php.d"
PHPBIN="${PHPFPM}/usr/bin/php"

PHPEXTDIR="$($PHPCONFIG --extension-dir)"
OPCACHEINI="${PHPINIDIR}/opcache.ini"

echo "Using PHP from: ${PHPFPM}"
echo "Extension dir: ${PHPEXTDIR}"

echo "Creating opcache.ini..."

# ---- Recreate opcache.ini cleanly ----
rm -f "${OPCACHEINI}"
touch "${OPCACHEINI}"

if [ -f "${PHPEXTDIR}/opcache.so" ]; then
    echo "zend_extension=${PHPEXTDIR}/opcache.so" > "${OPCACHEINI}"
elif "${PHPBIN}" -m 2>/dev/null | grep -qi '^Zend OPcache$'; then
    echo "; Zend OPcache is built into this PHP binary." > "${OPCACHEINI}"
else
    echo "ERROR: OPcache is neither built-in nor available as ${PHPEXTDIR}/opcache.so"
    exit 1
fi

# ---- Write recommended modern settings ----
cat >> "${OPCACHEINI}" <<EOF

; --- OPcache Recommended Settings (PHP 8.5) ---
opcache.enable=1
opcache.enable_cli=1

opcache.memory_consumption=192
opcache.interned_strings_buffer=16
opcache.max_accelerated_files=10000

; file revalidation every 60s
opcache.revalidate_freq=60

; huge_pages OFF (EL9 kernel defaults, safer)
opcache.huge_code_pages=0

; Preloading is off by default (Joomla/WordPress safe)
opcache.preload=

; Allow file overrides
opcache.validate_timestamps=1
EOF

echo "opcache.ini created successfully."
exit 0
