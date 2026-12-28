#!/bin/sh
#
# setup-freebsd-qoder-remote - prepare a FreeBSD host for Qoder Desktop remote SSH
#
# Qoder Desktop (the standalone app) has a built-in remote SSH mode that runs a
# Linux "remote runtime" (a bundled Node.js host + worker) on the target host.
# FreeBSD is not a supported platform, so the client's bootstrap rejects it.
# This script makes the host acceptable to that bootstrap WITHOUT touching any
# other tool's setup:
#
#   1. Prerequisites: bash, curl, jq, git; the Linuxulator (linux64 + Rocky 9
#      userland) which runs the Linux runtime; a /bin/bash symlink.
#   2. Four small shims in ~/.local/share/remote-shim, each answering only its
#      specific caller and passing every other caller straight through to the
#      real FreeBSD tool:
#        uname   - registers the Qoder bootstrap pattern in the shared shim
#        getconf - reports the Linuxulator glibc for Qoder's platform probe
#                  (ancestor-aware: the 0.6.8 runtime host probes through an
#                  intermediate shell)
#        mv      - routes the GNU-only `mv -T` to the Linuxulator's GNU mv
#        sh      - restores POSIX `sh -c <script> -- <args>` operand semantics
#                  for the 0.6.8+ desktop->host component relay
#   3. A PATH hook so the shim dir is first for non-interactive SSH sessions.
#   4. A live self-ssh probe that reproduces Qoder's exact platform check, in
#      both the classic direct form and the 0.6.8+ intermediate-shell form.
#
# It does NOT install the runtime itself: Qoder auto-installs it on first
# connect. To pre-seed or repair the runtime, use update-qoder-runtime.
#
# Usage:
#   setup-freebsd-qoder-remote [--host H] [--user U]
#     --host H   SSH host to probe (default: localhost, i.e. self-ssh)
#     --user U   SSH user to probe (default: the current user)
#
# Idempotent: safe to re-run. Backups of any replaced shim are kept as
# <shim>.bak-qoder-<date>. Requires doas for the one-time privileged steps.

set -eu

SHIM_DIR="${HOME}/.local/share/remote-shim"
PROBE_HOST="localhost"
PROBE_USER="$(id -un)"
STAMP="$(date +%Y%m%d)"

ok()   { printf '  ok: %s\n' "$1"; }
note() { printf '  note: %s\n' "$1"; }
fail() { printf '  FAIL: %s\n' "$1" >&2; exit 1; }

while [ $# -gt 0 ]; do
    case "$1" in
        --host) PROBE_HOST="$2"; shift ;;
        --user) PROBE_USER="$2"; shift ;;
        -h|--help) sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) fail "unknown option: $1" ;;
    esac
    shift
done

[ "$(uname -s)" = "FreeBSD" ] || fail "this script must run on the FreeBSD host"

# ---------------------------------------------------------------------------
# 1. Prerequisites
# ---------------------------------------------------------------------------
echo "Prerequisites:"

# Packages the bootstrap and the update helper need. tar / sha256sum are in the
# FreeBSD base system; the rest come from pkg.
MISSING=""
for tool in bash curl jq git; do
    command -v "$tool" >/dev/null 2>&1 || MISSING="$MISSING $tool"
done
if [ -n "$MISSING" ]; then
    note "installing packages:$MISSING"
    doas pkg install -y $MISSING || fail "could not install packages:$MISSING"
fi
command -v tar >/dev/null 2>&1 || fail "tar is missing (base system)"
command -v sha256sum >/dev/null 2>&1 || command -v shasum >/dev/null 2>&1 \
    || fail "sha256sum/shasum is missing"
ok "bash, curl, jq, git, tar, sha256 present"

# Linuxulator: the runtime is a set of Linux ELF binaries (Node.js + host +
# worker), so linux64.ko and the Rocky 9 userland are required.
if ! kldstat 2>/dev/null | grep -qw linux64; then
    note "loading linux64 kernel module"
    doas kldload linux64 || fail "kldload linux64 failed"
    doas sysrc linux_enable="YES" >/dev/null
fi
if [ ! -x /compat/linux/usr/bin/uname ]; then
    note "installing Rocky 9 Linux userland (linux_base-rl9)"
    doas pkg install -y linux_base-rl9 || fail "pkg install linux_base-rl9 failed"
    doas service linux restart >/dev/null 2>&1 || true
fi
[ -x /compat/linux/usr/bin/uname ] || fail "Linuxulator userland missing (/compat/linux)"
[ -x /compat/linux/usr/bin/getconf ] || fail "Linux getconf missing (linux_base-rl9)"
[ -x /compat/linux/usr/bin/mv ] || fail "Linux GNU mv missing (linux_base-rl9)"
ok "Linuxulator ready (linux64 + linux_base-rl9, $(/compat/linux/usr/bin/getconf GNU_LIBC_VERSION))"

