#!/bin/sh
#
# setup-freebsd-cline-remote - Prepare a FreeBSD host for Cline Desktop's SSH
# remote mode AND build/stage a native FreeBSD helper (skill: setup-freebsd-cline)
#
# One script, five jobs:
#   1. Host prerequisites: a uname shim that answers Cline's platform probe
#      with Linux/x86_64, its non-interactive-SSH PATH hook, and /bin/bash.
#   2. Native build: check out github.com/cline/cline at the CLI release tag
#      matching the helper Cline Desktop ships, build it with the repo's own
#      Bun pipeline for bun-freebsd-x64, and re-stamp the ELF ABI tag to this
#      host's __FreeBSD_version (Bun's published FreeBSD runtime is built on
#      14.3, so an as-built artifact says "for FreeBSD 14.3" on a 15.1 host).
#      The interactive TUI needs OpenTUI's native library, which is not
#      published for FreeBSD: the script builds libopentui.so from the
#      opentui release matching the CLI's pinned @opentui/core (two-line
#      build.zig patch adds the freebsd zig targets), teaches the installed
#      resolver about freebsd, and stages a local @opentui/core-freebsd-*
#      package so `bun build --compile` embeds it like every other platform.
#   3. Staging: replace the helper the app actually
#      executes - ~/.cline/remote/cline-linux-x64-<sha256:16> - with the
#      native binary, atomically, keeping the Linux ELF as *.linux-elf.
#   4. Entry points: re-point the ~/bin/cline symlink (and any sibling
#      ~/bin/<name> symlink into ~/.cline/remote) at the helper just staged.
#      The hash in the helper's name IS the helper's sha256, so it changes on
#      every Cline Desktop update; without this step the command dangles after
#      each update. `update-cline` is a thin wrapper that re-runs this step.
#   5. Verification: staged helpers must be FreeBSD ELFs reporting the exact
#      version and ABI, the app's exact `hub ensure` launch command must
#      bring the loopback hub up, and `cline -i` under a pty must not print
#      opentui's "not supported" error.
#
# Why staging by hash name matters: Cline Desktop resolves the helper on the
# CLIENT (CLINE_REMOTE_HELPER_BINARY, CLINE_REMOTE_HELPER_DIRECTORY, or
# <app exec dir>/remote-helpers/cline-<platform-arch>), then uploads it to the
# remote as cline-<platform>-<arch>-<first 16 hex of the helper's sha256>.
# installHelper() skips the upload when that exact remote path already exists
# and is executable - which is what makes this swap stick. A native binary
# dropped at ~/.cline/remote/cline-x86_64-unknown-linux-gnu (the client-side
# lookup name) is inert: the app never executes that path.
#
# Version handling:
#   Exact pin:  setup-freebsd-cline-remote 3.0.74
#   Auto:       setup-freebsd-cline-remote
#       Reads the version from the helper Cline Desktop staged in
#       ~/.cline/remote/ (connect once first), falling back to the newest
#       cli-v* tag on GitHub if nothing is staged. CLI releases are tagged
#       cli-v<version> in github.com/cline/cline.
#
# Usage:
#   setup-freebsd-cline-remote.sh [-f] [--host HOST] [--user USER]
#                                 [--abi VERSION] [--build-only] [--restore-linux]
#                                 [VERSION]
#     -f, --force        Rebuild even if this version is already staged.
#     --host HOST        Probe target (default: 127.0.0.1, i.e. self-ssh).
#     --user USER        Probe user (default: current user).
#     --abi VERSION      __FreeBSD_version to stamp (default: kern.osreldate).
#     --build-only       Build + stamp only; do not touch ~/.cline/remote.
#     --restore-linux    Put the saved Linux helpers back (*.linux-elf) and exit.
#     VERSION            Exact CLI version to build (default: auto-detect).
#
# Requirements: git, curl, perl, python3, bun 1.4+ (native FreeBSD build),
# zig (version must match the opentui tag's SUPPORTED_ZIG_VERSIONS, checked
# at runtime), ~3 GB free for the source tree + node_modules plus ~1 GB for
# the opentui checkout. CLINE_SRC_DIR overrides the checkout location
# (default ~/Documents/Code/cline-cli). Keep it on a roomy dataset:
# freebsd-dev1's / runs close to full, so do not override it onto / or /tmp.
# CLINE_FREEBSD_CACHE overrides where opentui is checked out and built
# (default ~/.cache/cline-freebsd). If zig or the OpenTUI build is missing
# the script still builds/stages the helper - the hub path works without
# OpenTUI; only the interactive TUI needs it.
#
# The helper scripts must sit next to this one (install all of scripts/):
#   opentui-build-zig-freebsd.patch        freebsd zig targets, opentui 0.4.x
#   opentui-native-build-zig-freebsd-v05.patch   same, opentui 0.5.x+ layout
#   patch-opentui-core-resolver.py         teaches the installed @opentui/core
#                                          resolver about freebsd packages
#   make-opentui-freebsd-package.sh        stages @opentui/core-freebsd-<arch>
#
# Idempotent. Re-run it after every Cline Desktop update: the app uploads a
# freshly hashed Linux helper, and this script re-stages the native build
# (rebuilding if the CLI version changed).
#

