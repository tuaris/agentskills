---
name: manage-freebsd-packages
description: Manage FreeBSD binary packages with pkg(8), including bootstrap, custom repositories, installation, upgrades, queries, audits, locks, cleanup, local archives, and host or jail workflows. Use for pkg commands, package troubleshooting, jail package management, or FreeBSD pkgbase updates.
---

# Manage FreeBSD Packages

## Scope

Manage precompiled binary packages with `pkg(8)` on FreeBSD hosts and jails. Use this skill for installation, repository selection, upgrades, inspection, security auditing, locks, removal, cache cleanup, and package archives. Do not substitute these commands for compiling software from the Ports Collection.

Use these references as needed:

- [commands.md](references/commands.md) for operation syntax, flags, and troubleshooting.
- [repositories.md](references/repositories.md) for Quarterly/Latest, signed custom repositories, and repository precedence.
- [jails-and-upgrades.md](references/jails-and-upgrades.md) for paired host/jail commands, jail base-system updates, and ABI upgrades.
- [sources.md](references/sources.md) for the official Handbook and man-page evidence.

The research baseline is FreeBSD 15.1-RELEASE and Ports.quarterly, checked on 2026-11-29. Verify the target release's local man pages before using version-sensitive options such as `pkg repositories enable|disable|reset` or pkgbase procedures.

## Operating Rules

1. Establish the execution context before running a command. Run package modifications as root.
2. Identify the release and ABI with `freebsd-version -u`, `uname -m`, and `pkg -vv`. Use `pkg help <command>` or `man pkg-<command>` on the target for authoritative local syntax.
3. Treat the host and each filesystem-rooted jail as separate package environments. Service jails share the host filesystem and package state, so package operations there affect the host. Identify the jail type before targeting it.
4. Preview transactions when supported. Use install or upgrade `-n`, delete `-n`, autoremove `-n`, and clean `-n`. Use fetch-only `-F` before a broad install or upgrade when practical.
5. Obtain explicit approval before broad upgrades, removals, forced transactions, cache deletion, or major FreeBSD/pkgbase upgrades. Show the planned package and service impact first.
6. Add `-y` only for an approved unattended transaction. Do not make it the interactive default.
7. Preserve package-owned configuration, databases, and application data separately. Take a consistent ZFS snapshot before broad changes when the filesystem layout permits.
8. Do not edit package SQLite databases directly, delete `/var/db/pkg`, bypass signature failures, suppress package scripts, or use forced dependency deletion as routine repair.

## Select the Execution Context

Use one targeting model per command:

| Context | Syntax |
| --- | --- |
| Host or non-jailed system | `pkg <command>` |
| Running jail from the host | `pkg -j <jail-name-or-jid> <command>` |
| Inside a jail | `pkg <command>` |
| Offline installation root | `pkg -r <root-directory> <command>` |
| Select a repository for a subcommand | `pkg <command> -r <repository-tag>` |

Set and verify the jail target:

```sh
JAIL=web
jls -j "$JAIL" name jid path
pkg -j "$JAIL" info -a
```

Use `pkg -j` for package operations on a running jail from the host. It requires installed `pkg(8)` on the host and runs the host's pkg binary against the jail database. The jail does not need its own pkg package for host-side operations. Use plain `jexec <jail> pkg <command>` to run the jail's own pkg when it is installed, especially when the host and jail pkg versions differ. Do not combine global `-j` and global `-r`; reserve global `-r` for an installation root such as the documented pkgbase jail workflow.

## Bootstrap `pkg`

Invoke the base-system shim explicitly:

```sh
/usr/sbin/pkg -N
/usr/sbin/pkg bootstrap
env ASSUME_ALWAYS_YES=yes /usr/sbin/pkg bootstrap
```

For noninteractive bootstrap, set `ASSUME_ALWAYS_YES=yes`; the shim otherwise refuses when stdin is not a tty. `/usr/sbin/pkg -N` checks activation without bootstrapping. Its package count does not prove that the `pkg` package itself is installed. Once pkg is available, use `pkg info -e pkg`, and `pkg info -e pkg-devel` where applicable, to test package presence.

Host-side jail operations require installed `pkg(8)` on the host but do not require jail-local pkg. If the host has only the bootstrap shim, bootstrap the host with the commands above before using `pkg -j`; do not bootstrap the jail merely to enable host-side operations. Install pkg inside the jail only when an in-jail `pkg` command is wanted:

