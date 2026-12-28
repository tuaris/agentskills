---
name: setup-freebsd-qoder
description: Configure Qoder Desktop (the standalone Qoder app) remote SSH to a FreeBSD host. Qoder auto-installs a Linux remote runtime (Node.js host + worker) on connect; this skill prepares the host with the Linuxulator (Rocky 9) and four additive shims (uname, getconf, mv, sh) so the bootstrap accepts FreeBSD, without affecting any other tool's setup. Includes an update/repair helper for the runtime.
---

# Set Up Qoder Desktop Remote SSH for FreeBSD

Qoder Desktop has a built-in remote SSH mode: add a host under **Remote
connections**, connect, and every task runs on that host - file edits, terminal
commands, Git, and the agent all execute there while chat and approvals stay in
the app on your computer.

On connect, Qoder runs a bootstrap over plain SSH that **auto-installs a remote
runtime** into `~/.qoder/remote/protocol-v1/` on the host: a bundled Linux
Node.js (`bin/node`), a runtime host (`bin/qoder-runtime-host`), and a worker
(`bin/qoder-worker-runtime`). It then launches the host over the SSH connection
and tunnels its stdio protocol. No packages, no root, and no open ports are
needed on the host beyond what SSH already uses.

Qoder's documented remote targets are Linux (x64/arm64, glibc) and macOS. A
FreeBSD host is rejected by the bootstrap in four places, each fixed by a
small, caller-specific shim:

1. **`uname -s` reports `FreeBSD`.** The preflight exits 20 unless it reads
   `Linux`. Qoder runs its bootstrap scripts as `sh -s -- <args> .qoder`, so the
   shared uname shim gains one pattern for that parent.
2. **`getconf GNU_LIBC_VERSION` is unknown on FreeBSD.** The preflight exits 22
   unless it reads `glibc <version>`, and the runtime host re-checks it at
   startup. A getconf shim answers from the Linuxulator for Qoder callers only.
   Since 0.6.8 the host runs that probe through an intermediate shell
   (`sh -c '<probe>' libc-probe <arch>`), so the shim matches the Qoder marker
   anywhere in the process ancestry, not just the immediate parent; otherwise
   the probe returns nothing and the host aborts the handshake with
   `REMOTE_HOST_REQUEST_FAILED`: "cannot identify the remote Linux's libc".
3. **The install scripts use GNU-only `mv -Tf`** for the atomic `current`
   symlink swap; BSD mv rejects `-T`. An mv shim routes `-T` to the
   Linuxulator's GNU mv.
4. **The 0.6.8+ desktop->host component relay runs
   `sh -c '<receiver>' -- <sha256> <size> <config-dir>`.** FreeBSD's sh treats
   `--` as end-of-options and discards it instead of making it the `$0` operand
   (bash/dash keep it), so every positional shifts by one and the receiver -
   which runs `set -u` and reads `$3` - dies with
   `<sha256>: 3: parameter not set`; the client reports
   `RUNTIME_UPLOAD_FAILED`. An sh shim restores POSIX operand semantics for
   exactly that invocation shape and passes everything else through.

The runtime itself is a set of Linux ELF binaries, so it runs under the
FreeBSD **Linuxulator** (`linux64` + `linux_base-rl9`, Rocky 9, glibc 2.34).
The agent's terminal commands run in the host's native login shell (FreeBSD -
`pkg`, `doas`, `sysrc` all work).

**Coexistence is guaranteed by construction.** The shims live in a shared
`~/.local/share/remote-shim/` directory. The uname shim is generic: it reads its
probe callers from a `uname.patterns` file and this skill appends only the Qoder
pattern, leaving any existing patterns untouched. getconf, mv, and sh pass every
non-Qoder caller straight through to the real FreeBSD tool. No other tool's
files or configuration are read or written.

**Tested with** Qoder runtime 0.6.8 (protocol 1.37) on FreeBSD 15.1-RELEASE,
with glibc 2.34 from the Linuxulator.

## Requirements