set -eu

REPO="https://github.com/cline/cline"
SRC="${CLINE_SRC_DIR:-$HOME/Documents/Code/cline-cli}"
REMOTE_DIR="$HOME/.cline/remote"
SHIM_DIR="${HOME}/.local/share/remote-shim"
SHIM="${SHIM_DIR}/uname"
MARKER=CLINE_REMOTE_INSPECT_V1
BUILD_MARKER="$SRC/.native-built-version"
DEPS_MARKER="$SRC/.native-deps-version"
ABI_MARKER="$SRC/.native-abi-tag"
OTUI_MARKER="$SRC/.native-opentui-version"
SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
OPENTUI_CACHE="${CLINE_FREEBSD_CACHE:-$HOME/.cache/cline-freebsd}"
OPENTUI_REPO="https://github.com/anomalyco/opentui.git"
DEPS_JUST_INSTALLED=0
# CLI entry points repointed at the staged helper (step 8). Space-separated
# absolute paths; the regular ~/bin/cline link is always considered.
ENTRY_LINKS="${CLINE_ENTRY_LINKS:-$HOME/bin/cline}"
# Host arch in the vocabulary npm platform packages use.
case "$(uname -m)" in
    amd64|x86_64) OTUI_ARCH=x64 ;;
    aarch64|arm64) OTUI_ARCH=arm64 ;;
    *) OTUI_ARCH="" ;;
esac

VERSION=""
FORCE=0
PROBE_HOST="127.0.0.1"
PROBE_USER="$(id -un)"
ABI_TAG="$(sysctl -n kern.osreldate 2>/dev/null || echo 1501000)"
BUILD_ONLY=0
RESTORE_LINUX=0
SKIP_BUILD=0
FAILURES=0

fail() {
    echo "  FAIL: $*" >&2
    FAILURES=$((FAILURES + 1))
}

die() {
    echo "ERROR: $*" >&2
    exit 1
}

ok() {
    echo "  ok: $*"
}

while [ $# -gt 0 ]; do
    case "$1" in
        -f|--force) FORCE=1 ;;
        --host)
            [ $# -ge 2 ] || die "--host requires an argument"
            PROBE_HOST="$2"; shift ;;
        --user)
            [ $# -ge 2 ] || die "--user requires an argument"
            PROBE_USER="$2"; shift ;;
        --abi)
            [ $# -ge 2 ] || die "--abi requires an argument"
            ABI_TAG="$2"; shift ;;
        --build-only) BUILD_ONLY=1 ;;
        --restore-linux) RESTORE_LINUX=1 ;;
        -h|--help)
            sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'
            exit 0 ;;
        -*) die "unknown option: $1" ;;
        *)
            [ -z "${VERSION}" ] || die "unexpected argument: $1"
            case "$1" in
                [0-9]*.[0-9]*.[0-9]*) VERSION="$1" ;;
                *) die "VERSION must look like 3.0.74 (got: $1)" ;;
            esac ;;
    esac
    shift
done

# Helpers staged by the app are cline-linux-x64-<sha256:16> (plus, in older
# layouts, the client-side lookup name cline-x86_64-unknown-linux-gnu).
# *.linux-elf are this script's backups and must never be staged over.
staged_helpers() {
    {
        find "${REMOTE_DIR}" -maxdepth 1 -type f -name 'cline-linux-x64-*' \
            ! -name '*.linux-elf' ! -name '*.new.*' 2>/dev/null || true
        [ -f "${REMOTE_DIR}/cline-x86_64-unknown-linux-gnu" ] &&
            echo "${REMOTE_DIR}/cline-x86_64-unknown-linux-gnu"
    } | sort -u
}

helper_version() {
    "$1" --version 2>/dev/null | head -1
}

is_linux_elf() {
    [ -f "$1" ] && file "$1" 2>/dev/null | grep -q 'GNU/Linux'
}

is_freebsd_elf() {
    [ -f "$1" ] && file "$1" 2>/dev/null | grep -q 'FreeBSD'
}

abi_of() {
    elfdump -n "$1" 2>/dev/null |
        sed -n 's/^[[:space:]]*FreeBSD \([0-9][0-9]*\) (NT_FREEBSD_ABI_TAG)$/\1/p' |
        head -1
}

# Re-stamp the NT_FREEBSD_ABI_TAG note. Bun's FreeBSD runtime (and therefore
# every `bun build --compile` artifact made with it) is linked on 14.3, so the
# note describes the toolchain, not this host. The kernel and ld-elf.so ignore
# the note; it is build metadata (what `file` prints as "for FreeBSD 14.3").
# Anchoring on the full note header (namesz=8, descsz=4, type=1, "FreeBSD\0")
# avoids the many plain "FreeBSD" strings inside the embedded Bun runtime.
restamp_abi() {
    bin=$1
    want=$2
    CLINE_ABI_TAG_WANT="${want}" perl -0777 -pi -e '
        my $note = "\x08\x00\x00\x00\x04\x00\x00\x00\x01\x00\x00\x00FreeBSD\x00";
        my $i = index($_, $note);
        die "NT_FREEBSD_ABI_TAG note not found in $ARGV\n" if $i < 0;
        substr($_, $i + length($note), 4, pack("V", $ENV{CLINE_ABI_TAG_WANT}));
    ' "${bin}"
}

