---
name: setup-freebsd-antigravity
description: Configure a FreeBSD host as a remote SSH environment for the Google Antigravity desktop app. Antigravity installs a Linux language server on the host, which runs under the Linuxulator; this skill gives Antigravity's connection script a Linux shell, works around the inotify/epoll kernel bug (FreeBSD bug 300076), and covers verification and troubleshooting. Use for "UNSUPPORTED_HOST", "unsupported operating system: FreeBSD (Linux is required)", "fsnotify error: resource temporarily unavailable", or running Antigravity on FreeBSD over SSH.
---

# Set Up Google Antigravity Remote SSH for FreeBSD

In an SSH window Antigravity runs its agents on the remote host. It connects with
`ssh <host> sh -s` and sends a script on stdin that downloads a Linux
`language_server`, starts it in the background, and attaches to it again on later
connections.

FreeBSD needs three adjustments:

1. **Linux shell.** The script needs Linux throughout: `uname`, GNU `stat` and
   `getconf`, and `/proc`, which the shell itself reads. A fake `uname` is not
   enough, so the script runs in a genuine Linux bash, private to Antigravity.
2. **Marked connections.** Other agents also run `sh -s`. A separate SSH host
   entry sets `ANTIGRAVITY_REMOTE`, and a function in the login shell gives only
   those connections the Linux shell.
3. **Kernel bug 300076.** The Linuxulator refuses to register a non-blocking
   inotify descriptor with epoll. The server then retries without pause and
   writes megabytes of errors per second. The `setsid` helper changes one byte
   in the installed server, which makes it open inotify in blocking mode. It does
   this before each start, so new versions are covered, and it does not start a
   server that it cannot change.

The fix for bug 300076 is in FreeBSD's main branch (commit `2bdde7628113`), but
not in 15.1 or 15.2 (checked 2027-01-02). The changed server also works on a fixed
kernel.

This skill is for the desktop app. The `misc/antigravity-cli` port installs `agy`,
the command-line program, which has the same kernel problem and no workaround.

**Tested (2027-01-02, FreeBSD 15.1, amd64, linux_base-rl9 9.8, fish login
shell):** Antigravity 2.43.1 on Linux, connected from the app with sign-in and a
chat. Start, re-attach, keeper and stop were tested by replaying its connection
script. The bash function was tested without sshd; zsh is untested. arm64 is not
supported.

## Requirements

- FreeBSD 15 amd64 with SSH access, and `doas` for the first setup.
- fish, zsh or bash as the login shell. `/bin/sh` reads no startup file for SSH
  commands.
- Outbound HTTPS to `storage.googleapis.com`, and to `dl.rockylinux.org` for the
  setup.
- About 300 MB free in the home directory for each server version. Antigravity
  keeps the two newest.

## Step 1: SSH host entry (local machine)

Add an entry for Antigravity to `~/.ssh/config`. Keep using the normal entry for
everything else:

```sshconfig
Host freebsd-host-antigravity
    HostName <ip-or-hostname>
    User <user>
    SetEnv ANTIGRAVITY_REMOTE=1
```

Key login must work without prompts:

```sh
ssh -o BatchMode=yes freebsd-host-antigravity 'echo ok'
```

## Step 2: Run the setup script (FreeBSD host)

Copy the `scripts` directory to the host, keep its files together, and run:

```sh
./setup-freebsd-antigravity-remote.sh
```

It is safe to re-run and does the following:

1. Installs `curl`, `python3` and `linux_base-rl9` if missing, and starts the
   Linuxulator.
2. Installs the helpers in `~/.local/share/antigravity-remote`. They are not in
   `PATH`, and the agent does not see them:
   - `antigravity-sh`: runs the connection script in the Linux shell
   - `bin/bash`, `bin/sh`: bash from Rocky Linux 9, checked by SHA-256
   - `bin/setsid`: detaches the server and applies the kernel workaround
   - `bin/ps`: accepts Linux `ps -eo args`
3. Installs the function for the login shell:
   - fish: `~/.config/fish/conf.d/13-antigravity-remote.fish`
   - zsh: loaded from `~/.zshenv`
   - bash: loaded through `BASH_ENV` (see below)
4. Makes sshd accept the variable. If the running configuration includes
   `/usr/local/etc/ssh/sshd_config.d/*.conf`, it adds `50-antigravity.conf` there
   and reloads sshd. Otherwise it prints the line to add.
5. Checks that marked connections get a Linux shell and others FreeBSD's `sh`.

`--check` runs the same checks and changes nothing.

### Keeping the stock sshd_config unchanged

To use a drop-in directory, create `/usr/local/etc/ssh/sshd_config`:

```
Include /etc/ssh/sshd_config
Include /usr/local/etc/ssh/sshd_config.d/*.conf
```

Then point the service at it, keep a second SSH session open, and restart sshd:

```sh
doas mkdir -p /usr/local/etc/ssh/sshd_config.d
doas sshd -t -f /usr/local/etc/ssh/sshd_config
doas sysrc sshd_flags="-f /usr/local/etc/ssh/sshd_config"
doas service sshd restart
```

### bash login shells

FreeBSD's bash reads no startup file for a command run over SSH, so sshd must
point it at the function. Add this at the end of the sshd configuration, then
check with `sshd -t` and reload:

```
Match User <user>
    SetEnv BASH_ENV=/home/<user>/.local/share/antigravity-remote/shell-hook.sh
```

If the Claude skill already sets `BASH_ENV` for this user, sshd uses only the
first value. Point it at one file that loads both.

## Step 3: Connect

In Antigravity, open an SSH host and choose `freebsd-host-antigravity`. The first
connection downloads the server (about 285 MB). The host needs its own Google
sign-in, which Antigravity opens in the local browser.

## Files on the host

| Path | Contents |
| --- | --- |
| `~/.antigravity-hub-server/bin/<version>-x64/` | the server |
| `~/.antigravity-hub-server/data/ls-<version>.log` | server log |
| `~/.gemini/` | settings, conversations and the sign-in |

To keep them on another ZFS pool, create the datasets before the first connection,
or stop the server first and copy the data.

## Troubleshooting

- **`unsupported operating system: FreeBSD`**: the connection was not marked. Use
  the Antigravity host entry, and check that
  `ssh freebsd-host-antigravity 'printenv ANTIGRAVITY_REMOTE'` prints `1`. If it
  prints nothing, sshd does not accept the variable.
- **`cannot work around FreeBSD bug 300076`**: a new server version opens inotify
  differently. Until `antigravity-setsid.py` is updated, the server is not
  started. Do not start it by hand on an affected kernel: the log fills the disk.
- **Server problems**: read `~/.antigravity-hub-server/data/ls-<version>.log`.
- **The server keeps running after you disconnect.** That is intended. To stop it:

  ```sh
  pkill -TERM -f '^/.*/language_server --standalone .*agy-hub-ssh'
  ```

- **Agent commands see Linux instead of FreeBSD**: for a Linux process `/bin/bash`
  and `/bin/sh` resolve to `/compat/linux/bin` first. Ask the agent to run
  commands through `/usr/local/bin/bash`, or state this in `~/.gemini/GEMINI.md`.

## Remove

Stop the server, then delete `~/.local/share/antigravity-remote`, the login shell
function, `50-antigravity.conf` (and reload sshd), and the SSH host entry.
`~/.antigravity-hub-server` and `~/.gemini` hold Antigravity's own data.
