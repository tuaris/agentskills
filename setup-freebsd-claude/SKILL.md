---
name: setup-freebsd-claude
description: Configure a FreeBSD host as a remote SSH environment for Claude Desktop (the Code tab) and Claude Code. Claude installs a Linux helper and CLI on the host, which run under the Linuxulator; this skill answers Claude's platform probe, keeps the agent's shell native FreeBSD, and covers verification and troubleshooting. Use for "Unsupported remote platform", "unsupported platform tokens: freebsd amd64", or running Claude on FreeBSD over SSH.
---

# Set Up Claude Desktop Remote SSH for FreeBSD

In an SSH session Claude Desktop runs the agent on the remote host: file edits,
commands and Git happen there, and the chat stays in the app. On connect it
installs two Linux programs under `~/.claude/remote/`:

- `srv/<version>/server`: the `claude-ssh` helper, a static Go binary that runs
  as a daemon on a Unix socket.
- The Claude Code CLI, a glibc binary that the host downloads from
  `downloads.claude.ai`.

Both run unmodified under the Linuxulator. FreeBSD needs two adjustments:

1. **Platform probe.** Claude runs `uname -sm` and accepts only Linux, macOS or
   Windows. It first resets `PATH` to the system directories, so the PATH shims
   used for Devin, Qoder, VS Code and Zed are never reached. A **shell function**
   in the login shell takes precedence over `PATH` and answers the probe.
2. **Agent shell.** For a Linux process `/bin/bash` resolves to
   `/compat/linux/bin/bash`, so the agent would work in the Rocky userland.
   `CLAUDE_CODE_SHELL` selects native `/usr/local/bin/bash`.

There is no update helper: Claude Desktop installs the helper and CLI versions
that it needs each time it connects. The `misc/claude-code` port is not used. It
runs extracted JavaScript on Node.js and stops at 2.1.337, the last release that
its Makefile lists as containing JavaScript.

**Tested (2026-12-27, FreeBSD 15.1, amd64, linux_base-rl9 9.8, fish login
shell):** live connection from Claude Desktop 20.3155.1 on Linux, helper
`b1ed95ff` (install, serve, bridge, stop) and, against a mock API, CLI 2.1.358
(Bash, Write and Edit tools). The bash function was tested without sshd. zsh and
arm64 are untested. The freeze workaround was tested on 2026-12-29 with CLI
2.1.358 in runs of about a minute: 2 of 11 froze without it, 0 of 11 with it.

## Requirements

- FreeBSD 14 or later with SSH access, and `doas` for the first setup.
- fish, zsh or bash as the login shell. `/bin/sh` reads no startup file for SSH
  commands, so it cannot carry the function.
- Outbound HTTPS from the host to `downloads.claude.ai`.
- About 500 MB free in the home directory for each CLI version.

## Step 1: SSH access (local machine)

Add the host to `~/.ssh/config`, without `RemoteCommand` or `RequestTTY`:

```sshconfig
Host freebsd-host
    HostName <ip-or-hostname>
    User <user>
    IdentityFile ~/.ssh/id_ed25519
```

Key login must work without prompts:

```sh
ssh -o BatchMode=yes freebsd-host 'echo ok'
```

## Step 2: Run the setup script (FreeBSD host)

Copy the `scripts` directory to the host, keep its files together, and run:

```sh
./setup-freebsd-claude-remote.sh
```

It is safe to re-run and does the following:

1. Installs `bash`, `curl`, `jq` and `linux_base-rl9` if missing, and starts the
   Linuxulator (with linprocfs).
2. Installs the function for the login shell, in a file that also exports
   `BUN_JSC_useConcurrentGC=0` (see "Claude Code stopped responding" below):
   - fish: `~/.config/fish/conf.d/12-claude-remote.fish`
   - zsh: `~/.local/share/claude-shim/uname.sh`, loaded from `~/.zshenv`
   - bash: the same file, loaded through `BASH_ENV` (see below)
3. Sets `env.CLAUDE_CODE_SHELL` in `~/.claude/settings.json`. An existing value
   and all other settings are kept.
4. Replays the probe in the login shell, checks that other `uname` calls and
   child processes still report FreeBSD, and reports a running helper that lacks
   the variable.

`--check` runs the same checks and changes nothing.

### bash login shells

FreeBSD's bash reads no startup file for a command run over SSH, so sshd must
point it at the function. Add this at the end of `/etc/ssh/sshd_config` as root:

```
Match User <user>
    SetEnv BASH_ENV=/home/<user>/.local/share/claude-shim/uname.sh
```

Check with `sshd -t`, then run `service sshd reload`. The file unsets `BASH_ENV`,
so child shells do not inherit it.

## Step 3: Connect

In Claude Desktop's Code tab, open the environment menu, choose the SSH host (or
add it by its alias), pick a folder on the host, and send a message. The first
connection takes longer while the host downloads the CLI.