# Back up the app's Linux helper (once) and atomically replace the path the
# app executes. install(1) can write the new binary; the rename swaps the
# inode, so a helper that is currently running is not truncated (FreeBSD
# refuses write-open on running executables: ETXTBSY).
stage_helper() {
    src=$1
    path=$2
    if is_linux_elf "${path}"; then
        if [ ! -f "${path}.linux-elf" ]; then
            cp -p "${path}" "${path}.linux-elf"
            ok "kept the app's Linux helper as $(basename "${path}").linux-elf"
        fi
    fi
    tmp="${path}.new.$$"
    install -m 755 "${src}" "${tmp}"
    mv -f "${tmp}" "${path}"
}

# ---------------------------------------------------------------------------
# --restore-linux: put the app's own Linux helpers back and stop here.
# ---------------------------------------------------------------------------
if [ "${RESTORE_LINUX}" -eq 1 ]; then
    echo "Restoring the app's Linux helpers:"
    RESTORED=0
    for bak in "${REMOTE_DIR}"/cline-*.linux-elf; do
        [ -f "${bak}" ] || continue
        target="${bak%.linux-elf}"
        tmp="${target}.new.$$"
        install -m 755 "${bak}" "${tmp}"
        mv -f "${tmp}" "${target}"
        ok "restored $(basename "${target}") from $(basename "${bak}")"
        RESTORED=$((RESTORED + 1))
    done
    [ "${RESTORED}" -gt 0 ] || die "no *.linux-elf backups found in ${REMOTE_DIR}"
    echo ""
    echo "Disconnect and reconnect Cline Desktop to start the Linux helper again."
    exit 0
fi

# ---------------------------------------------------------------------------
# 1. Host prerequisites
# ---------------------------------------------------------------------------
echo "Host:"
echo "  FreeBSD $(uname -K) ($(uname -m)), ABI stamp target ${ABI_TAG}"

# /bin/bash: the app launches the helper through it. A native ELF also runs
# if present, but the app's command is `bash -c`, so the symlink stays.
if [ -e /bin/bash ]; then
    ok "/bin/bash present"
elif [ -x /usr/local/bin/bash ]; then
    if doas ln -s /usr/local/bin/bash /bin/bash 2>/dev/null; then
        ok "/bin/bash -> /usr/local/bin/bash"
    else
        fail "could not create /bin/bash symlink (needs doas: ln -s /usr/local/bin/bash /bin/bash)"
    fi
else
    fail "no /bin/bash and no /usr/local/bin/bash (doas pkg install -y bash)"
fi

# Linuxulator: no longer needed for the probe or for a native helper, but it
# is what the app's own Linux fallback helper runs on.
if ! kldstat 2>/dev/null | grep -qw linux64; then
    echo "  note: linux64 not loaded; only needed for the app's Linux fallback helper"
fi

install_shim() {
    mkdir -p "${SHIM_DIR}"
    cat > "${SHIM}" <<'SHIM'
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
SHIM
    chmod 755 "${SHIM}"
}

# Append-only registration: keep every existing pattern verbatim, add only ours.
register_pattern() {
    patterns="${SHIM_DIR}/uname.patterns"
    touch "${patterns}"
    grep -qxF "$1" "${patterns}" || printf '%s\n' "$1" >> "${patterns}"
}

if [ -f "${SHIM}" ] && grep -q 'uname.patterns' "${SHIM}"; then
    ok "generic uname shim present"
else
    [ -f "${SHIM}" ] && cp -p "${SHIM}" "${SHIM}.bak-$(date +%Y%m%d)" 2>/dev/null || true
    install_shim
    ok "uname shim installed at ${SHIM}"
fi
register_pattern "*${MARKER}*"
ok "registered probe pattern *${MARKER}*"

# PATH hook: fish's config.fish is interactive-only and Cline's ssh commands
# are not; conf.d snippets are always sourced. The name sorts after
# 10-vscode-shim.fish so this directory ends up ahead of the older one.
if [ "$(getent passwd "$(id -u)" 2>/dev/null | cut -d: -f7)" = "/usr/local/bin/fish" ] \
    || [ "${SHELL:-}" = "/usr/local/bin/fish" ]; then
    FISH_HOOK="${HOME}/.config/fish/conf.d/10-z-remote-shim.fish"
    if [ -f "${FISH_HOOK}" ] && grep -q "remote-shim" "${FISH_HOOK}"; then
        ok "fish PATH hook present"
    else
        mkdir -p "$(dirname "${FISH_HOOK}")"
        echo 'fish_add_path --path --prepend $HOME/.local/share/remote-shim' > "${FISH_HOOK}"
        ok "fish PATH hook created (${FISH_HOOK})"
    fi
else
    echo "  note: login shell is not fish; ensure ${SHIM_DIR} is first in PATH"
    echo "        for non-interactive SSH sessions"
fi

