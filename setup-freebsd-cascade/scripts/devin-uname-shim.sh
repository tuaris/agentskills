#!/bin/sh
#
# Devin OpenSSH bootstrap uname shim.
# Only the Devin server installation script's `uname -s` probe sees Linux.
# All other callers are delegated to the existing shared shim.

parent_cmd=$(ps -o command= -p "${PPID}" 2>/dev/null)

case "${parent_cmd}" in
    "bash -s"|"/bin/bash -s"|"/usr/local/bin/bash -s")
        if [ "$#" -eq 1 ] && [ "$1" = "-s" ]; then
            if [ -x /compat/linux/usr/bin/uname ]; then
                exec /compat/linux/usr/bin/uname "$@"
            fi
            echo Linux
            exit 0
        fi
        ;;
esac

SHARED_SHIM="${HOME}/.local/share/vscode-shim/uname"
if [ ! -x "${SHARED_SHIM}" ]; then
    SHARED_SHIM=/usr/bin/uname
fi

exec "${SHARED_SHIM}" "$@"
