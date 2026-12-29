#!/bin/sh
#
# setup-freebsd-claude-remote - prepare a FreeBSD host for Claude Desktop SSH
#
# Claude Desktop installs and updates its own Linux helper and CLI under
# ~/.claude/remote on the host. This script supplies what FreeBSD lacks:
#
#   1. The Linuxulator (linux64 + linux_base-rl9), bash, curl and jq.
#   2. A shell function that answers Claude's `uname -sm` probe with Linux, and
#      BUN_JSC_useConcurrentGC=0 against freezes (FreeBSD bug 298878).
#   3. CLAUDE_CODE_SHELL in ~/.claude/settings.json, so that the agent's
#      commands run in native bash and not in the Linux userland's bash.
#   4. A replay of Claude's probe in the account's login shell.
#
# Usage: setup-freebsd-claude-remote [--check]
#   --check   change nothing; only run the checks
#
# Safe to re-run. Replaced files are kept as <file>.bak-claude-<timestamp>.
# Uses doas only when a package or the kernel module is missing.

set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
STAMP=$(date +%Y%m%d%H%M%S)
SHIM="${HOME}/.local/share/claude-shim/uname.sh"
FISH_HOOK="${HOME}/.config/fish/conf.d/12-claude-remote.fish"
SETTINGS="${HOME}/.claude/settings.json"
BASH_PATH=/usr/local/bin/bash
CHECK_ONLY=0

ok()   { printf '  ok: %s\n' "$1"; }
note() { printf '  note: %s\n' "$1"; }
fail() { printf '  FAIL: %s\n' "$1" >&2; exit 1; }

case "${1:-}" in
    "") ;;
    --check) CHECK_ONLY=1 ;;
    -h|--help) sed -n '3,/^$/p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) fail "unknown option: $1" ;;
esac

[ "$(/usr/bin/uname -s)" = "FreeBSD" ] || fail "run this on the FreeBSD host"
LOGIN_SHELL=$(getent passwd "$(id -un)" | cut -d: -f7)

# Install $1 as $2, keeping a backup of a different existing file.
install_file() {
    if [ -f "$2" ] && cmp -s "$1" "$2"; then
        ok "$2 is current"
        return
    fi
    [ "${CHECK_ONLY}" -eq 0 ] || fail "$2 is missing or outdated"
    [ -f "$1" ] || fail "missing $1 (keep the scripts together)"
    mkdir -p "$(dirname "$2")"
    [ ! -f "$2" ] || cp -p "$2" "$2.bak-claude-${STAMP}"
    install -m 644 "$1" "$2"
    ok "installed $2"
}

# --- 1. Prerequisites -------------------------------------------------------
echo "Prerequisites:"

missing=""
for tool in bash curl jq; do
    command -v "${tool}" >/dev/null 2>&1 || missing="${missing} ${tool}"
done
[ -x /compat/linux/usr/bin/uname ] || missing="${missing} linux_base-rl9"
if [ -n "${missing}" ]; then
    [ "${CHECK_ONLY}" -eq 0 ] || fail "missing packages:${missing}"
    note "installing:${missing}"
    # shellcheck disable=SC2086
    doas pkg install -y ${missing} || fail "pkg install failed:${missing}"
fi
[ -x "${BASH_PATH}" ] || fail "${BASH_PATH} is missing"

if ! kldstat -q -m linux64elf || ! mount -p | grep -q '/compat/linux/proc[[:space:]]'; then
    [ "${CHECK_ONLY}" -eq 0 ] || fail "the Linuxulator is not running (service linux start)"
    note "starting the Linuxulator"
    doas sysrc linux_enable=YES >/dev/null
    doas service linux start || fail "service linux start failed"
fi
[ -e /compat/linux/proc/version ] || fail "linprocfs is not mounted on /compat/linux/proc"
ok "Linuxulator ready ($(/compat/linux/usr/bin/uname -sm))"

for dir in "/compat/linux${HOME}" /compat/linux/tmp; do
    [ ! -e "${dir}" ] ||
        note "${dir} exists: Linux processes see it in place of the native path"
done

# --- 2. Probe answer --------------------------------------------------------
echo "Probe (login shell ${LOGIN_SHELL}):"