# The app's exact probe, end to end, over ssh (self-ssh by default).
echo "Probe (${PROBE_USER}@${PROBE_HOST}):"
PROBE_SCRIPT="printf \"\\000${MARKER}\\000%s\\000%s\\000%s\\000\" \"\$(uname -s)\" \"\$(uname -m)\" \"\$HOME\""
PAYLOAD=$(ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=10 \
    "${PROBE_USER}@${PROBE_HOST}" "sh -c '${PROBE_SCRIPT}'" 2>/dev/null |
    perl -pe 's/\x00/|/g' || true)
RESULT=$(printf '%s' "${PAYLOAD}" |
    perl -ne "if (/^\|${MARKER}\|([^|]*)\|([^|]*)\|([^|]*)\|\z/) { print \"\$1/\$2\" }")
case "${RESULT}" in
    Linux/x86_64|Linux/amd64|Linux/x64)
        ok "probe reports ${RESULT}" ;;
    "")
        fail "probe returned no parseable payload (raw: ${PAYLOAD:-<empty>})"
        echo "  hint: key auth for ssh ${PROBE_USER}@${PROBE_HOST} (the shim needs no Linuxulator)" >&2 ;;
    *)
        fail "probe reports ${RESULT}; Cline needs Linux/x86_64 (shim not first in PATH?)" ;;
esac

# ---------------------------------------------------------------------------
# 2. Resolve the target version
# ---------------------------------------------------------------------------
echo "Version:"
HELPERS=$(staged_helpers || true)
FIRST_HELPER=$(printf '%s\n' "${HELPERS}" | sed -n '1p')

if [ -z "${VERSION}" ] && [ -n "${FIRST_HELPER}" ]; then
    STAGED_VERSION=$(helper_version "${FIRST_HELPER}" || true)
    if [ -n "${STAGED_VERSION}" ]; then
        VERSION="${STAGED_VERSION}"
        echo "  auto-detected ${VERSION} from $(basename "${FIRST_HELPER}")"
    fi
fi
if [ -z "${VERSION}" ]; then
    echo "  no helper staged; falling back to the newest cli-v* tag on GitHub"
    VERSION=$(git ls-remote --tags "${REPO}" 2>/dev/null |
        sed -n 's|.*refs/tags/cli-v\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)$|\1|p' |
        sort -t. -k1,1n -k2,2n -k3,3n | tail -1)
    [ -n "${VERSION}" ] || die "could not resolve a CLI version"
    echo "  using newest release tag: ${VERSION}"
    [ -n "${FIRST_HELPER}" ] || echo "  (connect Cline Desktop once to stage its helper, then re-run to swap in the native build)"
fi
TAG="cli-v${VERSION}"

if [ "${BUILD_ONLY}" -eq 0 ] && [ -z "${HELPERS}" ]; then
    echo ""
    echo "No helper in ${REMOTE_DIR} yet."
    echo "Connect Cline Desktop to this host once (it uploads its Linux helper),"
    echo "then re-run this script to replace that helper with the native build."
    [ "${FAILURES}" -eq 0 ] || exit 1
    exit 0
fi

# Already staged and matching (version + ABI on every helper)? Skip the build.
if [ "${FORCE}" -eq 0 ] && [ -n "${HELPERS}" ] \
    && [ "$(cat "${BUILD_MARKER}" 2>/dev/null)" = "${VERSION}" ] \
    && [ "$(cat "${ABI_MARKER}" 2>/dev/null)" = "${ABI_TAG}" ]; then
    ALL_OK=1
    # Helpers built before OpenTUI support carried no .native-opentui-version
    # marker; force one rebuild so the staged binary gets the TUI. The marker
    # ends in the npm arch ("0.4.3-x64", or "none-x64" when OpenTUI could not
    # be built - install zig and rerun with -f to retry).
    if [ -n "${OTUI_ARCH}" ]; then
        case "$(cat "${OTUI_MARKER}" 2>/dev/null)" in
            *-"${OTUI_ARCH}") ;;
            *) ALL_OK=0 ;;
        esac
    fi
    OLDIFS=$IFS
    IFS='
'
    for h in ${HELPERS}; do
        is_freebsd_elf "${h}" || ALL_OK=0
        [ "$(helper_version "${h}")" = "${VERSION}" ] || ALL_OK=0
        [ "$(abi_of "${h}")" = "${ABI_TAG}" ] || ALL_OK=0
    done
    IFS=$OLDIFS
    if [ "${ALL_OK}" -eq 1 ]; then
        ok "native helper ${VERSION} with ABI ${ABI_TAG} already staged (use -f to rebuild)"
        SKIP_BUILD=1
    fi
fi

if [ "${SKIP_BUILD}" -eq 0 ]; then

# ---------------------------------------------------------------------------
# 3. Source tree
# ---------------------------------------------------------------------------
echo "Source tree:"
if [ -d "${SRC}/.git" ] && git -C "${SRC}" remote get-url origin 2>/dev/null | grep -q "cline/cline"; then
    CURRENT_TAG=$(git -C "${SRC}" describe --tags --exact-match 2>/dev/null || true)
    if [ "${CURRENT_TAG}" = "${TAG}" ]; then
        ok "existing checkout is at ${TAG}"
    else
        echo "  fetching ${TAG} into existing tree (was: ${CURRENT_TAG:-unknown}) ..."
        git -C "${SRC}" fetch --depth 1 origin "refs/tags/${TAG}:refs/tags/${TAG}"
        git -C "${SRC}" checkout -f -q "refs/tags/${TAG}"
        ok "checked out ${TAG}"
    fi
