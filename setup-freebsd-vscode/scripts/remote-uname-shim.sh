#!/bin/sh
#
# Generic uname shim for remote-development platform probes on FreeBSD.
#
# Some remote tools refuse a FreeBSD host unless `uname` reports Linux/x86_64
# (FreeBSD prints amd64). This shim answers Linux only for registered probe
# callers; every other caller gets the real FreeBSD uname, so builds and
# terminals are unaffected.
#
# Probe callers are registered as shell glob patterns, one per line, in
# `uname.patterns` next to this script. Each tool's setup appends only its own
# pattern and leaves existing lines untouched, so any number of tools can share
# this one shim without knowing about each other. The combined `-sm` form is
# treated as a probe unconditionally (only remote platform probes use it).
#
# Install as ~/.local/share/remote-shim/uname (mode 755) and put that directory
# first in PATH for non-interactive SSH sessions.

answer_linux() {
    if [ -x /compat/linux/usr/bin/uname ]; then
        exec /compat/linux/usr/bin/uname "$@"
    fi
    case "$*" in
        -s) echo Linux; exit 0 ;;
        -m) echo x86_64; exit 0 ;;
        -sm) echo "Linux x86_64"; exit 0 ;;
    esac
    exec /usr/bin/uname "$@"
}

# The combined -sm form is only ever used by remote platform probes.
[ "$*" = "-sm" ] && answer_linux "$@"

parent_cmd=$(ps -o command= -p "${PPID}" 2>/dev/null)

case "$0" in
    */*) dir=${0%/*} ;;
    *)   dir="${HOME}/.local/share/remote-shim" ;;
esac

if [ -f "${dir}/uname.patterns" ]; then
    while IFS= read -r pat || [ -n "$pat" ]; do
        [ -n "$pat" ] || continue
        case "${parent_cmd}" in
            $pat) answer_linux "$@" ;;
        esac
    done < "${dir}/uname.patterns"
fi

# A host may also have the older ~/.local/share/vscode-shim. Let it answer for
# the callers it knows, so tools not registered here keep working.
older="${HOME}/.local/share/vscode-shim/uname"
if [ "${dir}/uname" != "${older}" ] && [ -x "${older}" ]; then
    exec "${older}" "$@"
fi

exec /usr/bin/uname "$@"
