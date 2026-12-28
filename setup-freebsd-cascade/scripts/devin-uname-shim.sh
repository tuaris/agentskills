#!/bin/sh
#
# Devin OpenSSH bootstrap uname shim.
# Only the Devin server installation script's `uname -s` probe sees Linux.
# All other callers go to another tool's uname shim when one is installed, and
# otherwise to the real FreeBSD uname.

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

for shim in "${HOME}/.local/share/remote-shim/uname" \
    "${HOME}/.local/share/vscode-shim/uname" \
    "${HOME}/.local/bin/uname"; do
    if [ -x "${shim}" ]; then
        exec "${shim}" "$@"
    fi
done

exec /usr/bin/uname "$@"