else
    for tool in git curl bun perl; do
        command -v "${tool}" >/dev/null 2>&1 || die "required tool not found: ${tool}"
    done
    rm -rf "${SRC}"
    mkdir -p "$(dirname "${SRC}")"
    git clone --depth 1 --branch "${TAG}" "${REPO}" "${SRC}"
    ok "cloned ${TAG}"
fi
CHECKOUT_VERSION=$(sed -n 's/.*"version": "\([^"]*\)".*/\1/p' "${SRC}/apps/cli/package.json" | head -1)
[ "${CHECKOUT_VERSION}" = "${VERSION}" ] ||
    die "checkout reports version ${CHECKOUT_VERSION}, expected ${VERSION}"
ok "apps/cli version is ${CHECKOUT_VERSION}"

# Local-only build patches (idempotent; a fresh checkout re-patches).
if ! grep -q 'os: "freebsd"' "${SRC}/apps/cli/script/build.ts"; then
    sed -i.bak 's|{ os: "win32", arch: "arm64" },|{ os: "win32", arch: "arm64" },\
	{ os: "freebsd", arch: "x64" },|' "${SRC}/apps/cli/script/build.ts" ||
        die "could not patch the build matrix"
    ok "patched build matrix: added the freebsd target"
fi
WEBVIEW="${SRC}/apps/cline-hub/src/webview"
if grep -q 'plugin-react-swc' "${WEBVIEW}/vite.config.ts" 2>/dev/null; then
    (
        cd "${WEBVIEW}"
        bun add -d "@vitejs/plugin-react@^4.3.0" >/dev/null 2>&1
        sed -i.bak 's|@vitejs/plugin-react-swc|@vitejs/plugin-react|' vite.config.ts
    ) || die "could not patch the webview build"
    ok "patched webview build: babel react plugin (no @swc/core on FreeBSD)"
fi

# ---------------------------------------------------------------------------
# 4. Dependencies + build
# ---------------------------------------------------------------------------
echo "Dependencies:"
if [ -d "${SRC}/node_modules" ] && [ "$(cat "${DEPS_MARKER}" 2>/dev/null)" = "${VERSION}" ]; then
    ok "node_modules present for ${VERSION}"
else
    echo "  bun install (postinstall scripts skipped: grpc-tools has no FreeBSD build) ..."
    rm -rf "${SRC}/node_modules"
    if ! (cd "${SRC}" && bun install --ignore-scripts 2>&1 | tail -4); then
        echo "  install failed; clearing the bun cache and retrying once ..."
        rm -rf "${SRC}/node_modules" "${HOME}/.bun/install/cache"
        (cd "${SRC}" && bun install --ignore-scripts 2>&1 | tail -4) ||
            die "bun install failed"
    fi
    echo "${VERSION}" > "${DEPS_MARKER}"
    DEPS_JUST_INSTALLED=1
    ok "dependencies installed"
fi

# ---------------------------------------------------------------------------
# 4a. OpenTUI native library (interactive TUI)
# ---------------------------------------------------------------------------
# @opentui/core resolves a per-platform native package; none is published
# for FreeBSD, so the stock resolver throws "opentui is not supported on the
# current platform: freebsd-x64" as soon as the TUI loads. Build
# libopentui.so from the opentui tag matching the pinned @opentui/core
# (the two-line build.zig patch adds the freebsd zig targets), patch the
# installed resolver to look up @opentui/core-freebsd-<arch>, and stage that
# package in node_modules so `bun build --compile` embeds it like the
# platforms OpenTUI ships. Failure here is not fatal: the hub path Cline
# Desktop's remote mode uses never loads OpenTUI.
echo "OpenTUI (interactive TUI):"
OTUI_READY=0
OTUI_VER=$(sed -n 's/.*"@opentui\/core": *"[^0-9"]*\([0-9][0-9.]*\)".*/\1/p' \
    "${SRC}/apps/cli/package.json" | head -1)
OTUI_PKG_DIR="${SRC}/node_modules/@opentui/core-freebsd-${OTUI_ARCH}"

if [ -z "${OTUI_VER}" ]; then
    echo "  note: apps/cli does not pin @opentui/core; skipping"
elif [ -z "${OTUI_ARCH}" ]; then
    echo "  note: unhandled arch $(uname -m); the TUI will stay unsupported"
