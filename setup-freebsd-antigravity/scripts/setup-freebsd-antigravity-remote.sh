#!/bin/sh
# Prepare a FreeBSD host for Google Antigravity remote SSH.
#
#   ./setup-freebsd-antigravity-remote.sh           install or update
#   ./setup-freebsd-antigravity-remote.sh --check   check only, change nothing

set -eu

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
LOGIN_SHELL=$(getent passwd "$(id -un)" | cut -d: -f7)
DIR="${HOME}/.local/share/antigravity-remote"
FISH_HOOK="${HOME}/.config/fish/conf.d/13-antigravity-remote.fish"
SSHD_DROPIN_DIR=/usr/local/etc/ssh/sshd_config.d
STAMP=$(date +%Y%m%d%H%M%S)

# The Linux shell. Version and checksum are those of emulators/linux_base-rl9.
BASH_RPM=bash-5.1.8-9.el9.x86_64.rpm
BASH_URL="https://dl.rockylinux.org/pub/rocky/9/BaseOS/x86_64/os/Packages/b/${BASH_RPM}"
BASH_SHA256=2c1cfef019e5fecfe00d7a1cde3e34456871b447debb4b32c9aacd8045d3e1f6

CHECK_ONLY=0
case "${1:-}" in
    "") ;;
    --check) CHECK_ONLY=1 ;;
    *) echo "usage: $0 [--check]" >&2; exit 2 ;;
esac

ok() { echo "  ok: $*"; }
note() { echo "  note: $*"; }
fail() { echo "  FAILED: $*" >&2; exit 1; }

# install_file SOURCE TARGET MODE
install_file() {
    if [ -f "$2" ] && cmp -s "$1" "$2"; then
        ok "$2 is current"
        return
    fi
    [ "${CHECK_ONLY}" -eq 0 ] || fail "$2 is missing or outdated"
    [ -f "$1" ] || fail "missing $1 (keep the scripts together)"
    mkdir -p "$(dirname "$2")"
    install -m "$3" "$1" "$2"
    ok "installed $2"
}

# --- 1. Prerequisites -------------------------------------------------------
echo "Prerequisites:"

[ "$(uname -s)" = FreeBSD ] && [ "$(uname -p)" = amd64 ] ||
    fail "only FreeBSD amd64 is supported"

missing=""
for tool in curl python3; do
    command -v "${tool}" >/dev/null 2>&1 || missing="${missing} ${tool}"
done
[ -x /compat/linux/usr/bin/getconf ] || missing="${missing} linux_base-rl9"
if [ -n "${missing}" ]; then
    [ "${CHECK_ONLY}" -eq 0 ] || fail "missing packages:${missing}"
    note "installing:${missing}"
    # shellcheck disable=SC2086
    doas pkg install -y ${missing} || fail "pkg install failed:${missing}"
fi
[ -x /usr/local/bin/python3 ] || fail "/usr/local/bin/python3 is missing"

if ! kldstat -q -m linux64elf || ! mount -p | grep -q '/compat/linux/proc[[:space:]]'; then
    [ "${CHECK_ONLY}" -eq 0 ] || fail "the Linuxulator is not running (service linux start)"
    note "starting the Linuxulator"
    doas sysrc linux_enable=YES >/dev/null
    doas service linux start || fail "service linux start failed"
fi
[ -e /compat/linux/proc/version ] || fail "linprocfs is not mounted on /compat/linux/proc"
ok "Linuxulator ready"

# --- 2. Helpers -------------------------------------------------------------
echo "Helpers:"

is_linux_bash() {
    [ -x "$1" ] && [ "$("$1" --norc -c 'PATH=/usr/bin; uname -s; read -r x </proc/self/stat && echo proc' 2>/dev/null | tr '\n' ' ')" = "Linux proc " ]
}

if is_linux_bash "${DIR}/bin/bash"; then
    ok "${DIR}/bin/bash is a Linux shell"
else
    [ "${CHECK_ONLY}" -eq 0 ] || fail "${DIR}/bin/bash is missing or not a Linux shell"
    mkdir -p "${DIR}/bin"
    work=$(mktemp -d "${DIR}/.download.XXXXXX")
    trap 'rm -rf "${work}"' EXIT
    curl -fsSL --proto '=https' --proto-redir '=https' -o "${work}/${BASH_RPM}" "${BASH_URL}" ||
        fail "could not download ${BASH_URL}"
    [ "$(sha256 -q "${work}/${BASH_RPM}")" = "${BASH_SHA256}" ] ||
        fail "checksum mismatch for ${BASH_RPM}"
    tar -xOf "${work}/${BASH_RPM}" ./usr/bin/bash > "${work}/bash" ||
        fail "could not unpack ${BASH_RPM}"
    install -m 755 "${work}/bash" "${DIR}/bin/bash"
    rm -rf "${work}"
    trap - EXIT
    is_linux_bash "${DIR}/bin/bash" || fail "${DIR}/bin/bash does not run as a Linux shell"
    ok "installed ${DIR}/bin/bash"
