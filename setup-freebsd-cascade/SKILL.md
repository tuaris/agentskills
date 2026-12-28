---
name: setup-freebsd-cascade
description: Sets up a FreeBSD host for Devin (formerly Windsurf) Cascade remote development, including Linux compatibility layer, required utilities, and manual server installation
---

# Setup FreeBSD Host for Devin Cascade

This skill guides you through setting up a FreeBSD 15+ host for remote development with Devin (formerly Windsurf) and its Cascade AI.

> **Rebrand note:** Windsurf has been renamed to **Devin**. The server component and data directories were renamed too: `windsurf-server` -> `devin-server` and `~/.windsurf-server` -> `~/.devin-server`. On the first connection after upgrading, the client automatically migrates `~/.windsurf-server` to `~/.devin-server`. The download host (`windsurf-stable.codeiumdata.com`), the bundled `extensions/windsurf` directory, and the `DISTRO_WINDSURF_VERSION` log variable kept their old names.

## Requirements

- FreeBSD 15.0 or later (required for inotify emulation)
- Network access to the FreeBSD machine
- Root password (for initial setup)

## Important: Initial Setup Requires Manual Steps

On a fresh FreeBSD installation, SSH access and sudo are NOT configured. The user must perform Steps 1-2 manually on the FreeBSD console (or via existing SSH with password authentication) as root before Cascade can manage the system remotely.

**Ask the user and strongly encourage SSH key setup:**
1. Do you have SSH key access configured? If not, guide them through Step 0 first.
2. Is sudo already installed and configured? If not, Steps 1-2 must be done as root.

## Step 0: Setup SSH Key Authentication (on local machine)

**Strongly recommended before proceeding.** This enables passwordless remote access.

Generate SSH key if needed:

```bash
ssh-keygen -t ed25519 -f ~/.ssh/id_ed25519
```

Copy to FreeBSD host (requires password authentication this one time):

```bash
ssh-copy-id -i ~/.ssh/id_ed25519.pub user@freebsd-host
```

On Windows without ssh-copy-id, manually append the public key:

```powershell
type $env:USERPROFILE\.ssh\id_ed25519.pub | ssh user@freebsd-host "cat >> ~/.ssh/authorized_keys"
```

Add to SSH config (`%USERPROFILE%\.ssh\config` on Windows, `~/.ssh/config` on Linux/macOS):

```
Host freebsd-dev
    HostName <ip-or-hostname>
    User <username>
    IdentityFile ~/.ssh/id_ed25519
```

## Step 1: Install Sudo (as root)

Run this command as root on the FreeBSD host:

```bash
pkg install -y sudo
```

Note: doas (security/doas) won't work - Cascade specifically invokes sudo.

## Step 2: Configure Sudo (as root)

Still as root, add the user to the wheel group and enable passwordless sudo for Cascade turbo mode:

```bash
pw groupmod wheel -m USERNAME
echo '%wheel ALL=(ALL:ALL) NOPASSWD: ALL' > /usr/local/etc/sudoers.d/USERNAME
chown root:wheel /usr/local/etc/sudoers.d/USERNAME
chmod 440 /usr/local/etc/sudoers.d/USERNAME
```

Replace `USERNAME` with the actual username.

## Step 3: Install Remaining Utilities

Now that sudo is configured, install the remaining packages:

```bash
sudo pkg install -y flock bash curl
```

## Step 4: Change Default Shell to Bash

```bash
sudo chsh -s /usr/local/bin/bash USERNAME
```

## Step 5: Enable Linux Compatibility Layer

```bash
sudo kldload linux64
sudo sysrc linux_enable="YES"
sudo service linux start
```

**Note:** `service linux status` does NOT work on FreeBSD. The linux rc script only supports start/stop/restart.

## Step 6: Install Linux Userland (Rocky Linux 9)

Rocky Linux 9 (emulators/linux_base-rl9) provides glibc 2.28+, required by Devin's Node.js runtime. Do NOT use CentOS 7.

```bash
sudo pkg install -y linux_base-rl9
sudo service linux restart
```