elif [ "${DEPS_JUST_INSTALLED}" -eq 0 ] \
    && [ "$(cat "${OTUI_MARKER}" 2>/dev/null)" = "${OTUI_VER}-${OTUI_ARCH}" ] \
    && [ -f "${OTUI_PKG_DIR}/libopentui.so" ] \
    && grep -rq "core-freebsd-${OTUI_ARCH}" \
        "${SRC}"/node_modules/.bun/@opentui+core@*/node_modules/@opentui/core/*.js 2>/dev/null; then
    ok "@opentui/core ${OTUI_VER}: freebsd ${OTUI_ARCH} library already staged"
    OTUI_READY=1
elif ! command -v zig >/dev/null 2>&1; then
    echo "  note: zig not found; the TUI will stay unsupported (install the"
    echo "        zig release pinned in opentui v${OTUI_VER}'s build.zig)"
elif ! command -v python3 >/dev/null 2>&1; then
    echo "  note: python3 not found; needed to patch the installed resolver"
else
    OTUI_SRC="${OPENTUI_CACHE}/opentui-v${OTUI_VER}"
    if [ ! -d "${OTUI_SRC}/.git" ]; then
        echo "  cloning opentui v${OTUI_VER} ..."
        rm -rf "${OTUI_SRC}"
        mkdir -p "${OPENTUI_CACHE}"
        git clone --depth 1 --branch "v${OTUI_VER}" "${OPENTUI_REPO}" "${OTUI_SRC}" ||
            echo "  note: opentui clone failed; the TUI will stay unsupported"
    fi
    OTUI_ZIG_DIR=""
    OTUI_PATCH=""
    if [ -d "${OTUI_SRC}/.git" ]; then
        # opentui moved its native code between releases: 0.4.x keeps it in
        # packages/core/src/zig, 0.5.x+ in packages/native (vendored zig deps).
        if [ -f "${OTUI_SRC}/packages/core/src/zig/build.zig" ]; then
            OTUI_ZIG_DIR="${OTUI_SRC}/packages/core/src/zig"
            OTUI_PATCH="${SCRIPT_DIR}/opentui-build-zig-freebsd.patch"
        elif [ -f "${OTUI_SRC}/packages/native/build.zig" ]; then
            OTUI_ZIG_DIR="${OTUI_SRC}/packages/native"
            OTUI_PATCH="${SCRIPT_DIR}/opentui-native-build-zig-freebsd-v05.patch"
        fi
    fi
    if [ -z "${OTUI_ZIG_DIR}" ]; then
        echo "  note: no build.zig found in ${OTUI_SRC}; unknown opentui layout"
    else
        OTUI_ZIG_WANT=$(sed -n 's/.*minor = \([0-9]*\), .*patch = \([0-9]*\).*/0.\1.\2/p' \
            "${OTUI_ZIG_DIR}/build.zig" | head -1)
        OTUI_ZIG_HAVE=$(zig version 2>/dev/null || echo "?")
        [ "${OTUI_ZIG_HAVE}" = "${OTUI_ZIG_WANT}" ] ||
            echo "  note: zig ${OTUI_ZIG_HAVE} vs pinned ${OTUI_ZIG_WANT}; build may fail"
        if ! grep -q 'freebsd' "${OTUI_ZIG_DIR}/build.zig"; then
            git -C "${OTUI_SRC}" apply "${OTUI_PATCH}" ||
                echo "  note: could not apply ${OTUI_PATCH##*/}"
        fi
        grep -q 'freebsd' "${OTUI_ZIG_DIR}/build.zig" || OTUI_ZIG_DIR=""
    fi
    OTUI_SO=""
    if [ -n "${OTUI_ZIG_DIR}" ]; then
        if [ -f "${OTUI_SRC}/packages/native/scripts/prepare-zig-deps.sh" ]; then
            (cd "${OTUI_SRC}/packages/native" && sh scripts/prepare-zig-deps.sh) ||
                echo "  note: prepare-zig-deps.sh failed"
        fi
        echo "  zig build -Doptimize=ReleaseFast (${OTUI_ZIG_DIR##*/opentui/}) ..."
        (cd "${OTUI_ZIG_DIR}" && zig build -Doptimize=ReleaseFast) ||
            echo "  note: zig build failed; the TUI will stay unsupported"
        # Prefer the canonical lib/<target>/ output over .zig-cache copies.
        OTUI_SO=$(find "${OTUI_ZIG_DIR}/lib" -name 'libopentui.so' 2>/dev/null | head -1)
        [ -n "${OTUI_SO}" ] ||
            OTUI_SO=$(find "${OTUI_ZIG_DIR}" -name 'libopentui.so' -path '*freebsd*' 2>/dev/null | head -1)
    fi
    if [ -n "${OTUI_SO}" ]; then
        python3 "${SCRIPT_DIR}/patch-opentui-core-resolver.py" "${SRC}" "${OTUI_ARCH}" &&
            sh "${SCRIPT_DIR}/make-opentui-freebsd-package.sh" \
                "${SRC}" "${OTUI_SO}" "${OTUI_VER}" "${OTUI_ARCH}" &&
            echo "${OTUI_VER}-${OTUI_ARCH}" > "${OTUI_MARKER}" &&
            OTUI_READY=1
        if [ "${OTUI_READY}" -eq 1 ]; then
            ok "staged @opentui/core-freebsd-${OTUI_ARCH} (${OTUI_SO##*/lib/})"
        else
            echo "  note: OpenTUI staging failed; the TUI will stay unsupported"
        fi
    fi
