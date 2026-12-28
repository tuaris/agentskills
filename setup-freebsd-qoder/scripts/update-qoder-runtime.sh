#!/bin/sh
#
# update-qoder-runtime - pre-seed or repair the Qoder remote runtime component
# cache on a FreeBSD host
#
# Qoder Desktop 0.6.8+ keeps its remote runtime in
#   ~/.qoder/remote/protocol-v1/{cache,installs,current}
# and on connect it checks which runtime components (host, worker, node,
# workerDependencies, ...) the host is missing, fetches only those (host
# download or desktop transfer), then runs its own install/activation logic
# (extract from cache, smoke test, atomic `current` swap, rollback).
#
# This helper does the fetch part ahead of time: it reads the same manifest
# the client uses, downloads every component for this host's target into
# cache/<sha256>.tar.gz, and verifies size + sha256. With a complete cache
# the client's inventory check finds nothing missing and installs straight
# from the local cache - no download, no desktop transfer needed.
#
# The helper deliberately does NOT install the runtime itself: since 0.6.8
# the install/activation logic is generation-based and lives on the client
# side, and running it by hand risks leaving state the client rejects.
# Pre-seeding the cache and reconnecting lets the client build the install
# with its own verified logic.
#
# The manifest is keyed by the client's runtime version AND commit (there is
# no "latest" endpoint); the runtime commit equals the app's build commit,
# which Qoder shows under Menu -> About Qoder -> Copy. The defaults below
# match Qoder Desktop 0.6.8; the last-used pair is remembered in
# ~/.qoder/remote/protocol-v1/.runtime-manifest-state so a plain re-run
# reuses it.
#
# Usage:
#   update-qoder-runtime [-f] [--version V] [--commit C]
#     -f, --force     Re-download components even if a valid cache entry
#                     already exists.
#     --version V     Runtime version (e.g. 0.6.8).
#     --commit C      Runtime commit hash (the client build's commit).
#
# Requires: curl and jq. (Connecting also needs the shims installed by
# setup-freebsd-qoder-remote; the downloads done here do not.)

set -eu

BASE_DIR="${HOME}/.qoder/remote/protocol-v1"
CACHE_DIR="${BASE_DIR}/cache"
STATE_FILE="${BASE_DIR}/.runtime-manifest-state"
MANIFEST_BASE="https://download.qoder.com/qoder-app/releases/remote-runtime"

# Defaults match Qoder Desktop 0.6.8. Override for other builds.
DEFAULT_VERSION="0.6.8"
DEFAULT_COMMIT="4d193e84e40f85604b7deae4283767804c04584d"

FORCE=0
VERSION=""
COMMIT=""

usage() { sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
    case "$1" in
        -f|--force)  FORCE=1 ;;
        --version)   VERSION="$2"; shift ;;
        --commit)    COMMIT="$2"; shift ;;
        -h|--help)   usage; exit 0 ;;
        *) echo "ERROR: unknown option: $1" >&2; exit 2 ;;
    esac
    shift
done

command -v curl >/dev/null 2>&1 || { echo "ERROR: curl is required" >&2; exit 1; }
command -v jq   >/dev/null 2>&1 || { echo "ERROR: jq is required (doas pkg install -y jq)" >&2; exit 1; }

# Resolve version + commit: explicit args > remembered state > baked defaults.
if [ -z "${VERSION}" ] || [ -z "${COMMIT}" ]; then
    if [ -f "${STATE_FILE}" ]; then
        read -r S_VERSION S_COMMIT < "${STATE_FILE}" || true
        [ -n "${VERSION}" ] || VERSION="${S_VERSION:-}"
        [ -n "${COMMIT}" ]  || COMMIT="${S_COMMIT:-}"
    fi
fi
[ -n "${VERSION}" ] || VERSION="${DEFAULT_VERSION}"
[ -n "${COMMIT}" ]  || COMMIT="${DEFAULT_COMMIT}"

# Target triple from the host architecture (the runtime is always Linux/glibc).
case "$(uname -m)" in
    x86_64|amd64)  ARCH="x64" ;;
    aarch64|arm64) ARCH="arm64" ;;
    *) echo "ERROR: unsupported architecture: $(uname -m)" >&2; exit 1 ;;
esac
TARGET="linux-${ARCH}-gnu"

MANIFEST_URL="${MANIFEST_BASE}/${VERSION}/${COMMIT}/manifest.json"
echo "Fetching manifest: ${VERSION} / ${COMMIT} (${TARGET})"
MANIFEST_JSON="$(curl -fsSL --compressed --connect-timeout 15 "${MANIFEST_URL}")" || {
    echo "ERROR: failed to fetch manifest: ${MANIFEST_URL}" >&2
    echo "Check the version/commit pair (Qoder: Menu -> About Qoder -> Copy)" >&2
    echo "and network access." >&2
    exit 1
}

