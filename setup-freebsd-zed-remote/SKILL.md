---
name: setup-freebsd-zed-remote
description: Sets up a FreeBSD host for Zed remote/SSH development by building a native zed-remote-server binary and bypassing Zed's client-side platform check, since Zed does not publish prebuilt FreeBSD binaries or support FreeBSD as a remote platform out of the box
---

# Setup FreeBSD Host for Zed Remote Development

This skill sets up a FreeBSD 15+ host so the Zed editor on macOS, Linux, or
Windows can open remote SSH projects on it. Zed publishes neither prebuilt
FreeBSD servers nor support for FreeBSD as a remote platform, so the helper
builds a native server and installs a small platform-probe workaround.

## Why This Is Needed

1. **No prebuilt FreeBSD binary.** Zed's `crates/fs/src/fs.rs`,
   `crates/gpui/src/gpui.rs`, `crates/languages/src/python.rs`, and
   `crates/crashes/*` need small patches to compile on FreeBSD. The bundled
   `scripts/freebsd-remote-server.patch` contains those fixes.
2. **Client-side platform rejection.** Zed's `parse_platform()` recognizes only
   Darwin and Linux from `uname -sm` and rejects FreeBSD before checking for an
   installed server. The helper's `uname` shim answers only that combined probe
   with `Linux x86_64`; every other invocation returns the real FreeBSD result.

The resulting server is a native FreeBSD build. It does not use Linuxulator.

## Requirements

- FreeBSD 15.0+ target host reachable over SSH
- `lang/rust` or an equivalent Rust toolchain
- Build dependencies: `git cmake gmake pkgconf llvm` (for `llvm-objcopy`)
- Several GB of free space for the build cache

A full `rustup` installation is not required. The system toolchain has worked
in practice even though Zed's `rust-toolchain.toml` requests a newer pinned
version; without rustup, that pin is silently ignored.

## 1. Install the Update Helper

Install the script and patch together on the FreeBSD host:

```sh
mkdir -p ~/bin
install -m 755 scripts/update-zed-remote-server.sh ~/bin/update-zed-remote-server
install -m 644 scripts/freebsd-remote-server.patch ~/bin/freebsd-remote-server.patch
```

For the initial installation, get the exact full version from Zed's About
dialog and run:

```sh
update-zed-remote-server 1.28.1+stable.390.e8bc16acee5ae1937600d571d441c4b5d7b0d288
```

The full version can also be found on the client machine with
`grep "starting zed version" ~/.local/share/zed/logs/Zed.log | tail -1`.
Later updates can omit this argument and use automatic detection instead.

The helper will:

1. Install the `uname` shim at `~/.local/bin/uname` and add its directory to
   PATH through a fish `conf.d` snippet, which fish also sources for
   non-interactive SSH sessions.
2. Clone Zed at the exact commit into
   `${XDG_CACHE_HOME:-~/.cache}/zed-remote-server/zed`. Set `BUILD_ROOT` to
   override the cache parent.
3. Apply the FreeBSD patch. A checkout already at the requested commit with the
   exact patch applied is reused without resetting file mtimes.
4. Build `remote_server` in release mode and read Cargo's JSON output to locate
   the executable, so upstream binary renames do not break installation.
5. Strip debug symbols and install a real file at
   `~/.zed_server/zed-remote-server-stable-<full-version>`. Installed executables
   must identify as native FreeBSD ELF files and pass `version`, so Linuxulator
   cannot make a downloaded Linux server look valid. The new binary is placed
   at the final path with an atomic rename.
6. Remove the unusable Linux download for that version if a failed connection
   left one behind.

A cold build can take 30-60+ minutes. Later builds reuse the Cargo cache, and a
retry for an already-built version normally finishes quickly. To reuse a
checkout and Cargo cache elsewhere, set `BUILD_ROOT` to its parent.

## 2. Configure the Local Zed Client

Add an SSH connection entry in the local Zed `settings.json`, using the same
host alias as the local `~/.ssh/config`:

```json
{
  "ssh_connections": [
    {
      "host": "freebsd-dev1",
      "username": "admin"
    }
  ]
}
```

Replace the example host and user with the actual values. No special flags such
as `upload_binary_over_ssh` are needed.

## 3. Connect

Open Zed's Remote Projects dialog and connect normally. Verify on the host:

```sh
~/.zed_server/zed-remote-server-stable-<full-version> version
```

## Updating After a Zed Client Upgrade

The normal update workflow matches the Devin helper:

1. Click **Connect** once after upgrading Zed. The attempt fails and leaves a
   versioned server or download entry under `~/.zed_server`.
2. Run `update-zed-remote-server` on the FreeBSD host with no arguments.
3. Reconnect after the build finishes.

The helper examines the newest versioned entry first, so a stale pending
download cannot override a newer working installation. A plain run with a
working newest server exits without rebuilding. Use `-f` to rebuild that
version, or pass a full version explicitly to pre-stage a new release before
attempting a connection:

```sh
update-zed-remote-server 1.29.0+stable.4xx.<new-commit-sha>
```

Pre-staging avoids Zed's attempted Linux download. If a connection is attempted
first, that download is harmless but cannot run as the native server; the
helper removes it after successfully installing the requested FreeBSD build.

For an unattended build, detach it and log the output so SSH teardown cannot
interrupt the final installation:

```sh
daemon -o build.log sh ~/bin/update-zed-remote-server
```

## Storage and Cleanup

- `BUILD_ROOT` defaults to `${XDG_CACHE_HOME:-~/.cache}/zed-remote-server` and
  contains only the managed source checkout, Cargo registry/target data,
  temporary files, and Cargo's artifact log. It is disposable and can be
  removed after installation; the next build will be cold.
- Installed servers are real files under `~/.zed_server`, never symlinks into
  `BUILD_ROOT`. Working legacy symlinks are converted to real files in place
  without a rebuild. Deleting the build cache cannot break a Zed reconnection.
- Zed's remote server removes older, unused server versions on startup. The
  helper removes the failed Linux download for the version it installs.
- Do not edit the managed checkout for durable work. Refresh the canonical
  patch instead, as described below.

## Updating the Patch

If upstream source changes prevent `freebsd-remote-server.patch` from applying,
refresh it in the managed checkout:

```sh
cd "${BUILD_ROOT:-${XDG_CACHE_HOME:-$HOME/.cache}/zed-remote-server}/zed"
# Make and test the required source changes.
git add -A
git diff --staged > /path/to/setup-freebsd-zed-remote/scripts/freebsd-remote-server.patch
```

Install the refreshed patch beside `update-zed-remote-server`, then rerun the
helper. The existing fixes cover:

- `crates/fs/src/fs.rs`: initialize `libc::kinfo_file` with `.zeroed()` and
  assign `kf_structsize` through the pointer.
- `crates/gpui/src/gpui.rs`: include FreeBSD in both `queue` cfg gates.
- `crates/languages/src/python.rs`: define the FreeBSD `PyreflyLspAdapter`
  asset constants. Pyrefly does not publish FreeBSD archives, so use a
  system-installed `pyrefly` instead of automatic download.
- `crates/crashes/*`: dispatch to the full crash handler on supported systems
  and a no-op FreeBSD module with the same public API. Gate the unsupported
  `crash-handler`, `minidumper`, and related dependencies accordingly.

## Known Issues and Caveats

- **Telemetry may report FreeBSD where Zed expects a Linux distro.** This is
  cosmetic and does not block connections.
- **The toolchain pin is ignored without rustup.** If a future Zed release
  needs a newer language feature, install a suitable Rust toolchain.
- **The build cache is large.** Set `BUILD_ROOT` to a filesystem with several
  GB available, or remove the cache after installation.
- **Cold builds are slow.** Retain the cache when frequent client upgrades are
  expected; delete it when reclaiming space matters more.