- FreeBSD 14+ (64-bit) host reachable over SSH. Tested on 15.1-RELEASE.
- Root via `doas` for the one-time setup (kernel module, packages, `/bin/bash`).
- Qoder Desktop on the local machine (macOS, Windows, or Linux).
- Key-based SSH login that needs no prompts, with the host key already trusted
  (Qoder runs the system `ssh` with batch-mode options and cannot answer a
  passphrase or host-key prompt).
- No other skill is required: this skill's script installs the Linuxulator,
  the shared shim directory, and anything else missing itself.

## Step 0: SSH key access (local machine)

From the machine running Qoder Desktop:

```sh
ssh-keygen -t ed25519 -C "qoder-remote"          # skip if you already have a key
ssh-copy-id <user>@freebsd-host                   # install the public key
```

Add a plain alias to `~/.ssh/config` (Qoder reads this file to list hosts). Do
NOT add `RemoteCommand` or `RequestTTY`:

```sshconfig
Host freebsd-host
    HostName <ip-or-hostname>
    User <user>
    IdentityFile ~/.ssh/id_ed25519
```

Verify non-interactive login works and the host key is trusted:

```sh
ssh -o BatchMode=yes freebsd-host 'echo ok'
```

## Step 1: Run the setup script (FreeBSD host)

Install `scripts/setup-freebsd-qoder-remote.sh` as
`~/bin/setup-freebsd-qoder-remote` and `scripts/update-qoder-runtime.sh` as
`~/bin/update-qoder-runtime`, then run the setup script:

```sh
mkdir -p ~/bin
install -m 755 scripts/setup-freebsd-qoder-remote.sh ~/bin/setup-freebsd-qoder-remote
install -m 755 scripts/update-qoder-runtime.sh ~/bin/update-qoder-runtime
~/bin/setup-freebsd-qoder-remote
```

It does everything, idempotently, in one pass:

1. **Prerequisites** - `bash`, `curl`, `jq`, `git` (installs any that are
   missing); loads `linux64` and installs `linux_base-rl9` if absent; creates
   the `/bin/bash -> /usr/local/bin/bash` symlink the runtime's terminal
   fallback needs.
2. **Shims** - installs the generic `uname` shim and registers the Qoder probe
   pattern (append-only), plus `getconf`, `mv`, and `sh`, in
   `~/.local/share/remote-shim/`, keeping a dated backup of any replaced file
   (`<shim>.bak-qoder-<date>`).
3. **PATH hook** - ensures the shim directory is first for non-interactive SSH
   (the fish `conf.d/10-z-remote-shim.fish` hook, or a note for other shells).
4. **Live probe** - reproduces Qoder's exact platform check over self-ssh
   (`sh -s -- <id> .qoder`) and requires `Linux/x86_64/glibc`.

Flags: `--host H` / `--user U` to probe a different target (default
`localhost` as the current user).

The script does **not** install the runtime - Qoder does that on first connect.
To pre-seed it (instant first connect) or repair it, run `update-qoder-runtime`
(see Updating).

## Step 2: Add and connect the host in Qoder Desktop