if [ "$(printf '%s' "${MANIFEST_JSON}" | jq -r '.version')" != "${VERSION}" ] \
    || [ "$(printf '%s' "${MANIFEST_JSON}" | jq -r '.commit')" != "${COMMIT}" ]; then
    echo "ERROR: manifest does not match the requested version/commit" >&2
    exit 1
fi

WORKER_VERSION="$(printf '%s' "${MANIFEST_JSON}" | jq -r ".targets[\"${TARGET}\"].workerVersion")"
COMPONENT_TSV="$(printf '%s' "${MANIFEST_JSON}" \
    | jq -r ".targets[\"${TARGET}\"].components | to_entries[]
             | [.key, .value.url, .value.sha256, .value.size] | @tsv")"
[ -n "${COMPONENT_TSV}" ] || {
    echo "ERROR: manifest has no ${TARGET} target." >&2; exit 1
}

sha256_file() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | awk '{print $1}'
    else shasum -a 256 "$1" | awk '{print $1}'; fi
}

# verified <archive> <sha> <size>: file exists with the right size+sha256.
verified() {
    [ -f "$1" ] || return 1
    [ "$(wc -c < "$1" | tr -d ' ')" = "$3" ] || return 1
    [ "$(sha256_file "$1")" = "$2" ]
}

mkdir -p "${CACHE_DIR}"

# Component list in a trapped temp file so the loops below run in this shell
# (a pipeline would put them in a subshell and lose the status variables).
LIST_FILE="${CACHE_DIR}/.update-list.$$"
trap 'rm -f "${LIST_FILE}"' EXIT INT TERM
printf '%s\n' "${COMPONENT_TSV}" > "${LIST_FILE}"
TAB="$(printf '\t')"

# download_component <name> <url> <sha> <size>: fetch into the cache, verify.
download_component() {
    name="$1"; d_url="$2"; d_sha="$3"; d_size="$4"
    archive="${CACHE_DIR}/${d_sha}.tar.gz"
    if [ "${FORCE}" -ne 1 ] && verified "${archive}" "${d_sha}" "${d_size}"; then
        printf '  %-20s cached\n' "${name}"
        return 0
    fi
    printf '  %-20s downloading\n' "${name}"
    partial="${archive}.partial.$$"
    curl --fail --location --proto '=https' --tlsv1.2 \
        --connect-timeout 15 --max-time 540 --output "${partial}" "${d_url}" || {
        rm -f "${partial}"; echo "ERROR: download failed: ${d_url}" >&2; return 1; }
    [ "$(wc -c < "${partial}" | tr -d ' ')" = "${d_size}" ] || {
        rm -f "${partial}"; echo "ERROR: size mismatch: ${d_url}" >&2; return 1; }
    [ "$(sha256_file "${partial}")" = "${d_sha}" ] || {
        rm -f "${partial}"; echo "ERROR: checksum mismatch: ${d_url}" >&2; return 1; }
    mv "${partial}" "${archive}"
}

echo "Components (worker ${WORKER_VERSION}):"
FAILED=0
while IFS="${TAB}" read -r name url sha size; do
    [ -n "${name}" ] || continue
    download_component "${name}" "${url}" "${sha}" "${size}" || FAILED=1
done < "${LIST_FILE}"
[ "${FAILED}" -eq 0 ] || { echo "ERROR: one or more downloads failed" >&2; exit 1; }

echo ""
echo "Verifying cache..."
MISSING=0
while IFS="${TAB}" read -r name url sha size; do
    [ -n "${name}" ] || continue
    if verified "${CACHE_DIR}/${sha}.tar.gz" "${sha}" "${size}"; then
        printf '  %-20s ok\n' "${name}"
    else
        printf '  %-20s MISSING\n' "${name}"
        MISSING=1
    fi
done < "${LIST_FILE}"
[ "${MISSING}" -eq 0 ] || { echo "ERROR: cache incomplete at ${CACHE_DIR}" >&2; exit 1; }

# Remember the pair for the next run.
printf '%s %s\n' "${VERSION}" "${COMMIT}" > "${STATE_FILE}"

echo ""
echo "Runtime ${VERSION} (worker ${WORKER_VERSION}) is fully cached at ${CACHE_DIR}."
echo "Connect from Qoder Desktop; it will install the runtime from this cache"
echo "without downloading or transferring anything."