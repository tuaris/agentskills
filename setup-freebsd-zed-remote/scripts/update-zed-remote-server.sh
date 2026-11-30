#!/bin/sh
#
# update-zed-remote-server - Build and install the matching Zed remote server
#
# Run this on the FreeBSD host after upgrading the Zed client. Zed does not
# publish FreeBSD remote-server binaries, so this script builds the native
# server at the client's exact commit and installs it under ~/.zed_server.
#
# How it works:
#   * Connect from Zed once after an upgrade. The failed connection leaves a
#     versioned server or download entry under ~/.zed_server.
#   * This script detects that version, applies the FreeBSD compile-fix patch,
#     builds remote_server, and installs a verified native binary. Reconnect
#     after it finishes. A version may also be supplied explicitly to build
#     before the first connection attempt.
#
# Usage:
#   update-zed-remote-server [-f|--force] [-c|--channel CHANNEL] [FULL_VERSION]
#     -f, --force     Rebuild even if the requested server is already installed.
#     -c, --channel   Release channel (default: stable).
#     FULL_VERSION    Value after "Version:" in Zed's About dialog, for example
#                     1.28.1+stable.390.e8bc16acee5ae1937600d571d441c4b5d7b0d288
#                     If omitted, auto-detect it from ~/.zed_server.
#
# Environment overrides:
#   BUILD_ROOT  Disposable source checkout and Cargo cache. Default:
#               ${XDG_CACHE_HOME:-$HOME/.cache}/zed-remote-server
#   JOBS        Parallel Cargo build jobs. Default: Cargo's default.
#

set -eu