### Rules, skills and MCP servers

SSH sessions use the host's own configuration, so set up there what the agent
needs:

- **Rules:** `~/.claude/CLAUDE.md`. Remove instructions to reach this host over
  SSH.
- **Skills:** `~/.claude/skills`, which can be a symlink to a shared folder.
- **MCP servers:** configure them at user scope on each machine, with that
  machine's own paths. They are stored in `~/.claude.json`; keep it at mode
  0600, since it can hold keys. The CLI is under `~/.claude/remote/ccd-cli/` on
  the host:

  ```sh
  <cli> mcp add-json --scope user <name> '{"type":"stdio","command":"/usr/local/bin/php","args":["<path>"]}'
  <cli> mcp list
  ```

  `mcp list` starts stdio servers only in a folder that is already trusted.
- **Servers in the local `claude_desktop_config.json`:** the app starts these on
  the host with the same command and arguments, so local paths fail there with
  `Connection closed` or `ENOENT`. Move them to `~/.claude.json` on each machine,
  or keep them only if chats outside the Code tab need them. `main.log` reports
  `host runs N laptop MCP server(s)`.

## Verify

Ask the agent to run:

```sh
uname -s; echo "$BASH"; command -v pkg
```

Expect `FreeBSD`, `/usr/local/bin/bash` and `/usr/sbin/pkg`. On the host, the
helper is visible as a Linux process:

```sh
ps -axww -o pid,command | grep '[.]claude/remote'
```

## Troubleshooting

The app logs each connection to `ssh.log`: `~/.config/Claude/logs/` on Linux,
`~/Library/Logs/Claude/` on macOS, `%APPDATA%\Claude\logs\` on Windows.

- **`unsupported platform tokens: freebsd amd64`**: the function did not answer.
  Run the script with `--check`. If that passes, a new app version may have
  changed its probe: the function relies on the exported variable `_ccd_p`, in
  which Claude saves the original `PATH`. Look for `uname -sm` in the app's
  `app.asar` and update the condition in `claude-uname.fish` and
  `claude-uname.sh`.
- **"Claude Code stopped responding" after a silence of about 16 minutes**: the
  CLI froze on [FreeBSD bug 298878](https://bugs.freebsd.org/bugzilla/show_bug.cgi?id=298878).
  The Linuxulator's `epoll_pwait` leaves a stale signal mask, which deadlocks
  Bun's garbage collector. FreeBSD 15.2 has the fix, 15.1 does not. In a frozen
  CLI, the main thread has signal 98 blocked and pending (`PB`):

  ```sh
  procstat -j <cli-pid> | grep -w 98
  ```

  `BUN_JSC_useConcurrentGC=0` avoids it. The CLI inherits it from the helper, and
  `~/.claude/settings.json` is probably read too late. Re-run the script. If it
  reports a helper without the variable, stop that helper once its sessions are
  idle, because this ends them; the app starts a new one when it reconnects. A
  frozen CLI ignores `SIGTERM` and needs `kill -KILL`.
- **The agent reports Rocky Linux or cannot find `pkg`**: `CLAUDE_CODE_SHELL` is
  missing from `~/.claude/settings.json` on the host. Re-run the script.
- **Files are missing or appear twice**: `/compat/linux/home/<user>` or
  `/compat/linux/tmp` exists and hides the native path from Linux processes. The
  script reports both. Inspect the contents before removing them.
- **The helper does not start**: read
  `~/.claude/remote/run/<client>/remote-server.log`. Check `kldstat` for
  `linux64.ko` and `mount` for `/compat/linux/proc`.
- **A test of `server --serve` under `timeout` hangs**: FreeBSD's `timeout` waits
  for all descendants, including the daemon. Run it without `timeout`.
- **`the host did not resolve a path ... no_usable_name` in `ssh.log`**: the
  helper could not resolve real paths. The connection still works, but the app
  then applies its sandbox write rules to paths as spelled, without resolving
  symlinks.
- **`unsupported madvise`, `pidfd_open` or `pwritev2 not implemented` in dmesg**:
  harmless.

## Remove

```sh
rm -f ~/.config/fish/conf.d/12-claude-remote.fish
rm -f ~/.local/share/claude-shim/uname.sh
```

Also remove the line in `~/.zshenv` or the `Match` block in `sshd_config`, and
`CLAUDE_CODE_SHELL` from `~/.claude/settings.json`.

## Other tools on the same host

The function exists only in the non-interactive shell that sshd starts, and
answers only when Claude's variable is set. The PATH shims for Devin, Qoder,
VS Code, Cline and Zed are neither used nor changed. Other programs started by a
non-interactive SSH command also inherit `BUN_JSC_useConcurrentGC=0`; it affects
only those built with Bun.