# The runtime's terminal falls back to /bin/bash when SHELL is unset; stock
# FreeBSD has no /bin/bash.
if [ ! -e /bin/bash ]; then
    if [ -x /usr/local/bin/bash ]; then
        doas ln -s /usr/local/bin/bash /bin/bash || fail "could not create /bin/bash"
        ok "/bin/bash -> /usr/local/bin/bash"
    else
        fail "no /bin/bash and no /usr/local/bin/bash (doas pkg install -y bash)"
    fi
else
    ok "/bin/bash present"
fi

# ---------------------------------------------------------------------------
# 2. Shims (additive; every non-matching caller gets the real FreeBSD tool)
# ---------------------------------------------------------------------------
echo "Shims:"
mkdir -p "${SHIM_DIR}"

backup_if_present() {
    # $1 = target path; keep a dated backup before replacing an existing file
    if [ -f "$1" ]; then
        cp -p "$1" "$1.bak-qoder-${STAMP}" 2>/dev/null || true
    fi
}

# --- uname: register the Qoder bootstrap pattern in the generic shared shim.
#     Qoder runs its preflight/download/install scripts as `sh -s -- <args>
#     .qoder`, so the parent of the `uname` call is that sh. The shim answers
#     Linux only for registered probe callers; existing patterns are kept.
install_uname_shim() {
    cat > "${SHIM_DIR}/uname" <<'UNAME_SHIM'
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
UNAME_SHIM
    chmod 755 "${SHIM_DIR}/uname"
}

if [ -f "${SHIM_DIR}/uname" ] && grep -q 'uname.patterns' "${SHIM_DIR}/uname"; then
    ok "generic uname shim present"
else
    backup_if_present "${SHIM_DIR}/uname"
    install_uname_shim
    ok "uname shim installed"
fi
PATTERNS="${SHIM_DIR}/uname.patterns"
touch "${PATTERNS}"
QODER_PATTERN='*sh -s -- *.qoder*'
if grep -qxF "${QODER_PATTERN}" "${PATTERNS}"; then
    ok "Qoder probe pattern already registered"
else
    printf '%s\n' "${QODER_PATTERN}" >> "${PATTERNS}"
    ok "registered Qoder probe pattern"
fi

# --- getconf: Qoder's preflight runs `getconf GNU_LIBC_VERSION` and the runtime
#     host re-checks it at startup. FreeBSD's getconf has no GNU_LIBC_VERSION,
#     so answer from the Linuxulator getconf for Qoder callers only. Since
#     0.6.8 the runtime host runs that probe through an intermediate shell, so
#     caller detection must walk the process ancestry, not just the parent.
if [ -f "${SHIM_DIR}/getconf" ] && grep -q 'qoder_caller' "${SHIM_DIR}/getconf"; then
    ok "getconf shim already present"
else
    backup_if_present "${SHIM_DIR}/getconf"
    cat > "${SHIM_DIR}/getconf" <<'GETCONF_SHIM'
#!/bin/sh
#
# getconf shim for the Qoder Desktop remote bootstrap and runtime host.
#
# Qoder's preflight (`sh -s -- <args> .qoder`) and its Linux Node runtime
# (runtime-host.cjs / qoder-worker-runtime) run `getconf GNU_LIBC_VERSION` to
# confirm a glibc userland. FreeBSD's native getconf does not know that
# parameter, so for those callers answer from the Linuxulator getconf (Rocky 9
# glibc). Every other caller gets the real FreeBSD getconf.
#
# Since Qoder 0.6.8 the runtime host runs its libc probe through an
# intermediate shell (`sh -c '<probe>' libc-probe <arch>`), so the Qoder
# marker is no longer in the immediate parent's command line: the probe shell
# is generic and the node process that spawned it (argv contains
# .qoder/remote/) is the grandparent. Caller detection therefore walks the
# process ancestry. The walk is scoped to GNU_LIBC_VERSION queries - the one
# parameter Qoder asks about and the one that always fails on stock FreeBSD -
# so every other getconf caller pays nothing.
#
# Install as ~/.local/share/remote-shim/getconf (mode 755).

qoder_caller() {
    case "$1" in
        *"sh -s -- "*.qoder*|*runtime-host.cjs*|*qoder-worker-runtime*|*".qoder/remote/"*)
            return 0
            ;;
    esac
    return 1
}

answer_from_linuxulator() {
    if [ -x /compat/linux/usr/bin/getconf ]; then
        exec /compat/linux/usr/bin/getconf "$@"
    fi
    case "$*" in
        GNU_LIBC_VERSION) echo "glibc 2.34"; exit 0 ;;
    esac
    exec /usr/bin/getconf "$@"
}