case "${LOGIN_SHELL}" in
    */fish)
        install_file "${SCRIPT_DIR}/claude-uname.fish" "${FISH_HOOK}"
        ;;
    */zsh)
        install_file "${SCRIPT_DIR}/claude-uname.sh" "${SHIM}"
        line=". \"\$HOME/.local/share/claude-shim/uname.sh\""
        if ! grep -qxF "${line}" "${HOME}/.zshenv" 2>/dev/null; then
            [ "${CHECK_ONLY}" -eq 0 ] || fail "${HOME}/.zshenv does not load ${SHIM}"
            printf '%s\n' "${line}" >> "${HOME}/.zshenv"
        fi
        ok "${HOME}/.zshenv loads the function"
        ;;
    */bash)
        install_file "${SCRIPT_DIR}/claude-uname.sh" "${SHIM}"
        note "bash reads no startup file for SSH commands on FreeBSD. As root, add to"
        note "the end of /etc/ssh/sshd_config, then run: service sshd reload"
        printf '\n    Match User %s\n        SetEnv BASH_ENV=%s\n\n' "$(id -un)" "${SHIM}"
        ;;
    *)
        fail "${LOGIN_SHELL} reads no startup file for SSH commands; use fish, zsh or bash"
        ;;
esac

# --- 3. Native shell for the agent ------------------------------------------
echo "Agent shell:"

current=""
[ ! -s "${SETTINGS}" ] ||
    current=$(jq -r '.env.CLAUDE_CODE_SHELL // empty' "${SETTINGS}") ||
    fail "${SETTINGS} is not valid JSON"
if [ -n "${current}" ]; then
    ok "CLAUDE_CODE_SHELL is ${current}"
else
    [ "${CHECK_ONLY}" -eq 0 ] || fail "CLAUDE_CODE_SHELL is not set in ${SETTINGS}"
    [ -d "${HOME}/.claude" ] || install -d -m 700 "${HOME}/.claude"
    if [ -s "${SETTINGS}" ]; then
        cp -p "${SETTINGS}" "${SETTINGS}.bak-claude-${STAMP}"
        merged=$(jq --arg sh "${BASH_PATH}" '.env.CLAUDE_CODE_SHELL = $sh' "${SETTINGS}")
    else
        merged=$(jq -n --arg sh "${BASH_PATH}" '{env: {CLAUDE_CODE_SHELL: $sh}}')
    fi
    printf '%s\n' "${merged}" > "${SETTINGS}"
    ok "set CLAUDE_CODE_SHELL=${BASH_PATH} in ${SETTINGS}"
fi

# --- 4. Replay the probe ----------------------------------------------------
echo "Verification:"

SYSTEM_PATH=/usr/bin:/bin:/usr/sbin:/sbin:/run/current-system/sw/bin:/run/current-system/profile/bin
PIN="export _ccd_p=\"\$PATH\"; eval export PATH=${SYSTEM_PATH} || unset _ccd_p; "

# Run $1 the way sshd does: as the argument of the login shell's -c.
as_sshd() {
    env -u _ccd_p SSH_CONNECTION="127.0.0.1 1 127.0.0.1 22" BASH_ENV="${SHIM}" \
        "${LOGIN_SHELL}" -c "$1" </dev/null
}
expect() {
    got=$(as_sshd "$2")
    [ "${got}" = "$3" ] || fail "$1: expected '$3', got '${got}'"
    ok "$1: ${got}"
}

real=$(/usr/bin/uname -sm)
expect "Claude's probe" "${PIN}uname -sm" "$(/compat/linux/usr/bin/uname -sm)"
expect "other uname calls" "${PIN}uname -s" "FreeBSD"
expect "child processes" "${PIN}sh -c 'uname -sm'" "${real}"
expect "BUN_JSC_useConcurrentGC" "${PIN}printenv BUN_JSC_useConcurrentGC" "0"

# A helper that started before the variable was set runs Claude without it.
for pid in $(pgrep -U "$(id -u)" -f '[.]claude/remote/srv/.*/server --serve'); do
    procstat -e "${pid}" 2>/dev/null | grep -q 'BUN_JSC_useConcurrentGC=0' ||
        note "helper ${pid} runs without BUN_JSC_useConcurrentGC=0; restart it (see SKILL.md)"
done

echo "Ready. Connect from Claude Desktop."