fi
if [ "$(readlink "${DIR}/bin/sh" 2>/dev/null)" != bash ]; then
    [ "${CHECK_ONLY}" -eq 0 ] || fail "${DIR}/bin/sh is missing"
    ln -sfn bash "${DIR}/bin/sh"
fi
install_file "${SCRIPT_DIR}/antigravity-setsid.py" "${DIR}/bin/setsid" 755
install_file "${SCRIPT_DIR}/antigravity-ps.sh" "${DIR}/bin/ps" 755
install_file "${SCRIPT_DIR}/antigravity-sh.sh" "${DIR}/antigravity-sh" 755

# --- 3. Login shell ---------------------------------------------------------
echo "Login shell (${LOGIN_SHELL}):"

sshd_lines="AcceptEnv ANTIGRAVITY_REMOTE"
case "${LOGIN_SHELL}" in
    */fish)
        install_file "${SCRIPT_DIR}/antigravity-remote.fish" "${FISH_HOOK}" 644
        ;;
    */zsh)
        install_file "${SCRIPT_DIR}/antigravity-remote.sh" "${DIR}/shell-hook.sh" 644
        line=". \"\$HOME/.local/share/antigravity-remote/shell-hook.sh\""
        if ! grep -qxF "${line}" "${HOME}/.zshenv" 2>/dev/null; then
            [ "${CHECK_ONLY}" -eq 0 ] || fail "${HOME}/.zshenv does not load the function"
            [ ! -f "${HOME}/.zshenv" ] ||
                cp -p "${HOME}/.zshenv" "${HOME}/.zshenv.bak-antigravity-${STAMP}"
            printf '%s\n' "${line}" >> "${HOME}/.zshenv"
        fi
        ok "${HOME}/.zshenv loads the function"
        ;;
    */bash)
        install_file "${SCRIPT_DIR}/antigravity-remote.sh" "${DIR}/shell-hook.sh" 644
        note "bash reads no startup file for SSH commands on FreeBSD. sshd must set, for"
        note "user $(id -un): BASH_ENV=${DIR}/shell-hook.sh (see SKILL.md)"
        ;;
    *)
        fail "${LOGIN_SHELL} reads no startup file for SSH commands; use fish, zsh or bash"
        ;;
esac

# --- 4. sshd ----------------------------------------------------------------
echo "sshd:"

# The configuration file of the running service.
sshd_conf=$(sysrc -n sshd_flags 2>/dev/null | sed -n 's/.*-f *\([^ ]*\).*/\1/p')
sshd_conf=${sshd_conf:-/etc/ssh/sshd_config}
accepts() { doas /usr/sbin/sshd -T -f "${sshd_conf}" 2>/dev/null | grep -qix "${sshd_lines}"; }

if accepts; then
    ok "${sshd_conf} accepts ANTIGRAVITY_REMOTE"
elif [ "${CHECK_ONLY}" -eq 1 ]; then
    fail "${sshd_conf} does not accept ANTIGRAVITY_REMOTE"
elif grep -qiE "^[[:space:]]*Include[[:space:]]+${SSHD_DROPIN_DIR}/\*\.conf" "${sshd_conf}"; then
    dropin="${SSHD_DROPIN_DIR}/50-antigravity.conf"
    printf '%s\n' "${sshd_lines}" | doas tee "${dropin}" >/dev/null
    if ! doas /usr/sbin/sshd -t -f "${sshd_conf}"; then
        doas rm -f "${dropin}"
        fail "sshd rejected ${dropin}; removed it"
    fi
    doas service sshd reload >/dev/null
    accepts || fail "${dropin} has no effect"
    ok "installed ${dropin} and reloaded sshd"
else
    note "${sshd_conf} has no drop-in directory. As root, add this line to it before"
    note "any Match block, then run: sshd -t && service sshd reload"
    printf '\n    %s\n\n' "${sshd_lines}"
fi

# --- 5. Replay --------------------------------------------------------------
echo "Verification:"

# Run `sh -s` the way sshd does: as the argument of the login shell's -c. The
# arguments are extra environment variables.
as_sshd() {
    env -u ANTIGRAVITY_REMOTE SSH_CONNECTION="127.0.0.1 1 127.0.0.1 22" \
        BASH_ENV="${DIR}/shell-hook.sh" "$@" "${LOGIN_SHELL}" -c 'sh -s'
}
# shellcheck disable=SC2016
probe='uname -s; getconf GNU_LIBC_VERSION | cut -d" " -f1; stat -c %u /; read -r p x </proc/$$/stat; [ "$p" = $$ ] && echo proc'

got=$(echo "${probe}" | as_sshd ANTIGRAVITY_REMOTE=1 | tr '\n' ' ')
[ "${got}" = "Linux glibc 0 proc " ] || fail "marked connection: got '${got}'"
ok "marked connections get a Linux shell"

got=$(echo 'uname -s' | as_sshd)
[ "${got}" = FreeBSD ] || fail "unmarked connection: got '${got}'"
ok "other connections get FreeBSD's sh"

echo "Ready. Connect from Antigravity through the host entry that sets ANTIGRAVITY_REMOTE."