```sh
pkg -j "$JAIL" info -e pkg
pkg -j "$JAIL" install pkg
```

To invoke the jail's base-system shim directly for an intentional in-jail bootstrap:

```sh
jexec "$JAIL" /usr/sbin/pkg -N
jexec "$JAIL" /usr/sbin/pkg bootstrap
```

For noninteractive in-jail bootstrap, use `jexec "$JAIL" env ASSUME_ALWAYS_YES=yes /usr/sbin/pkg bootstrap`. The explicit `/usr/sbin/pkg` path invokes `pkg(7)`. Installed `pkg(8)` accepts `bootstrap` as a compatibility command: without `-f` it reports that pkg is already installed, and with `-f` it delegates to `/usr/sbin/pkg bootstrap -f`. `pkg help bootstrap` does not list this handler and cannot validate it. After jail-local bootstrap, prefer the jail's own pkg with `jexec "$JAIL" pkg ...` when its version differs from the host's.

Use `PACKAGESITE` only for an explicitly approved bootstrap source. Prefer a repository configuration with signature verification. Do not confuse the base-system `pkg(7)` bootstrap shim with the installed `pkg(8)` command or its `pkg add` subcommand.

## Inspect Repositories and Packages

Inspect the resolved configuration and installed inventory:

```sh
pkg -vv
pkg repositories
pkg info -a
pkg query '%n %v %o auto=%a locked=%k repo=%R'
```

Use `pkg repositories -l` for names alone where supported. Inspect the target jail with `pkg -j "$JAIL" -vv`.

Refresh catalogues explicitly before a controlled maintenance window:

```sh
pkg update
pkg update -f
pkg -j "$JAIL" update
```

`pkg update` refreshes repository catalogues; it does not upgrade installed packages. Install, upgrade, search, fetch, and remote queries may update catalogues automatically. Use `-U` on supporting subcommands when a read-only or pre-fetched catalogue view is required.

## Search, Install, and Reinstall

Search available packages, preview dependencies, then install:

```sh
pkg search -e -S name curl
pkg install -n curl
pkg install curl
```

Use exact package names, origins, or versions when a name is ambiguous. Use `pkg search -o` to display origins and `pkg rquery` to inspect remote versions.

For a running jail, use the host-side form:

```sh
pkg -j "$JAIL" install -n curl
pkg -j "$JAIL" install curl
```

Useful install controls include:

- `-F`: fetch only, without installing.
- `-U`: suppress automatic catalogue updates.
- `-r <repo>`: select a repository regardless of its enabled state.
- `-A`: mark requested packages automatic.
- `--autoremove`: remove newly orphaned automatic packages afterward.
- `-f`: force reinstallation of an installed package.
- `-Rf <package>`: also reinstall packages requiring the named package.

Review automatic/manual state before enabling autoremove. Install scripts and deinstallation scripts normally perform package-specific setup and cleanup; do not suppress them merely to make a transaction succeed.

## Upgrade Installed Packages

Inspect candidates and preview the full transaction:

```sh
pkg update
pkg version -vR
pkg version -vR -l '<'
pkg upgrade -n -U
pkg upgrade
```

The `-l '<'` filter lists installed packages older than the repository version. Review replacements, removals, dependency changes, repository transitions, and affected services before confirming. `pkg upgrade <package>` limits the requested upgrade but may still upgrade its dependencies.

For a running jail:

```sh
pkg -j "$JAIL" update
pkg -j "$JAIL" version -vR
pkg -j "$JAIL" upgrade -n -U
pkg -j "$JAIL" upgrade
```

The same commands can be run inside the jail without global `-j`.

Use Quarterly for security fixes, bug fixes, and non-feature updates; use Latest for newer upstream versions. Do not silently switch branches. Inspect and update repository configuration as described in [repositories.md](references/repositories.md).

Use `pkg upgrade -f` to reprocess the entire installed set only for a documented reason such as rebuilding third-party packages after a major FreeBSD ABI change. Follow [jails-and-upgrades.md](references/jails-and-upgrades.md) rather than applying that force operation casually.

## Audit and Check Package Health

Fetch the vulnerability database and audit installed packages:

```sh
pkg audit -F
pkg audit -r
pkg -j "$JAIL" audit -F
```

Check installed-file checksums and package-database consistency:

```sh
pkg check -sa
pkg check -ma
pkg -j "$JAIL" check -sa
```

Preview and repair missing dependencies deliberately:

```sh
pkg check -dna
pkg check -d -y <package>
```

Investigate checksum failures before reinstalling. Corruption and tampering are both possible. Use `pkg install -f <package>` only after identifying the affected package and preserving relevant evidence.

## Lock Packages

Protect an installed package against modification:

```sh
pkg lock <package>
pkg lock -l
pkg unlock <package>
pkg -j "$JAIL" lock <package>
```

Locks block transactions that would reinstall, upgrade, downgrade, or delete the locked package, including dependency-driven changes. They do not prevent installing an unrelated new package unless the transaction would modify the locked one. `pkg lock` has no documented dry-run mode; confirm the exact package first. Use `-a` only when intentionally locking or unlocking every installed package.

## Remove Packages and Clean the Cache

Preview ordinary removal and orphan cleanup:

```sh
pkg delete -n <package>
pkg autoremove -n
pkg clean -n
```

Review the complete lists before executing:

```sh
pkg delete <package>
pkg autoremove
pkg clean
```

For a jail, prefix the host forms with `-j "$JAIL"`, or run them inside the jail with ordinary `pkg` syntax.

Understand the distinctions:

- `pkg delete` also schedules packages whose dependencies would become unsatisfied unless the transaction is constrained.
- `pkg delete -R` explicitly includes packages requiring the named package.
- `pkg autoremove` removes only automatic packages that are no longer needed.
- `pkg clean` removes stale or superseded cached packages.
- `pkg clean -a` deletes the entire package cache, including current packages; it does not uninstall software.

Never use `pkg delete -f`, `pkg delete -a`, or mass exclusion globs without explicit approval and a dry run. Back up service data before removing database-backed or stateful applications.

## Preserve Manual Packages and Inventory

Inspect automatic packages before cleanup:

```sh
pkg query -e '%a = 1' '%n %v %o'
pkg query -e '%a = 0' '%n %v %o'
```

Mark an important package manual, or deliberately make it automatic:

```sh
pkg set -A 0 <package>
pkg set -A 1 <package>
```

Save package inventory and, when needed, archives:

```sh
pkg query '%n-%v %o automatic=%a' > /root/pkg-inventory.txt
install -d /root/pkg-export
pkg create -a -o /root/pkg-export
```

`pkg create` preserves package files and package metadata, not application configuration, databases, logs, or runtime state. For jails, generate the inventory and archives in that jail's filesystem. See [commands.md](references/commands.md) for archive inspection, local installation, and repository publishing.

## Manage Services After Package Changes

Manage affected services from the host where supported:

```sh
service -j "$JAIL" <service> status
service -j "$JAIL" <service> restart
sysrc -j "$JAIL" <service>_enable=YES
```

Use the equivalent `jexec "$JAIL" service ...` form when host-side jail service support is unavailable. Treat service enablement and package installation as separate decisions.

## Handle Repositories and System Upgrades Safely

- Configure filesystem-rooted jail repository files inside the jail, not in the host's `/usr/local/etc/pkg/repos`. Service jails share the host filesystem and package state, so repository changes inside them affect the host.
- Keep repository signing enabled. Install trusted keys or fingerprints through a separate trusted channel.
- Use `${ABI}` in repository URLs when the server layout is ABI-specific.
- Distinguish distribution-set jails, pkgbase jails, and source-built jails before updating base userland. Never mix their update mechanisms.
- After a major FreeBSD release change, rebuild or reinstall third-party packages for the new ABI.
- On pkgbase systems, review `.pkgnew` and `.pkgsave` files after upgrades; do not run `etcupdate`.

Follow [jails-and-upgrades.md](references/jails-and-upgrades.md) for exact base-system procedures and stop for approval before high-risk major upgrades.

## Validate the Result

After a transaction:

1. Re-run `pkg info <package>` or `pkg query` to confirm installed versions.
2. Run `pkg check -sa` when files or dependencies may have changed.
3. Run `pkg audit -F` for security-sensitive changes.
4. Review `pkg lock -l` and automatic-package state if relevant.
5. Check affected service status and application health.
6. Confirm that the host and intended target report the expected package state and transaction scope.

## Official Sources

Consult [sources.md](references/sources.md) for the complete source list. Primary references are the FreeBSD Handbook chapters on packages, jails, and updating FreeBSD, plus `pkg(8)`, `pkg.conf(5)`, `pkg-repository(5)`, and the command-specific `pkg-*(8)` man pages.