1. Open the **Remote connections** panel ("Manage SSH hosts ... then create
   workspaces").
2. Click **Add** -> **Add SSH connection**. Qoder reads `~/.ssh/config` and
   lists the available connections; select the FreeBSD host alias, give it a
   display name, and add it.
3. Click **Connect**. On first connect Qoder runs the preflight, downloads the
   runtime (~80 MB), installs it, and launches the host. The status goes
   `Connecting` -> `Connected`.
4. Choose a remote workspace in a task. File edits, terminal commands, and the
   agent now run on the FreeBSD host.

If you pre-seeded with `update-qoder-runtime`, the download is skipped and the
connect is near-instant.

## Verify

- The Remote connections status is **Connected** (not "Connected - Thin SSH";
  Thin is a reduced fallback, see Troubleshooting).
- On the host, the installed runtime is present and version-checks:

  ```sh
  readlink ~/.qoder/remote/protocol-v1/current
  ~/.qoder/remote/protocol-v1/current/bin/qoder-runtime-host --version
  # {"version":"0.6.8","protocol":"1.37"}
  ~/.qoder/remote/protocol-v1/current/bin/qoder-worker-runtime --version
  ```

- The running host is the Linux runtime under the Linuxulator:

  ```sh
  ps -axww -o pid,command | grep runtime-host.cjs | grep -v grep
  ```

- Have the agent run `echo ok && uname -s` - it executes in the host's native
  login shell and prints `FreeBSD` (the shim only fakes the probe callers).

## Updating

- **Qoder Desktop updated locally:** on the next connect the client compares
  the installed runtime components against its own build and fetches only the
  missing ones (host download, or a desktop->host transfer). The transfer path
  needs the `sh` shim (blocker 4); if the shims were ever replaced, re-run
  `setup-freebsd-qoder-remote` first.
- **`RUNTIME_UPLOAD_FAILED` / "3: parameter not set" while updating:** the
  `sh` shim is missing or not first in PATH. Re-run
  `setup-freebsd-qoder-remote`, then Retry. Fallback that avoids the transfer
  path entirely: pre-seed the component cache (below) and reconnect.
- **Pre-seed or repair the runtime cache:** `~/bin/update-qoder-runtime`. It
  fetches the manifest the client uses, downloads every component for the
  current client build into `cache/<sha256>.tar.gz`, and verifies size +
  sha256; the client then installs from that cache on connect:

  ```sh
  ~/bin/update-qoder-runtime                              # remembered build
  ~/bin/update-qoder-runtime -f                           # re-download all
  ~/bin/update-qoder-runtime --version 0.6.8 --commit <hash>
  ```

  The manifest is keyed by the client's runtime **version and commit** (there
  is no "latest" endpoint); the commit equals the app build commit shown by
  **Menu -> About Qoder -> Copy**. The last-used pair is remembered in
  `~/.qoder/remote/protocol-v1/.runtime-manifest-state`. Since 0.6.8 the
  install/activation step is generation-based and client-driven, so the helper
  prepares the cache only and never installs by hand.
- **Host-side repairs** (reboot, `/bin/bash` gone, shim overwritten): re-run
  `setup-freebsd-qoder-remote`; it repairs in place and re-verifies the probe.

## Coexistence with other tools

This skill only **adds** to the shared host setup:

- The generic uname shim reads probe callers from `uname.patterns`; this skill
  appends only the Qoder `sh -s -- ... .qoder` pattern and keeps every existing
  pattern verbatim, so other tools that share the shim keep working.
- getconf and mv are caller-scoped shims; any caller that is not Qoder gets the
  real FreeBSD `getconf`/`mv`. `mv -T` never worked on BSD mv, so routing it to
  GNU mv cannot change any previously-working behavior.
- No other tool's files or configuration are read or written.

Because pattern registration is append-only, re-running another tool's setup
does not drop the Qoder pattern. If the shim is ever replaced outright, re-run
`setup-freebsd-qoder-remote` to restore it; backups are always kept.

## Troubleshooting

- **Preflight exit 20 / "unsupported operating system":** the uname shim is
  missing the Qoder pattern or not first in PATH for non-interactive SSH. Re-run
  the setup script and check the fish `conf.d` hook.
- **Preflight exit 22 / "unsupported libc":** the getconf shim is missing or the
  Linuxulator userland is absent (`/compat/linux/usr/bin/getconf`). Re-run the
  setup script; confirm `linux_base-rl9` is installed.
- **Install step failed: `mv: illegal option -- T`:** the mv shim is missing or
  not first in PATH. Re-run the setup script.
- **`RUNTIME_UPLOAD_FAILED` / "3: parameter not set" at "Prepare Qoder
  Runtime":** the 0.6.8+ desktop->host relay hit the FreeBSD `sh -c ... --`
  operand shift (blocker 4). Re-run `setup-freebsd-qoder-remote` (restores the
  sh shim) and Retry, or pre-seed the cache with `update-qoder-runtime` and
  reconnect.
- **"Establish managed session" fails with `REMOTE_HOST_REQUEST_FAILED` and
  "cannot identify the remote Linux libc":** the 0.6.8 runtime host runs its
  libc probe through an intermediate shell; the getconf shim must match the
  Qoder marker in the process ancestry, not just the parent (blocker 2). Re-run
  `setup-freebsd-qoder-remote` to restore the ancestor-aware shim. Diagnose
  host-side with `~/.qoder/remote/protocol-v1/current/bin/qoder-runtime-host
  preflight --json` (run with the shim dir first in PATH): it prints the
  platform JSON or the exact error.