if qoder_caller "$(ps -o command= -p "${PPID}" 2>/dev/null)"; then
    answer_from_linuxulator "$@"
fi

# Ancestor walk for intermediate-shell callers (Qoder 0.6.8+), GNU_LIBC_VERSION
# only. Depth 6 covers the runtime host chain with room to spare.
if [ "$*" = "GNU_LIBC_VERSION" ]; then
    p=${PPID}
    depth=0
    while [ "${depth}" -lt 6 ]; do
        p=$(ps -o ppid= -p "${p}" 2>/dev/null | tr -d ' \t')
        case "${p}" in
            ''|*[!0-9]*) break ;;
        esac
        [ "${p}" -gt 1 ] || break
        if qoder_caller "$(ps -o command= -p "${p}" 2>/dev/null)"; then
            answer_from_linuxulator "$@"
        fi
        depth=$((depth + 1))
    done
fi

exec /usr/bin/getconf "$@"
GETCONF_SHIM
    chmod 755 "${SHIM_DIR}/getconf"
    ok "getconf shim installed"
fi

# --- mv: Qoder's install/rollback scripts use the GNU-only `mv -Tf` for the
#     atomic `current` symlink swap; BSD mv rejects -T. Route any -T call to the
#     Linuxulator's GNU mv. No native FreeBSD caller can legitimately pass -T
#     (it always failed before), so this cannot change existing behavior.
if [ -f "${SHIM_DIR}/mv" ] && grep -q 'no-target-directory' "${SHIM_DIR}/mv"; then
    ok "mv shim already present"
else
    backup_if_present "${SHIM_DIR}/mv"
    cat > "${SHIM_DIR}/mv" <<'MV_SHIM'
#!/bin/sh
#
# mv shim for the Qoder Desktop remote runtime installer.
#
# Qoder's install/rollback scripts replace the `current` symlink with the
# GNU-only `mv -Tf` (treat destination as a file, atomic rename). BSD mv has no
# -T, so route any -T / --no-target-directory invocation to the Linuxulator's
# GNU mv, which operates on the native paths correctly. All other mv calls go
# to the native BSD mv unchanged.
#
# Install as ~/.local/share/remote-shim/mv (mode 755).

for arg in "$@"; do
    case "$arg" in
        -T|-Tf|-fT|--no-target-directory)
            exec /compat/linux/usr/bin/mv "$@" ;;
    esac
done

exec /bin/mv "$@"
MV_SHIM
    chmod 755 "${SHIM_DIR}/mv"
    ok "mv shim installed"
fi

# --- sh: Qoder 0.6.8+ transfers a missing runtime component from the desktop
#     by running `sh -c '<receiver script>' -- <sha256> <size> <config-dir>`
#     over SSH (script text inline, tarball on stdin). It relies on the POSIX
#     rule that the first operand after the -c command string is $0 (here
#     "--") and the rest are $1..; the receiver runs `set -u` and reads $3.
#     FreeBSD's sh instead treats "--" as end-of-options and discards it,
#     shifting every operand by one, so $3 is unset and the receiver dies with
#     "<sha256>: 3: parameter not set" (RUNTIME_UPLOAD_FAILED). bash and dash
#     do not do this. The shim restores POSIX semantics for exactly that
#     invocation shape by re-execing the real sh with an extra "--" operand;
#     a bare `sh` keeps its command name for the uname shim, and every other
#     call passes straight through to /bin/sh.
if [ -f "${SHIM_DIR}/sh" ] && grep -q 'exec -a sh' "${SHIM_DIR}/sh"; then
    ok "sh shim already present"
else
    backup_if_present "${SHIM_DIR}/sh"
    cat > "${SHIM_DIR}/sh" <<'SH_SHIM'
#!/bin/sh
#
# sh shim for the Qoder Desktop remote runtime upload relay on FreeBSD.
#
# Qoder 0.6.8+ transfers a missing runtime component from the desktop to the
# host by running, over SSH:
#
#   sh -c '<receiver script>' -- <sha256> <size> <config-dir>
#
# and piping the component tarball to the script's stdin. It relies on the
# POSIX operand rule for sh -c: the first operand after the command string
# becomes $0 (here the literal "--") and the rest become $1, $2, $3. The
# receiver script runs "set -u" and reads $3 (the config dir).
#
# FreeBSD's sh treats "--" as end-of-options and discards it instead, so the
# operands shift by one: $0=<sha256>, $1=<size>, $2=<config-dir>, $3 unset.
# The receiver then dies with "<sha256>: 3: parameter not set" and the client
# reports RUNTIME_UPLOAD_FAILED. bash and dash do not have this behavior.
#
# For exactly this invocation shape the shim restores POSIX semantics by
# re-execing the real /bin/sh with an extra "--" operand: FreeBSD's sh turns
# the first "--" into end-of-options and the second into $0, leaving the
# caller's arguments at $1, $2, $3 exactly as on Linux.
#
# A bare `sh` reading its script from stdin keeps "sh" as its command name:
# the uname shim recognizes the VS Code Remote-SSH bootstrap by that name.
# bash -p ignores BASH_ENV. Every other invocation goes to /bin/sh unchanged.

