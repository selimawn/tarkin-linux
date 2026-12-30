#!/bin/bash
set -euo pipefail

if ! command -v python3 >/dev/null 2>&1 || ! python3 -c 'import lzma, ssl' 2>/dev/null; then
    echo "Python 3 avec les modules lzma et ssl est requis." >&2
    echo "  - macOS : brew install python" >&2
    echo "  - Debian/Ubuntu : sudo apt install python3" >&2
    exit 1
fi

here=''
if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
    here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
fi

cleanup=''
if [ -n "$here" ] && [ -f "$here/flash_usb.py" ]; then
    target="$here/flash_usb.py"
else
    if ! command -v curl >/dev/null 2>&1; then
        echo "curl est requis pour télécharger le flasheur Tarkin." >&2
        exit 1
    fi
    target=$(mktemp "${TMPDIR:-/tmp}/tarkin-flash.XXXXXX")
    cleanup="$target"
    trap 'rm -f -- "$cleanup"' EXIT
    curl -fLSs -o "$target" \
        https://raw.githubusercontent.com/selimawn/tarkin-linux/main/installer/flash_usb.py
    if [ ! -s "$target" ]; then
        echo "Impossible de télécharger le flasheur Tarkin." >&2
        exit 1
    fi
fi

if [ ! -t 0 ] && [ -r /dev/tty ]; then
    python3 "$target" "$@" </dev/tty
else
    python3 "$target" "$@"
fi