fi
# Record the outcome so the staged-helper skip check knows this build's TUI
# state; "<ver>-<arch>" success, "none-<arch>" means OpenTUI could not be
# built this run (install zig / fix the noted step and re-run with -f).
if [ "${OTUI_READY}" -eq 0 ] && [ -n "${OTUI_ARCH}" ]; then
    echo "${OTUI_VER:-none}-${OTUI_ARCH}" > "${OTUI_MARKER}" 2>/dev/null || true
fi

echo "Build:"
echo "  bun $(bun --version), target bun-freebsd-x64, repo pipeline apps/cli/script/build.ts --single"
if ! (cd "${SRC}/apps/cli" && bun script/build.ts --single 2>&1 | tail -15); then
    die "build failed (see output above)"
fi
BINARY="${SRC}/apps/cli/dist/cli-freebsd-x64/bin/cline"
[ -x "${BINARY}" ] || die "expected binary not found: ${BINARY}"
is_freebsd_elf "${BINARY}" || die "build output is not a FreeBSD ELF: $(file "${BINARY}")"
BUILT_VERSION=$(helper_version "${BINARY}")
[ "${BUILT_VERSION}" = "${VERSION}" ] ||
    die "binary reports ${BUILT_VERSION}, expected ${VERSION}"
ok "native binary built and smoke-tested: ${BUILT_VERSION}"
else
    BINARY="${SRC}/apps/cli/dist/cli-freebsd-x64/bin/cline"
    [ -x "${BINARY}" ] || die "no built binary at ${BINARY}; re-run with -f"
    ok "build skipped; using the existing ${BINARY}"
fi

# ---------------------------------------------------------------------------
# 5. Fix the ABI stamp
# ---------------------------------------------------------------------------
# The artifact inherits Bun's FreeBSD skeleton, which is linked on 14.3, so a
# freshly built binary says "for FreeBSD 14.3" on this 15.1 host. Re-stamp the
# note to the host's __FreeBSD_version so the artifact matches the system it
# is built and run on (`file`, elfdump, and any packaging tooling read it).
echo "ABI stamp:"
CURRENT_ABI=$(abi_of "${BINARY}")
if [ "${CURRENT_ABI}" = "${ABI_TAG}" ]; then
    ok "NT_FREEBSD_ABI_TAG already ${ABI_TAG}"
else
    restamp_abi "${BINARY}" "${ABI_TAG}" || die "could not re-stamp the ABI note"
    STAMPED_ABI=$(abi_of "${BINARY}")
    [ "${STAMPED_ABI}" = "${ABI_TAG}" ] ||
        die "ABI re-stamp failed: elfdump reports ${STAMPED_ABI:-none}, wanted ${ABI_TAG}"
    ok "NT_FREEBSD_ABI_TAG ${CURRENT_ABI:-none} -> ${STAMPED_ABI} ($(uname -s) $(uname -K))"
fi
echo "${ABI_TAG}" > "${ABI_MARKER}"
file "${BINARY}" | sed 's/^/  /'

# ---------------------------------------------------------------------------
# 6. Stage over the helper the app actually executes
# ---------------------------------------------------------------------------
STAGED_PATHS=""
if [ "${BUILD_ONLY}" -eq 1 ]; then
    echo "Staging: skipped (--build-only); native binary is ${BINARY}"
else
    echo "Staging (native binary over the app's helper paths):"
    mkdir -p "${REMOTE_DIR}"
    for h in ${HELPERS}; do
        stage_helper "${BINARY}" "${h}"
        ok "$(basename "${h}") -> native ${VERSION}, ABI $(abi_of "${h}")"
        STAGED_PATHS="${STAGED_PATHS}${h}
"
    done
    echo "${VERSION}" > "${BUILD_MARKER}"
fi

# ---------------------------------------------------------------------------
# 7. Verify
# ---------------------------------------------------------------------------
if [ "${BUILD_ONLY}" -eq 0 ]; then
    echo "Verify:"
    OLDIFS=$IFS
    IFS='
