#!/bin/bash
set -euo pipefail

echo ""
echo "=== mcrypt.sh ==="
echo "MCRYPT extension is deprecated and removed from PHP 8.4 and above."
echo "Skipping mcrypt installation."

# PHP-FPM 8.4 target
PHPFPM="/opt/alt/php-fpm84"
if [ ! -x "${PHPFPM}/usr/bin/php-config" ]; then
    echo "No php-fpm84 found. Exiting."
    exit 0
fi

PHPINIDIR="${PHPFPM}/usr/php/php.d"

# Remove old/broken INI if exists
if [ -f "${PHPINIDIR}/mcrypt.ini" ]; then
    echo "Removing existing mcrypt.ini (not supported on PHP 8.4+)"
    rm -f "${PHPINIDIR}/mcrypt.ini"
fi

echo "Mcrypt skipped successfully."
exit 0