- **Status "Connected - Thin SSH":** the client fell back to the reduced Thin
  mode (no terminal/agent). This happens when the full runtime bootstrap fails
  or `QODER_REMOTE_SSH_FORCE_THIN` is set. Check the host runtime with the
  Verify commands and re-run `update-qoder-runtime`; unset the env var.
- **Runtime host fails to start / glibc error:** confirm the Linuxulator is
  loaded (`kldstat | grep linux64`) and `/compat/linux` is populated. The
  bundled Node 22 needs glibc 2.28+; Rocky 9 provides 2.34. Do not substitute
  the CentOS 7 userland (glibc 2.17 is too old for Node 22).
- **`Permission denied (publickey)` / `Host key verification failed`:** Qoder
  cannot answer prompts; fix key auth and trust the host key from a terminal
  first (`ssh <user>@host`). Load passphrase-protected keys into the local SSH
  agent.
- **Terminal opens but commands fail with `/bin/bash: not found`:** the
  `/bin/bash` symlink is gone (the runtime falls back to it when `SHELL` is
  unset). Re-run the setup script.
- **Linuxulator warnings in dmesg** (`io_uring_setup`, unsupported `prctl`,
  `TIOCGPTPEER`): harmless. Investigate only if they coincide with a failure.
- **Stale `/compat/linux/home/<user>` tree:** if a previous chroot/nullfs setup
  left files there, Linux processes resolve that tree before the native home
  and split the runtime's state. Remove the stale tree (and any `/etc/fstab`
  nullfs entries); this skill never creates one.

## How it works

The client drives the whole install over SSH exec (login shell `-c` wrapper),
piping most scripts into `sh -s -- <args> .qoder`; the 0.6.8+ component relay
instead inlines its receiver as `sh -c '<script>' -- <args>` with the payload
on stdin:

- **Preflight** checks `uname -s`/`-m`, `getconf GNU_LIBC_VERSION`, home
  writability, `tar`, a sha256 tool, `/dev/ptmx`, an exec-able runtime dir, and
  free disk; it reports the currently installed version and component checksums
  as hex-encoded JSON between `qoder-remote-bootstrap:<id>:start/end` markers.
- **Inventory** (`cache-inventory`) checks which wanted components are already
  present and verified in `cache/<sha256>.tar.gz`; only missing ones are
  fetched.
- **Fetch** either downloads on the host (`sh -s -- <sha> <size> <url> <dir>`,
  `wget`/`curl`, verifying size and checksum) or relays the component from the
  desktop (`sh -c '<receiver>' -- <sha> <size> <dir>`, tarball on stdin) - the
  relay form is what FreeBSD's `sh` breaks (blocker 4). `update-qoder-runtime`
  pre-fills exactly this cache so neither path is needed.
- **Install/activate** (generation-based since 0.6.8, client-driven) takes a
  lock, extracts into a staging dir, re-verifies checksums, smoke-tests
  `qoder-runtime-host --version` and `qoder-worker-runtime --version`, swaps
  the `current` symlink with `mv -Tf`, and rolls back to `previous` if the
  post-swap health check fails. It then GCs old installs and unreferenced cache
  entries.
- **Launch** runs
  `QODER_REMOTE_HOST_ID=<id> QODER_CONFIG_DIR_NAME=.qoder
  QODER_EXECUTION_HOST_KIND=ssh exec .../current/bin/qoder-runtime-host serve
  --stdio`. The launcher is a native `sh` script that execs the bundled Linux
  Node on `lib/runtime-host.cjs`; the host then runs its own preflight,
  including a libc probe (`sh -c '<probe>' libc-probe <arch>` ->
  `getconf GNU_LIBC_VERSION`, blocker 2), and speaks the
  `QODER-REMOTE-HOST/1` stdio protocol.

The four shims map exactly onto the four FreeBSD blockers (uname, getconf, mv,
sh). The first three answer only their specific caller or option; the sh shim
only rewrites the `sh -c ... -- ...` operand shape, so the host behaves as
stock FreeBSD for everything else - which is why other tools keep working
unchanged.