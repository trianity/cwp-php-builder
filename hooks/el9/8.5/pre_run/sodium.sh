#!/bin/bash
set -euo pipefail

echo ""
echo "=== sodium.sh - PHP 8.5 sodium build preparation ==="

PHPFPM="/opt/alt/php-fpm85"
PHPBIN="${PHPFPM}/usr/bin/php"
PHPINIDIR="${PHPFPM}/usr/php/php.d"
SODIUMINI="${PHPINIDIR}/sodium.ini"

echo "Target: ${PHPFPM}"

# ----------------------------------------------------------------------
# PHP 8.5 alatt a Sodium nem PECL modul.
# A PHP forrás build során a --with-sodium configure opció építi be.
# Ehhez AlmaLinux 9 alatt a libsodium-devel szükséges.
# ----------------------------------------------------------------------

echo "Installing libsodium build dependencies..."

dnf -y install \
    libsodium \
    libsodium-devel \
    pkgconf-pkg-config

echo "Checking libsodium availability..."

if ! pkg-config --exists libsodium; then
    echo "ERROR: pkg-config cannot find libsodium."
    echo "Install/check libsodium-devel."
    exit 1
fi

echo "Detected libsodium version: $(pkg-config --modversion libsodium)"
echo "libsodium cflags: $(pkg-config --cflags libsodium || true)"
echo "libsodium libs:   $(pkg-config --libs libsodium || true)"

# ----------------------------------------------------------------------
# Fontos:
# Ne hozzunk létre extension=sodium.so sort.
# PHP 8.5 forrás buildnél a Sodium a --with-sodium opcióval készül.
# ----------------------------------------------------------------------

if [ -d "${PHPINIDIR}" ]; then
    rm -f "${SODIUMINI}"

    cat > "${SODIUMINI}" <<'EOF'
; Sodium is compiled during PHP source build with:
;   --with-sodium
;
; Do not add:
;   extension=sodium.so
;
; PHP 7.2+ bundles the Sodium extension.
EOF

    echo "Created harmless CWP compatibility marker: ${SODIUMINI}"
else
    echo "PHP ini scan directory does not exist yet: ${PHPINIDIR}"
    echo "This is normal before the PHP build is completed."
fi

# ----------------------------------------------------------------------
# If PHP is already built, verify it.
# In pre-build stage this section is simply skipped.
# ----------------------------------------------------------------------

if [ -x "${PHPBIN}" ]; then
    echo "Existing PHP binary found. Checking sodium runtime..."

    HAS_SODIUM="$("${PHPBIN}" -r "echo extension_loaded('sodium') && function_exists('sodium_crypto_secretbox') ? '1' : '0';")"

    if [ "${HAS_SODIUM}" = "1" ]; then
        echo "OK: Sodium is available in the current PHP build."
    else
        echo "WARNING: Sodium is not available in the current PHP build."
        echo "Rebuild PHP 8.5 with the UI option enabled:"
        echo "  [sodium]"
        echo "  option=\"--with-sodium\""
    fi
else
    echo "PHP binary does not exist yet. Pre-build preparation completed."
fi

exit 0