SERVER_DATA_DIR="${HOME}/.zed_server"
BUILD_ROOT="${BUILD_ROOT:-${XDG_CACHE_HOME:-${HOME}/.cache}/zed-remote-server}"
case "${BUILD_ROOT}" in
    /*) ;;
    *) BUILD_ROOT="$(pwd -P)/${BUILD_ROOT}" ;;
esac
REPO_DIR="${BUILD_ROOT}/zed"
CARGO_TARGET_DIR="${BUILD_ROOT}/target"
CARGO_HOME_DIR="${BUILD_ROOT}/.cargo"
TMPDIR_BUILD="${BUILD_ROOT}/tmp"

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
PATCH_FILE="${SCRIPT_DIR}/freebsd-remote-server.patch"

STAGE_TMP=""
cleanup() {
    [ -z "${STAGE_TMP}" ] || rm -f "${STAGE_TMP}"
}
trap cleanup 0
trap 'exit 1' 1 2 15

CHANNEL="stable"
FORCE=0
FULL_VERSION=""

usage() {
    sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'
}

while [ $# -gt 0 ]; do
    case "$1" in
        -f|--force)
            FORCE=1
            ;;
        -c|--channel)
            [ $# -ge 2 ] || {
                echo "ERROR: $1 requires a channel argument." >&2
                exit 2
            }
            CHANNEL="$2"
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        -*)
            echo "ERROR: unknown option: $1" >&2
            exit 2
            ;;
        *)
            [ -z "${FULL_VERSION}" ] || {
                echo "ERROR: only one full version may be specified." >&2
                exit 2
            }
            FULL_VERSION="$1"
            ;;
    esac
    shift
done

# Zed's expected filename includes the full version. Download entries append
# -download-<pid>.gz. Both forms reveal what the client most recently requested.
version_from_name() {
    name="$1"
    prefix="zed-remote-server-${CHANNEL}-"
    case "${name}" in
        "${prefix}"*-download-*.gz)
            version="${name#"${prefix}"}"
            version="${version%%-download-*}"
            ;;
        "${prefix}"*)
            version="${name#"${prefix}"}"
            ;;
        *)
            return 1
            ;;
    esac

    commit="${version##*.}"
    case "${commit}" in
        *[!0-9a-f]*|"") return 1 ;;
    esac
    printf '%s\n' "${version}"
}

is_installed() {
    path="${SERVER_DATA_DIR}/zed-remote-server-${CHANNEL}-$1"
    [ -x "${path}" ] || return 1
    # Linuxulator can run Zed's Linux server far enough to answer `version`.
    # Only a native FreeBSD ELF is a valid installation for this helper.
    file -L -b "${path}" 2>/dev/null | grep -q 'FreeBSD' || return 1
    "${path}" version >/dev/null 2>&1
}

# Older helpers linked the staged name into BUILD_ROOT. Preserve a working
# binary while making the staged path independent of that disposable cache.
migrate_legacy_link() {
    [ -L "${STAGE_PATH}" ] || return 0
    echo "Converting legacy staging symlink to a real file ..."
    STAGE_TMP="${STAGE_PATH}.migrate.$$"
    cp -p "${STAGE_PATH}" "${STAGE_TMP}"
    chmod 755 "${STAGE_TMP}"
    "${STAGE_TMP}" version >/dev/null
    mv -f "${STAGE_TMP}" "${STAGE_PATH}"
    STAGE_TMP=""
}

# Inspect candidates newest first. An older pending entry must not override a
# newer working installation; -f rebuilds the newest working version.
AUTO_NOOP=0
if [ -z "${FULL_VERSION}" ] && [ -d "${SERVER_DATA_DIR}" ]; then
    for name in $(ls -1t "${SERVER_DATA_DIR}" 2>/dev/null); do
        path="${SERVER_DATA_DIR}/${name}"
        { [ -f "${path}" ] || [ -L "${path}" ]; } || continue
        version=$(version_from_name "${name}") || continue
        FULL_VERSION="${version}"
        if is_installed "${FULL_VERSION}"; then
            if [ "${FORCE}" -eq 1 ]; then
                echo "Auto-detected installed version for rebuild: ${FULL_VERSION}"
            else
                AUTO_NOOP=1
            fi
        else
            echo "Auto-detected requested version: ${FULL_VERSION}"
        fi
        break
    done
fi

if [ -z "${FULL_VERSION}" ]; then
    echo "ERROR: could not determine the requested Zed version." >&2
    echo "" >&2
    echo "Click Connect from Zed once, then re-run this command, or pass the" >&2
    echo "full version shown in Zed's About dialog:" >&2
    echo "  $0 <full-version>" >&2
    exit 1
fi

COMMIT="${FULL_VERSION##*.}"
case "${COMMIT}" in
    *[!0-9a-f]*|"")
        echo "ERROR: could not extract a commit SHA from '${FULL_VERSION}'." >&2
        echo "Expected a trailing dot-separated hexadecimal commit." >&2
        exit 1
        ;;
esac

STAGE_NAME="zed-remote-server-${CHANNEL}-${FULL_VERSION}"
STAGE_PATH="${SERVER_DATA_DIR}/${STAGE_NAME}"

echo "Target version : ${FULL_VERSION}"
echo "Channel        : ${CHANNEL}"
echo "Commit         : ${COMMIT}"
echo "Install path   : ${STAGE_PATH}"
echo "Build cache    : ${BUILD_ROOT}"
echo ""

if is_installed "${FULL_VERSION}" && [ "${FORCE}" -ne 1 ]; then
    migrate_legacy_link
    if [ "${AUTO_NOOP}" -eq 1 ]; then
        echo "Zed remote server already installed: ${STAGE_PATH}"
        echo "Nothing to do. Use -f to rebuild, or pass a full version."
    else
        echo "Already installed at ${STAGE_PATH}"
        echo "Use -f/--force to rebuild anyway."
    fi
    exit 0
fi

if [ ! -f "${PATCH_FILE}" ]; then
    echo "ERROR: patch file not found: ${PATCH_FILE}" >&2
    exit 1
fi

# Zed rejects a FreeBSD remote before checking for a staged server. Answer only
# its combined `uname -sm` probe as Linux; every other invocation stays native.
UNAME_SHIM="${HOME}/.local/bin/uname"
mkdir -p "${HOME}/.local/bin"
if [ ! -x "${UNAME_SHIM}" ] || ! grep -q 'Linux x86_64' "${UNAME_SHIM}" 2>/dev/null; then
    echo "Installing uname shim at ${UNAME_SHIM} ..."
    cat > "${UNAME_SHIM}" <<'EOF'
#!/bin/sh
if [ "$1" = "-sm" ]; then
    echo "Linux x86_64"
else
    exec /usr/bin/uname "$@"
fi
EOF
    chmod +x "${UNAME_SHIM}"
else
    echo "uname shim already installed at ${UNAME_SHIM}"
fi

# fish sources conf.d for non-interactive SSH sessions as well as interactive
# ones, so the shim is visible to Zed's remote bootstrap.
FISH_CONF_DIR="${HOME}/.config/fish/conf.d"
FISH_CONF_FILE="${FISH_CONF_DIR}/00-local-bin-path.fish"
if [ ! -f "${FISH_CONF_FILE}" ]; then
    echo "Installing fish PATH snippet at ${FISH_CONF_FILE} ..."
    mkdir -p "${FISH_CONF_DIR}"
    cat > "${FISH_CONF_FILE}" <<'EOF'
if not contains $HOME/.local/bin $PATH
    set -gx PATH $HOME/.local/bin $PATH
end
EOF
else
    echo "fish PATH snippet already installed at ${FISH_CONF_FILE}"
fi

missing=""
for bin in git cargo rustc cmake gmake pkgconf llvm-objcopy; do
    command -v "${bin}" >/dev/null 2>&1 || missing="${missing} ${bin}"
done
if [ -n "${missing}" ]; then
    echo "ERROR: missing required tool(s):${missing}" >&2
    echo "Install them with: pkg install git cmake gmake pkgconf rust llvm" >&2
    exit 1
fi

echo ""
echo "Using: $(rustc --version)"
echo "       $(cargo --version)"
echo ""

mkdir -p "${BUILD_ROOT}" "${CARGO_TARGET_DIR}" "${CARGO_HOME_DIR}" "${TMPDIR_BUILD}"

reused_checkout=0
if [ -d "${REPO_DIR}/.git" ]; then
    echo "Updating managed checkout at ${REPO_DIR} ..."
    cd "${REPO_DIR}"
    if [ "$(git rev-parse HEAD)" = "${COMMIT}" ] &&
        git apply --reverse --check "${PATCH_FILE}" 2>/dev/null
    then
        reused_checkout=1
        echo "Reusing checkout: requested commit and FreeBSD patch are present."
    else
        git reset -q --hard HEAD
        git clean -fdq
        git fetch --depth 1 origin "${COMMIT}"
        git checkout -q FETCH_HEAD
    fi
else
    echo "Cloning Zed source into ${REPO_DIR} ..."
    mkdir -p "${REPO_DIR}"
    cd "${REPO_DIR}"
    git init -q
    git remote add origin https://github.com/zed-industries/zed.git
    git fetch --depth 1 origin "${COMMIT}"
    git checkout -q FETCH_HEAD
fi

echo "Checked out: $(git log -1 --oneline)"

if [ "${reused_checkout}" -eq 1 ]; then
    echo "FreeBSD patch already applied."
else
    echo "Applying FreeBSD patch ..."
    if ! git apply --check "${PATCH_FILE}" 2>/dev/null; then
        echo "ERROR: patch does not apply cleanly against this commit." >&2
        echo "Refresh it using the Updating the patch section in SKILL.md." >&2
        exit 1
    fi
    git apply "${PATCH_FILE}"
fi

echo ""
echo "Building remote_server (a cold release build with LTO can take 30-60+"
echo "minutes on modest or shared hardware) ..."

CARGO_BUILD_JOBS_ARGS=""
[ -z "${JOBS:-}" ] || CARGO_BUILD_JOBS_ARGS="--jobs ${JOBS}"

BUILD_ARTIFACTS="${BUILD_ROOT}/build-artifacts.json"
env \
    TMPDIR="${TMPDIR_BUILD}" \
    CARGO_TARGET_DIR="${CARGO_TARGET_DIR}" \
    CARGO_HOME="${CARGO_HOME_DIR}" \
    cargo build --release --package remote_server \
        --message-format=json-render-diagnostics \
        ${CARGO_BUILD_JOBS_ARGS} > "${BUILD_ARTIFACTS}"

BUILT_BIN=$(sed -n 's/.*"executable":"\([^"]*\)".*/\1/p' "${BUILD_ARTIFACTS}" | tail -n 1)
if [ -z "${BUILT_BIN}" ] || [ ! -x "${BUILT_BIN}" ]; then
    echo "ERROR: Cargo reported no executable artifact for remote_server." >&2
    echo "See ${BUILD_ARTIFACTS}" >&2
    exit 1
fi

# Install a real file, never a symlink into BUILD_ROOT. Write and verify beside
# the final path so the rename is atomic and the build cache stays disposable.
echo ""
echo "Stripping debug symbols and installing ..."
mkdir -p "${SERVER_DATA_DIR}"
STAGE_TMP="${SERVER_DATA_DIR}/.${STAGE_NAME}.tmp.$$"
llvm-objcopy --strip-debug "${BUILT_BIN}" "${STAGE_TMP}"
chmod 755 "${STAGE_TMP}"
"${STAGE_TMP}" version
mv -f "${STAGE_TMP}" "${STAGE_PATH}"
STAGE_TMP=""

# A failed client attempt may have downloaded an unusable Linux archive for
# this same version. It is no longer needed once the native server is installed.
rm -f "${SERVER_DATA_DIR}/${STAGE_NAME}-download-"*.gz

echo ""
echo "Verifying installation ..."
"${STAGE_PATH}" version
if command -v file >/dev/null 2>&1; then
    file "${STAGE_PATH}" 2>/dev/null || true
fi

echo ""
echo "Zed remote server installed successfully at ${STAGE_PATH}."
echo "Build cache retained at ${BUILD_ROOT}; it is safe to delete."
echo "You can now reconnect from Zed."
