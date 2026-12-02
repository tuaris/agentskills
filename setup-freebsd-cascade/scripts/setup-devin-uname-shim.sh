#!/bin/sh
#
# Install the Devin-only uname shim and its fish PATH hook on FreeBSD.

set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SHIM_DIR="${HOME}/.local/share/devin-shim"
SHIM="${SHIM_DIR}/uname"
SOURCE_SHIM="${SCRIPT_DIR}/devin-uname-shim.sh"
FISH_HOOK="${HOME}/.config/fish/conf.d/11-devin-shim.fish"

if [ ! -f "${SOURCE_SHIM}" ]; then
    echo "ERROR: missing shim source: ${SOURCE_SHIM}" >&2
    exit 1
fi

if [ ! -x "${HOME}/.local/share/vscode-shim/uname" ]; then
    echo "ERROR: install the shared vscode-shim/uname first." >&2
    exit 1
fi

install -d -m 755 "${SHIM_DIR}"
if [ -f "${SHIM}" ] && ! cmp -s "${SOURCE_SHIM}" "${SHIM}"; then
    backup="${SHIM}.bak-$(date +%Y%m%d%H%M%S)"
    cp -p "${SHIM}" "${backup}"
    echo "Backed up existing shim: ${backup}"
fi
install -m 755 "${SOURCE_SHIM}" "${SHIM}"

install -d -m 755 "$(dirname "${FISH_HOOK}")"
hook='fish_add_path --path --prepend $HOME/.local/share/devin-shim'
if [ -f "${FISH_HOOK}" ] && ! grep -qxF "${hook}" "${FISH_HOOK}"; then
    backup="${FISH_HOOK}.bak-$(date +%Y%m%d%H%M%S)"
    cp -p "${FISH_HOOK}" "${backup}"
    echo "Backed up existing fish hook: ${backup}"
fi
printf '%s\n' "${hook}" > "${FISH_HOOK}"

positive=$(printf '%s\n' '"$SHIM_UNDER_TEST" -s' ':' | SHIM_UNDER_TEST="${SHIM}" bash -s)
negative=$(SHIM_UNDER_TEST="${SHIM}" bash -c '"$SHIM_UNDER_TEST" -s; :')
architecture=$(printf '%s\n' '"$SHIM_UNDER_TEST" -m' ':' | SHIM_UNDER_TEST="${SHIM}" bash -s)

if [ "${positive}" != "Linux" ]; then
    echo "ERROR: Devin probe returned '${positive}', expected Linux." >&2
    exit 1
fi
if [ "${negative}" != "FreeBSD" ]; then
    echo "ERROR: unrelated bash probe returned '${negative}', expected FreeBSD." >&2
    exit 1
fi
if [ "${architecture}" != "amd64" ]; then
    echo "ERROR: architecture probe returned '${architecture}', expected amd64." >&2
    exit 1
fi

echo "Installed Devin uname shim: ${SHIM}"
echo "Installed fish PATH hook: ${FISH_HOOK}"
echo "Verified: Devin uname -s=Linux, unrelated bash uname -s=FreeBSD, uname -m=amd64"
echo "Reconnect Devin from a new SSH session."