if [ "$1" = "-c" ] && [ "$3" = "--" ]; then
    script=$2
    shift 3
    exec /bin/sh -c "$script" -- -- "$@"
fi

if [ "$#" -eq 0 ] && [ -x /usr/local/bin/bash ]; then
    exec /usr/local/bin/bash -p -c 'exec -a sh /bin/sh'
fi

exec /bin/sh "$@"
SH_SHIM
    chmod 755 "${SHIM_DIR}/sh"
    ok "sh shim installed"
fi

# ---------------------------------------------------------------------------
# 3. PATH hook (non-interactive SSH must see the shim dir first). The name sorts
#    after 10-vscode-shim.fish so this directory ends up ahead of the older one.
# ---------------------------------------------------------------------------
echo "PATH hook:"
LOGIN_SHELL="$(getent passwd "$(id -u)" 2>/dev/null | cut -d: -f7 || true)"
if [ "${LOGIN_SHELL}" = "/usr/local/bin/fish" ] || [ "${SHELL:-}" = "/usr/local/bin/fish" ]; then
    FISH_HOOK="${HOME}/.config/fish/conf.d/10-z-remote-shim.fish"
    if [ -f "${FISH_HOOK}" ] && grep -q "remote-shim" "${FISH_HOOK}"; then
        ok "fish PATH hook present"
    else
        mkdir -p "$(dirname "${FISH_HOOK}")"
        echo 'fish_add_path --path --prepend $HOME/.local/share/remote-shim' > "${FISH_HOOK}"
        ok "fish PATH hook created (${FISH_HOOK})"
    fi
else
    note "login shell is not fish; ensure ${SHIM_DIR} is first in PATH for"
    note "non-interactive SSH (e.g. export PATH=\"${SHIM_DIR}:\$PATH\" atop ~/.bashrc)"
fi

# ---------------------------------------------------------------------------
# 4. Live probe: reproduce Qoder's exact platform check over ssh
# ---------------------------------------------------------------------------
echo "Probe (${PROBE_USER}@${PROBE_HOST}):"
PROBE_ID="$(head -c 12 /dev/urandom | od -An -tx1 | tr -d ' \n')"
PROBE_SCRIPT='os=$(uname -s); mach=$(uname -m); libc=$(getconf GNU_LIBC_VERSION 2>/dev/null || true); printf "os=%s mach=%s libc=%s\n" "$os" "$mach" "$libc"'
RESULT=$(printf '%s\n' "${PROBE_SCRIPT}" |
    ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=10 \
        "${PROBE_USER}@${PROBE_HOST}" "sh -s -- ${PROBE_ID} .qoder" 2>/dev/null || true)
case "${RESULT}" in
    "os=Linux mach=x86_64 libc=glibc "*|"os=Linux mach=amd64 libc=glibc "*)
        ok "probe reports ${RESULT}" ;;
    "")
        fail "probe returned nothing (key auth for ssh ${PROBE_USER}@${PROBE_HOST}?)" ;;
    *)
        fail "probe reports '${RESULT}'; Qoder needs Linux/x86_64/glibc (shim not first in PATH?)" ;;
esac

# The 0.6.8+ runtime host probes libc through an intermediate shell, so the
# getconf shim must recognize the Qoder marker in the process ancestry, not
# just the immediate parent. This probe reproduces that shape: a generic
# "sh -c ... libc-probe ..." shell between getconf and a marked ancestor (the
# .qoder/remote/ path stands in for the runtime host's node process).
PROBE2=$(ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=10 \
    "${PROBE_USER}@${PROBE_HOST}" \
    "sh -c 'sh -c \"getconf GNU_LIBC_VERSION 2>/dev/null | cat\" libc-probe x64' .qoder/remote/probe" \
    2>/dev/null || true)
case "${PROBE2}" in
    glibc\ *)
        ok "ancestry probe reports ${PROBE2}" ;;
    "")
        fail "ancestry probe returned nothing (key auth for ssh ${PROBE_USER}@${PROBE_HOST}?)" ;;
    *)
        fail "ancestry probe returned '${PROBE2}'; the getconf shim is not ancestry-aware (0.6.8+ handshake would fail)" ;;
esac

echo ""
echo "Host is ready for Qoder Desktop remote SSH."
echo "Next: add/connect the host in Qoder Desktop (it auto-installs the runtime)."
echo "Optional: pre-seed the runtime with 'update-qoder-runtime' for an instant first connect."