'
    for h in ${STAGED_PATHS}; do
        is_freebsd_elf "${h}" || fail "$(basename "${h}") is not a FreeBSD ELF: $(file "${h}")"
        [ "$(abi_of "${h}")" = "${ABI_TAG}" ] ||
            fail "$(basename "${h}") ABI is $(abi_of "${h}"), expected ${ABI_TAG}"
        [ "$(helper_version "${h}")" = "${VERSION}" ] ||
            fail "$(basename "${h}") reports $(helper_version "${h}"), expected ${VERSION}"
    done
    IFS=$OLDIFS
    if [ "${FAILURES}" -eq 0 ]; then
        ok "staged helpers are native ${VERSION} with ABI ${ABI_TAG}"
    fi

    # The app's exact launch command, run against the staged path.
    FIRST_STAGED=$(printf '%s' "${STAGED_PATHS}" | sed -n '1p')
    echo "Live hub check ($(basename "${FIRST_STAGED}")):"
    DISC="${REMOTE_DIR}/native-check.$$"
    if /bin/bash -c "env CLINE_NO_AUTO_UPDATE=1 CLINE_HUB_LAUNCHER_CLIENT='setup-verify' CLINE_HUB_LAUNCHER_TRANSPORT=ssh '${FIRST_STAGED}' hub ensure --json --allow-port-fallback --no-connectors --login-shell-path --cwd '${HOME}' --host 127.0.0.1 --port 0 --pathname /hub --discovery-path '${DISC}'" > "${DISC}.json" 2>/dev/null; then
        HUB_URL=$(sed -n 's/.*"url": *"\([^"]*\)".*/\1/p' "${DISC}.json" | head -1)
        if [ -n "${HUB_URL}" ]; then
            ok "hub is up: ${HUB_URL}"
        else
            fail "hub ensure returned no url: $(cat "${DISC}.json")"
        fi
    else
        fail "hub ensure failed with the app's exact launch command"
    fi
    "${FIRST_STAGED}" hub stop --discovery-path "${DISC}" >/dev/null 2>&1
    rm -rf "${DISC}" "${DISC}.json" "${DISC}".instance.lock*
    ok "hub stopped"

    # Interactive TUI: the resolver's failure is instant and prints the
    # "not supported" line, while a working OpenTUI draws a full-screen UI
    # and keeps running until killed. Run under a pty for a few seconds and
    # fail only on the known signature.
    if command -v script >/dev/null 2>&1 && command -v timeout >/dev/null 2>&1; then
        echo "TUI check (cline -i under a pty):"
        TUI_OUT=$(env TERM=xterm-256color CLINE_NO_AUTO_UPDATE=1 \
            timeout 12 script -q /dev/null "${FIRST_STAGED}" -i 2>&1 || true)
        case "${TUI_OUT}" in
            *"not supported on the current platform"*)
                fail "cline -i still reports opentui unsupported on freebsd" ;;
            "") echo "  note: no output from cline -i (timeout); check manually" ;;
            *) ok "cline -i runs (opentui loaded, no platform error)" ;;
        esac
    else
        echo "  note: script(1)/timeout(1) unavailable; TUI check skipped"
    fi
fi

# ---------------------------------------------------------------------------
# 8. Entry points: re-point ~/bin/cline at the helper just staged
# ---------------------------------------------------------------------------
# The hash in the helper's filename is the helper's sha256, so it changes on
# every Cline Desktop update. Any ~/bin/<name> symlink aimed at ~/.cline/remote
# therefore dangles until it is repointed here. The app's hashed helper is the
# preferred target: it is the path the app execs and the one this script
# restages. `cline update` is deliberately not run against the staged helper -
# it would overwrite the native build with an upstream Linux artifact.
relink_entry_links() {
    LINK_DIR="${HOME}/bin"
    LINKS=""
    for l in "${LINK_DIR}/cline" ${ENTRY_LINKS}; do
        [ -L "${l}" ] || continue
        case "$(readlink "${l}" 2>/dev/null)" in
            "${REMOTE_DIR}"/*) ;;
            *) continue ;;
        esac
        # The default link is also commonly listed in CLINE_ENTRY_LINKS.
        case "${LINKS}" in
            *"${l}
"*) continue ;;
        esac
        LINKS="${LINKS}${l}
"
    done
    [ -n "${LINKS}" ] || return 0

    TARGET=$(printf '%s\n' ${HELPERS} | sed -n '1p')
    [ -n "${TARGET}" ] || return 0
    is_freebsd_elf "${TARGET}" || {
        fail "refusing to link $(basename "${LINK_DIR}")/cline: $(basename "${TARGET}") is not a FreeBSD ELF"
        return 0
    }
    warn_ver=$(helper_version "${TARGET}" 2>/dev/null || echo "?")
    for l in ${LINKS}; do
        ln -sfn "${TARGET}" "${l}"
        ok "$(basename "${l}") -> $(basename "${TARGET}") (native ${warn_ver})"
    done
}

if [ "${BUILD_ONLY}" -eq 0 ]; then
    relink_entry_links
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
echo ""
if [ "${FAILURES}" -ne 0 ]; then
    echo "${FAILURES} check(s) failed; fix the items above and re-run." >&2
    exit 1
fi
if [ "${BUILD_ONLY}" -eq 1 ]; then
    echo "Native Cline helper ${VERSION} built and stamped for ABI ${ABI_TAG}:"
    echo "  ${BINARY}"
    echo "Run again without --build-only to stage it."
    exit 0
fi
echo "Native Cline helper ${VERSION} (ABI ${ABI_TAG}) is staged at:"
printf '%s' "${STAGED_PATHS}" | sed 's/^/  /'
echo ""
echo "Disconnect and reconnect Cline Desktop so it execs the new binary"
echo "(a running hub keeps the old inode). Afterwards:"
echo '  ps -axww -o pid,command | grep cline-linux-x64 | grep -v grep'
echo '  file ~/.cline/remote/cline-linux-x64-*'
echo "The first command should list a helper running with no Linux interpreter,"
echo "and 'file' should say 'for FreeBSD $(uname -r | cut -d- -f1)'."
echo ""
echo "After a Cline Desktop update (it uploads a freshly hashed Linux helper),"
echo "re-run this script to re-stage the native build. The ~/bin/cline link is"
echo "re-pointed at the new helper name automatically; 'update-cline' does just"
echo "that one step without rebuilding."
