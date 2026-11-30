# Host, Jail, and FreeBSD Upgrade Workflows

## Package Targeting Models

The host and each filesystem-rooted jail have independent package databases, repository catalogues, caches, locks, installed files, and service state. Service jails share the host filesystem and package state; package operations inside them affect the host.

| Goal | Command |
| --- | --- |
| Manage host packages | `pkg <command>` |
| Manage a running jail from the host | `pkg -j <jail-name-or-jid> <command>` |
| Manage an offline installation root | `pkg -r <root-directory> <command>` |
| Manage a repository for one subcommand | `pkg <command> -r <repository-tag>` |

`pkg -j` matches a running jail's `jls` name or JID and runs the host's pkg binary against the jail database. The jail does not need its own pkg package for these operations. Use plain `jexec <jail> pkg <command>` to run the jail's own pkg when it is installed. Prefer the in-jail form when host and jail pkg versions differ; mixed versions can produce repository catalogue schema errors. The local package database schema is compatible within its major version. Use one targeting model per package operation.

Do not combine global `-j` and global `-r`. Global `-r` selects an installation root, while subcommand `-r` selects a repository.

## Paired Routine Operations

Run the host form on a non-jailed host. For a running jail, use the host-side form or execute the inside-jail form from a jail shell; do not run both.

| Operation | Host | Running jail from host | Inside jail |
| --- | --- | --- | --- |
| Inspect | `pkg info -a` | `pkg -j "$JAIL" info -a` | `pkg info -a` |
| Update catalogues | `pkg update` | `pkg -j "$JAIL" update` | `pkg update` |
| Search | `pkg search <pattern>` | `pkg -j "$JAIL" search <pattern>` | `pkg search <pattern>` |
| Preview install | `pkg install -n <package>` | `pkg -j "$JAIL" install -n <package>` | `pkg install -n <package>` |
| Install | `pkg install <package>` | `pkg -j "$JAIL" install <package>` | `pkg install <package>` |
| Preview upgrade | `pkg upgrade -n -U` | `pkg -j "$JAIL" upgrade -n -U` | `pkg upgrade -n -U` |
| Upgrade | `pkg upgrade` | `pkg -j "$JAIL" upgrade` | `pkg upgrade` |
| Audit | `pkg audit -F` | `pkg -j "$JAIL" audit -F` | `pkg audit -F` |
| Check files | `pkg check -sa` | `pkg -j "$JAIL" check -sa` | `pkg check -sa` |
| Preview delete | `pkg delete -n <package>` | `pkg -j "$JAIL" delete -n <package>` | `pkg delete -n <package>` |
| Delete | `pkg delete <package>` | `pkg -j "$JAIL" delete <package>` | `pkg delete <package>` |
| Preview autoremove | `pkg autoremove -n` | `pkg -j "$JAIL" autoremove -n` | `pkg autoremove -n` |
| Lock | `pkg lock <package>` | `pkg -j "$JAIL" lock <package>` | `pkg lock <package>` |

The host-side jail forms require installed `pkg(8)` on the host, but the jail does not need its own pkg package. If the host has only the bootstrap shim, bootstrap the host with `/usr/sbin/pkg bootstrap` before using `pkg -j`; for noninteractive use, run `env ASSUME_ALWAYS_YES=yes /usr/sbin/pkg bootstrap`. Do not bootstrap the jail merely to enable host-side operations. To install pkg inside the jail so `jexec` can run it:

```sh
pkg -j "$JAIL" info -e pkg
pkg -j "$JAIL" install pkg
```

To invoke the jail's base-system shim directly for an intentional in-jail bootstrap, use:

```sh
jexec "$JAIL" /usr/sbin/pkg -N
jexec "$JAIL" /usr/sbin/pkg bootstrap
```

For noninteractive in-jail bootstrap, use `jexec "$JAIL" env ASSUME_ALWAYS_YES=yes /usr/sbin/pkg bootstrap`. The explicit `/usr/sbin/pkg` path invokes `pkg(7)`. Installed `pkg(8)` accepts `bootstrap` as a compatibility command: without `-f` it reports that pkg is already installed, and with `-f` it delegates to `/usr/sbin/pkg bootstrap -f`. `pkg help bootstrap` does not list this handler and cannot validate it.

Set the jail name or JID and confirm it:

```sh
JAIL=web
jls -j "$JAIL" name jid path
pkg -j "$JAIL" info -a
if pkg -j "$JAIL" info -e pkg; then
    jexec "$JAIL" pkg info -a
fi
```

Confirm that the reported name or JID and the host-side inventory belong to the intended jail before modifying it. Run the optional in-jail inventory only when jail-local pkg is installed; it is not required for host-side operations.

## Repository and Configuration Placement

For filesystem-rooted jails, repository definitions live under the jail's `/etc/pkg/` and `/usr/local/etc/pkg/repos/`. Jail pkg configuration lives under the jail's `/usr/local/etc/pkg.conf`. The package database and cache normally live under the jail's `/var/db/pkg` and `/var/cache/pkg`. Service jails instead share the host filesystem and package state, so repository or configuration changes inside them affect the host.

Configure the jail locally:

```sh
jexec "$JAIL" mkdir -p /usr/local/etc/pkg/repos
jexec "$JAIL" vi /usr/local/etc/pkg/repos/Internal.conf
pkg -j "$JAIL" update
```

For filesystem-rooted jails, do not edit the host's repository file and expect the jail to inherit it. Copy trust material through a separate trusted transfer, and verify it inside the jail.

## Service Management

Package transactions and service state are separate. Manage affected jail services from the host where supported:

```sh
service -j "$JAIL" <service> status
service -j "$JAIL" <service> restart
sysrc -j "$JAIL" <service>_enable=YES
```

The equivalent in-jail forms are:

```sh
jexec "$JAIL" service <service> status
jexec "$JAIL" service <service> restart
```

Do not assume installing a package enables or starts its service. Review package messages, `rc.conf`, and application health after changes.

## Choose the Correct Base-System Update Mechanism

A jail has no kernel; it uses the host kernel. Base userland and third-party packages are separate update concerns.

| Jail userland source | Base-system update mechanism |
| --- | --- |
| Distribution set (`base.txz`) | `freebsd-update` from the host, using `-j` |
| Base packages (`pkgbase`, FreeBSD 15.0+) | `pkg` against `FreeBSD-base` |
| Custom source build | Source `make installworld` and `make distribution` procedure |

Never mix these mechanisms on the same jail. Identify the provisioning method before updating. Distribution-set jails must be updated from the host because default jail restrictions on `chflags(1)` can prevent replacing protected userland files from inside.

On OpenZFS, snapshot the jail dataset before an upgrade:

```sh
zfs snapshot zroot/jails/containers/<jail>@preupgrade
```

Rollback is a destructive recovery action requiring approval and a stopped jail:

```sh
service jail stop <jail>
zfs rollback zroot/jails/containers/<jail>@preupgrade
service jail start <jail>
```

Snapshot the template instead for a NullFS thin jail. A classic jail created with `mkdir` is not its own ZFS dataset.

## Distribution-Set Jail Patch Update

Run on the host:

```sh
freebsd-update -j <jail> fetch install
service jail restart <jail>
```

This updates the existing FreeBSD release to its latest patch level. Upgrade and reboot the host first when moving the jail to a newer major or minor release.

## Distribution-Set Jail Major or Minor Upgrade

Use the exact supported target release and follow the Handbook. The documented sequence is:

```sh
freebsd-update -j <jail> -r <target-release> upgrade
freebsd-update -j <jail> install
service jail restart <jail>
freebsd-update -j <jail> install
service jail restart <jail>
```

Run `install` twice intentionally: the first writes new userland, the restart permits replacing components that were in use, and the second finishes the update.

After a major FreeBSD release change, rebuild third-party packages for the new ABI:

```sh
pkg -j <jail> upgrade -f
service jail restart <jail>
```

For a host, the documented forced rebuild form is:

```sh
pkg-static upgrade -f
```

Do not skip supported major releases. Back up application data and prefer rebuilding jails from fresh templates for major transitions when practical.

## pkgbase Host Updates

pkgbase manages base-system files as packages. FreeBSD 15.x ships the `FreeBSD-base` definition in `/etc/pkg/FreeBSD.conf`, disabled by default. Enable that shipped definition deliberately rather than recreating it from a generic example. On releases that support repository actions:

```sh
pkg repositories FreeBSD-base enable
pkg repositories
pkg -vv
```

On older pkg versions, place an enable-only override in `/usr/local/etc/pkg/repos/FreeBSD.conf`. If the full definition must be recreated, the FreeBSD 15.1 shipped trust settings are:

```ucl
FreeBSD-base {
    url = "pkg+https://pkg.FreeBSD.org/${ABI}/base_release_${VERSION_MINOR}";
    mirror_type = "srv";
    signature_type = "fingerprints";
    fingerprints = "/usr/share/keys/pkgbase-${VERSION_MAJOR}";
    enabled = yes;
}
```

Do not substitute the ports fingerprint directory `/usr/share/keys/pkg`. A wrong pkgbase fingerprint path can produce `pkg: No trusted public keys found` while exiting zero and processing no packages. Confirm that the update output lists the expected base packages.

For a patch update within the same minor release, the normal `${VERSION_MINOR}` expansion selects the installed release's package set. A move to a new minor release requires an explicit target override. For the documented FreeBSD 15.0-to-15.1 upgrade:

```sh
pkg -o VERSION_MINOR=1 update -r FreeBSD-base
pkg -o VERSION_MINOR=1 upgrade -n -U -r FreeBSD-base
pkg -o VERSION_MINOR=1 upgrade -r FreeBSD-base
shutdown -r now
```

The override applies to repository URL expansion; without it, a 15.0 system resolves `${VERSION_MINOR}` to `0` and selects the 15.0 package set. Review the dry-run transaction before running the real upgrade.

Do not run `freebsd-update` on a pkgbase installation. Do not run `etcupdate` on pkgbase: pkg performs three-way configuration merging itself.

After a pkgbase upgrade, inspect `/etc` for unresolved configuration files:

- `<file>.pkgnew`: pkg could not automatically complete the merge and preserved the new version.
- `<file>.pkgsave`: pkg replaced a previously unowned file and preserved the old copy.

Review and reconcile these files manually. Preserve local changes before removing either copy.

## pkgbase Jail Updates

For a running pkgbase jail, execute ordinary pkg commands from the host or inside the jail:

```sh
pkg -j "$JAIL" update
pkg -j "$JAIL" upgrade
service jail restart "$JAIL"
```

The Handbook also documents operating on an offline pkgbase jail root from the host:

```sh
pkg -r /usr/local/jails/containers/<jail> update
pkg -r /usr/local/jails/containers/<jail> upgrade
service jail restart <jail>
```

Use the root-directory form only for that documented root workflow. It does not replace `pkg -j` for ordinary running-jail operations.

Ensure the jail has the correct signed `FreeBSD-base` repository enabled before updating. Review `.pkgnew` and `.pkgsave` files inside the jail after the transaction. Never apply `freebsd-update` to a pkgbase jail.

## Major pkgbase Upgrades

Treat a major pkgbase release transition as a high-risk, release-specific operation, not routine package maintenance. Stop and obtain explicit approval before proceeding.

At minimum:

1. Verify the current release, target release, ABI, and supported upgrade path in the current FreeBSD Handbook.
2. Back up application data and configuration. Prefer a ZFS boot environment where available.
3. Save non-base package origins with `pkg query -e '%a = 0' %o`; do not assume configured `pkg prime-origins` aliases exist.
4. Follow the Handbook's exact `pkg-static`, `ABI`, `FreeBSD-base`, lock, and reboot sequence for that release pair.
5. Reconcile `.pkgnew` and `.pkgsave` files manually.
6. Reinstall or rebuild third-party packages for the new ABI and validate services.

Do not improvise cross-version `ABI` overrides, mix `freebsd-update` with pkgbase, or run `etcupdate`. The official procedure contains release-specific precautions that must be read before execution.

## Thin Jails

An OpenZFS thin jail cloned from a template does not track later template updates. Either update each clone in place or refresh the template and create new clones. For major upgrades, fresh templates and re-cloning usually preserve sharing better than rewriting every clone.

A NullFS thin jail shares base userland with its template; update the template from the host rather than updating shared files independently in each clone. When the host release differs from the template release, supply the template's actual `--currently-running` value as documented.

## Post-Upgrade Validation

Run in the host or intended jail:

```sh
freebsd-version -u
pkg info -a
pkg check -sa
pkg audit -F
pkg lock -l
```

For a jail, confirm from the host:

```sh
jexec "$JAIL" freebsd-version -u
pkg -j "$JAIL" check -sa
service -j "$JAIL" <service> status
```

Check application health, repository selection, configuration merges, and host/jail release compatibility before declaring success.
