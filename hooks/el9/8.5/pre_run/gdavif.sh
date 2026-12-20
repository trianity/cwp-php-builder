#!/bin/bash
set -euo pipefail

echo "Installing system libavif development package..."
dnf -y install libavif libavif-devel

if pkg-config --exists libavif; then
    echo "Using system libavif: $(pkg-config --modversion libavif)"
    exit 0
fi

echo "ERROR: libavif-devel is installed, but pkg-config cannot find libavif."
exit 1