## Step 7: Install the Devin uname Shim

Current Devin OpenSSH clients detect FreeBSD and request a nonexistent
`freebsd-reh-x64` manifest. Mandatory checksum verification then aborts the
connection before the installed Linux server can be reused. The Devin-only
shim makes that bootstrap select the Linux REH platform without changing the
host's identity for other commands.

No other shim is required. Copy both Devin scripts into `~/bin` on the FreeBSD
host, then run the setup script:

```bash
install -m 755 scripts/setup-devin-uname-shim.sh ~/bin/setup-devin-uname-shim
install -m 755 scripts/devin-uname-shim.sh ~/bin/devin-uname-shim.sh
~/bin/setup-devin-uname-shim
```

The setup script installs `~/.local/share/devin-shim/uname` and the fish PATH
hook `~/.config/fish/conf.d/11-devin-shim.fish`. Existing files are backed up
before replacement. It verifies all three cases before reporting success:

- Devin's `bash -s` bootstrap `uname -s` returns `Linux`.
- An unrelated `bash -c` `uname -s` returns `FreeBSD`.
- Devin's `bash -s` bootstrap `uname -m` remains `amd64`.

Devin pipes its installation script into `bash -s`, so the script contents are
not present in the parent command line. The Linux answer therefore requires the
parent command to be exactly `bash -s` and the invocation to be exactly
`uname -s`. This can affect other remote `bash -s` scripts that call `uname -s`;
all other calls go to another tool's uname shim when one is installed, and
otherwise to the real `uname`. Checksum verification stays enabled. Reconnect
from a new SSH session after running the setup script.

## Step 8: Install the Devin Update Helper and Server

Install `scripts/update-devin-server.sh` as `~/bin/update-devin-server` and make
it executable:

```bash
install -m 755 scripts/update-devin-server.sh ~/bin/update-devin-server
```

The script requires `jq` (`sudo pkg install -y jq`). After a Devin client
upgrade, click Connect once, then run `update-devin-server` on the FreeBSD host.
It auto-detects the target commit from the pending
`~/.devin-server/bin/<commit>/` directory and resolves the exact download URL,
version, and SHA-256 from the per-commit CDN manifest
(`https://windsurf-stable.codeiumdata.com/linux-reh-x64/stable/manifest-<commit>.json`).
It verifies the downloaded archive before extraction. Pass a commit explicitly
when auto-detection is unavailable, or use `-f` to reinstall the current build.

Do NOT use the legacy `https://windsurf-stable.codeium.com/api/update/...`
endpoint to discover the "latest" build: after the rebrand that channel still
serves the final Windsurf release, which will never match a Devin client. The
per-commit manifest is the source of truth.

## Step 9: Verify Server Works

```bash
~/.devin-server/bin/<commit>/bin/devin-server --version
~/.devin-server/bin/<commit>/extensions/windsurf/bin/language_server_linux_x64 --version
```

Both commands should execute without errors. Note the language server still lives under `extensions/windsurf` even after the rebrand.

## Step 10: Configure the Devin Terminal (on local machine)

Add to Devin's settings.json:

```json
{
  "terminal.integrated.profiles.linux": {
    "bash": {
      "path": "/usr/local/bin/bash"
    }
  },
  "terminal.integrated.defaultProfile.linux": "bash"
}
```

## Known Issues

- **`could not get sha256 hash from manifest ... freebsd-reh-x64 ... this
  build requires checksum verification`**: the Devin uname shim from Step 7 is
  missing, not executable, or not first in PATH. Re-run
  `~/bin/setup-devin-uname-shim`, open a new SSH session, and reconnect. Do not
  disable checksum verification.

Kernel messages like these in dmesg are harmless:

```
linux: jid 0 pid 2598 (node): syscall io_uring_setup not implemented
linux: jid 0 pid 2602 (language_server_lin): unsupported prctl option 1398164801
linux: jid 0 pid 2690 (libuv-worker): unsupported ioctl TIOCGPTPEER
```

Devin and Cascade function correctly despite these warnings.
