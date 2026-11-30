# `pkg` Command Reference

Use exact package names, origins, or versions for modifying commands. Replace angle-bracket placeholders before execution. Run host examples on the host; use `pkg -j <jail> ...` for a running jail or `jexec <jail> pkg ...` to run the jail's own pkg.

Verify local syntax with `man pkg`, `pkg help <command>`, or `man pkg-<command>`. Options can differ between releases.

## Bootstrap and Version

```sh
/usr/sbin/pkg -N
/usr/sbin/pkg bootstrap
env ASSUME_ALWAYS_YES=yes /usr/sbin/pkg bootstrap
/usr/sbin/pkg bootstrap -f
pkg --version
pkg -vv
```

- The base-system `pkg(7)` shim bootstraps the real `pkg(8)` on first use. It refuses noninteractive bootstrap unless `ASSUME_ALWAYS_YES=yes` or `-y` is supplied.
- `/usr/sbin/pkg -N` checks activation without bootstrapping. Its package count does not prove that the `pkg` package itself is installed.
- `/usr/sbin/pkg bootstrap -f` fetches and installs pkg even when it is already installed.
- Use `pkg info -e pkg`, and `pkg info -e pkg-devel` where applicable, to test package presence once pkg is available.
- Installed `pkg(8)` accepts `bootstrap` as a compatibility command. Without `-f` it prints `pkg(8) already installed, use -f to force.` and exits; with `-f` it delegates to `/usr/sbin/pkg bootstrap -f`. `pkg help bootstrap` does not list this handler and cannot validate it. Prefer the explicit `/usr/sbin/pkg` shim form for an actual bootstrap.
- `pkg -vv` shows resolved configuration as well as version information.
- Use `env PACKAGESITE='<approved-bootstrap-url>' /usr/sbin/pkg bootstrap` only for a deliberate bootstrap source. Bootstrap verifies signatures when configured.

Host-side jail operations require installed `pkg(8)` on the host, but the jail does not need its own pkg package. If the host has only the bootstrap shim, bootstrap the host with `/usr/sbin/pkg bootstrap` before using `pkg -j`; do not bootstrap the jail merely to enable host-side operations. Install pkg inside the jail only when an in-jail `pkg` command is wanted:

```sh
pkg -j <jail> info -e pkg
pkg -j <jail> install pkg
```

To invoke the jail's shim directly for an intentional in-jail bootstrap:

```sh
jexec <jail> /usr/sbin/pkg -N
jexec <jail> /usr/sbin/pkg bootstrap
```

For noninteractive in-jail bootstrap:

```sh
jexec <jail> env ASSUME_ALWAYS_YES=yes /usr/sbin/pkg bootstrap
```

## Catalogue Updates

```sh
pkg update
pkg update -f
pkg update -r <repository>
pkg install -U <package>
pkg upgrade -U
pkg search -U <pattern>
pkg rquery -U <format> <pattern>
```

- `pkg update` downloads repository catalogues only.
- `-f` forces a full catalogue refresh.
- `pkg update -r <repository>` updates only the named repository.
- Install, upgrade, search, fetch, rquery, and repository version comparison can update catalogues automatically. Use `-U` where documented to suppress that behavior.
- `REPO_AUTOUPDATE: NO` in `/usr/local/etc/pkg.conf` disables automatic updates globally.

## Search Available Packages

```sh
pkg search nginx
pkg search -e -S name nginx
pkg search -i nginx
pkg search -o nginx
pkg search -f nginx
pkg search -D nginx
pkg search -x -S name '^nginx$'
pkg search -g 'nginx-*'
pkg search -r <repository> nginx
pkg search -U nginx
```

Search examines repository catalogues, not installed state. The default search field is `pkg-name` (name and version), with case-sensitive regular-expression matching unless changed. Unanchored expressions match substrings. A term containing `/` defaults to origin search. Use `-S name` for name-only exact, glob, or regular-expression matching. Use `-e` for an exact `name-version` such as `curl-8.23.0`, or `-e -S name` for an exact package name. Use `-g` for globs, `-c` for comments, `-D` for descriptions, `-o` for origins, `-d` for dependencies, and `-R` for raw manifests.

## Inspect Installed Packages

```sh
pkg info
pkg info -a
pkg info -e <package>
pkg info -d <package>
pkg info -r <package>
pkg info -l <package>
pkg info -k <package>
pkg info -o <package>
pkg info -s <package>
pkg info -F <archive.pkg>
pkg info -R <package>
```

`pkg info -e` tests whether a package is installed. `-d` lists dependencies, `-r` lists reverse dependencies, `-l` lists installed files, `-k` reports lock state, `-o` reports origin, `-s` reports installed size, `-F` inspects a package archive, and `-R` prints the raw manifest.

Use `pkg query` for machine-readable selection:

```sh
pkg query '%n %v %o %a %k %R'
pkg query -e '%a = 0' %o
pkg query -e '%a = 1' %o
pkg query -e '%k = 1' %n
pkg query -e '%#r = 0' %o
pkg query %do <package>
pkg query %dn-%dv <package>
pkg query %ro <package>
pkg query '%Fp %Fs' <package>
pkg which /usr/local/bin/<program>
pkg which -p <program>
pkg shlib -P <libname.so.0>
pkg shlib -R <libname.so.0>
```

Useful format fields are `%n` name, `%v` version, `%o` origin, `%a` automatic flag, `%k` lock flag, `%R` repository, `%dn` dependency name, `%ro` reverse-dependency origin, `%Fp` installed path, and `%Fs` checksum. `pkg which` identifies the installed package owning a file. `pkg shlib` identifies installed providers or consumers of a shared library; it does not install a missing library.

## Inspect Remote Catalogues

```sh
pkg rquery '%n %v %o %R' <pattern>
pkg rquery -U '%n %v %R' <pattern>
pkg rquery -r <repository> '%n %v' <package>
pkg version -vR
pkg version -vR -l '<'
pkg version -t 1.5 1.5.1
```

`pkg rquery` queries remote catalogues, unlike `pkg query`. `pkg version -R` compares installed versions against repository catalogues. Its symbols are:

| Symbol | Meaning |
| --- | --- |
| `=` | Installed version is current |
| `<` | Installed version is older |
| `>` | Installed version is newer |
| `?` | Package is absent from the comparison source |
| `!` | Version comparison failed |

Use `-l '<'` to list packages older than the comparison source. `-L` excludes matching statuses rather than selecting them. Use `-r <repository>` for a single repository comparison; this implies `-R`. Use `-U` to prevent catalogue updates. `-t` compares two version strings directly.

## Fetch and Install

```sh
pkg fetch <package>
pkg fetch -d <package>
pkg fetch -u
pkg fetch -a
pkg fetch -d -o /root/package-download <package>
pkg install -n <package>
pkg install -F <package>
pkg install -U <package>
pkg install -r <repository> <package>
pkg install -A <package>
pkg install --autoremove <package>
pkg install <package>
pkg install -f <package>
pkg install -Rf <package>
```

- `pkg fetch` downloads without installing. It has no documented `-n` dry-run option.
- `pkg fetch -d` includes dependencies, `-u` fetches updates for installed packages, and `-a` fetches all available packages.
- `pkg fetch -o <directory>` writes distribution files under `<directory>/All`; create the destination first.
- `pkg install -n` previews, `-F` fetches only, `-U` prevents catalogue updates, and `-r` restricts repository selection.
- `pkg install -A` marks requested packages automatic. Missing dependencies are installed automatically and are normally autoremove candidates.
- `pkg install --autoremove` removes newly orphaned automatic packages after installation.
- `pkg install -f` reinstalls one package. `-Rf` also reinstalls packages that require it.
- Use `-I` or `--script-no-exec` only for a diagnosed, approved exception. `-I` neither runs nor records install/deinstall scripts; `--script-no-exec` suppresses execution but records them.

`pkg install` and `pkg upgrade` are not interchangeable: upgrade may update dependencies of selected packages more aggressively, while install focuses on satisfying the requested installation and its dependencies.

## Install a Local or Remote Archive

Inspect an archive before installing it:

```sh
pkg info -F /root/<package>.pkg
pkg add /root/<package>.pkg
pkg add -A /root/<package>.pkg
pkg add -f /root/<package>.pkg
pkg add <protocol>://<host>/<path>/<package>.pkg
```

- `pkg add` installs local files or explicitly protocol-qualified remote archives.
- For a regular local archive with unmet dependencies, pkg searches the same directory for suitable dependency archives.
- A stream supplied through stdin, a pipe, FIFO, or socket cannot satisfy unmet dependencies this way.
- `-A` marks installed archives automatic, `-f` forces reinstallation, `-q` quiets output, and `-M` accepts missing dependencies.
- `pkg add` has no documented dry-run option. Verify ABI compatibility and archive provenance first.
- Do not confuse installed `pkg(8) add` with the base-system bootstrap shim's `pkg add` path.

## Upgrade

```sh
pkg upgrade -n -U
pkg upgrade -n <package>
pkg upgrade -F
pkg upgrade -r <repository>
pkg upgrade -v
pkg upgrade
pkg upgrade -y
```

- `pkg upgrade` compares installed packages with catalogues and upgrades eligible packages.
- `-n` previews but can still update catalogues unless `-U` is also supplied.
- `-F` fetches without installing.
- `-r` restricts repository selection.
- `-v` upgrades vulnerable packages.
- `-f` forces reprocessing of the entire installed package set; reserve it for documented rebuilds such as a major ABI transition.
- `-y` assumes yes and belongs only in approved automation.

Review `/usr/ports/UPDATING` when a ports tree is available:

```sh
pkg updating
pkg updating -d 20260101
pkg updating <package>
pkg updating -f /root/UPDATING
```

`pkg updating` needs `/usr/ports/UPDATING` or an explicitly supplied file; it does not read repository catalogues.

## Delete and Autoremove

```sh
pkg delete -n <package>
pkg delete -n -R <package>
pkg delete -n --autoremove <package>
pkg delete <package>
pkg delete -R <package>
pkg delete --autoremove <package>
pkg delete -y <package>
pkg delete -n -a
pkg autoremove -n
pkg autoremove
pkg autoremove -q -n
```

- Ordinary deletion includes packages whose dependencies would become unsatisfied by the requested deletion.
- `-R` explicitly includes packages requiring the named package.
- `--autoremove` also removes newly orphaned automatic packages.
- `-a` deletes all installed packages except pkg itself unless exclusion patterns alter that set.
- `-G <glob>` excludes matching packages and changes the resulting deletion set.
- `pkg autoremove` removes only orphaned automatic packages. Its `-n` list is always printed; `-q -n` emits one name-version per line.
- `pkg delete -f` permits unresolved dependencies and is not a routine repair. Never use `pkg delete -a`, force deletion, or mass `-G` globs without explicit approval and a reviewed preview.

## Clean the Cache

```sh
pkg clean -n
pkg clean
pkg clean -n -a
pkg clean -a
```

Default `pkg clean` removes superseded packages and packages no longer provided. `-a` deletes all cached packages, including current ones. Cache cleanup does not remove installed software. `-q` suppresses output and `-y` assumes yes.

## Audit Vulnerabilities

```sh
pkg audit -F
pkg audit -r
pkg audit -q
pkg audit -Rjson
pkg audit -f /root/vuln.xml
pkg audit -F -f /root/vuln.xml
pkg -j <jail> audit -F
```

- `-F` fetches the vulnerability database before checking.
- `-r` includes packages that depend on vulnerable packages.
- `-q` suppresses hints.
- `-R[format]` emits raw output in `json`, `json-compact`, `ucl`, or `yaml`; the default is UCL.
- `-f` uses a local vulnerability database; with `-F`, pkg downloads to that file.
- `VULNXML_SITE` overrides the database URL.
- Auditing does not require a local ports tree.

Do not invent unsupported audit flags. In particular, the FreeBSD 15.1 man page does not document `-t`, `-v`, `-u`, or `-U` for this command.

## Check Dependencies and Files

```sh
pkg check -dna
pkg check -sa
pkg check -ma
pkg check -dn <package>
pkg check -d -y <package>
pkg -j <jail> check -sa
```

- `-d` finds and installs missing dependencies; combine with `-n` to report without installing.
- `-s` detects invalid installed-file checksums.
- `-m` compares package-database metadata with filesystem state.
- `-a` checks all packages.
- `-y` assumes yes when installing missing dependencies.

Investigate checksum failures before running `pkg install -f <package>`. Use `pkg query '%Fp %Fs' <package>`, `pkg info -l <package>`, and application logs to identify the affected files.

## Lock and Unlock

```sh
pkg lock <package>
pkg lock -l
pkg lock -a
pkg unlock <package>
pkg unlock -a
pkg lock --has-locked-packages
pkg -j <jail> lock <package>
```

Locks protect installed packages against reinstallation, upgrade, downgrade, or deletion, including dependency-driven changes. A lock does not prevent an unrelated new installation unless that transaction would modify the locked package. `-l` lists locks, `-a` selects every installed package, and `--has-locked-packages` supports scripting. There is no documented lock dry run.

## Automatic/Manual State and Annotations

```sh
pkg set -A 0 <package>
pkg set -A 1 <package>
pkg info -A <package>
pkg annotate -A <package> owner platform-team
pkg annotate -S <package> owner
pkg annotate -M <package> owner applications-team
pkg annotate -D <package> owner
```

`-A 0` marks a package manual and protects it from autoremove; `-A 1` marks it automatic. `pkg info -A` shows all annotations. `pkg set` changes database metadata and has no documented dry-run option, so confirm the package first. `pkg annotate` stores freeform package annotations; `-A` adds, `-M` modifies, `-S` shows, and `-D` deletes. Modifying commands can prompt for confirmation; use `-y` only in approved automation.

Do not rely on `pkg prime-list` or `pkg prime-origins` unless those aliases are defined in the target's pkg configuration. Use `pkg query -e '%a = 0' %o` for a portable manual-package origin list.

## Export, Restore, and Publish Archives

```sh
install -d /root/pkg-export
pkg create -a -o /root/pkg-export
pkg create -o /root/pkg-export <package>
pkg create -n -o /root/pkg-export <package>
pkg info -F /root/pkg-export/<package>.pkg
pkg add /root/pkg-export/<package>.pkg
```

- `pkg create -a` archives every installed package; otherwise name selected packages.
- `-o` selects the output directory.
- `-n` means do not overwrite existing archives; it is not a dry run.
- `-f` selects archive format: `tzst`, `txz`, `tbz`, `tgz`, or `tar`; the default is `tzst`.
- `pkg create` captures package files and package-database metadata. Back up configuration, databases, and runtime data separately.

To publish a repository, create a signing key if none exists with `pkg key --create -t rsa <private-key-file> > <public-key-file>`. Stage ABI-compatible `.pkg` archives and the repository `meta.conf`, then generate the catalogue:

```sh
pkg repo /usr/local/pkg/<repository> <private-key-file>
```

Signing is strongly recommended. Distribute the corresponding public key or fingerprint through a trusted channel. See [repositories.md](repositories.md) and `pkg-repo(8)` for signing and hash modes.

## Troubleshooting Order

1. **Wrong target:** Re-check `pkg -j`, the jail identity, and global `-r <rootdir>` before modifying anything.
2. **Missing command:** Run `/usr/sbin/pkg -N` to check activation, then bootstrap from an approved source with `/usr/sbin/pkg bootstrap`. Use `pkg info -e pkg` to test package presence once pkg is available.
3. **Repository mismatch:** Inspect `pkg -vv`, local repository files, enabled-state overrides, release, architecture, and `${ABI}` expansion. If host-side `pkg -j` reports a repository catalogue schema error, refresh with the same host pkg using `pkg -j <jail> update -f`, then continue using `pkg -j` for that jail. Do not refresh with the jail's older pkg merely to match it; that can recreate the mismatch. Alternatively, align the host and jail pkg versions and use the jail's own pkg consistently.
4. **Signature failure:** Stop. Verify the trusted key, catalogue URL, and release. Do not set `SIGNATURE_TYPE: NONE` to bypass it.
5. **No package found:** Search exact names and origins, check enabled repositories, refresh catalogues, and inspect `pkg rquery -r <repository>`.
6. **Unexpected version:** Remember that multiple repositories normally select the highest available version; use subcommand `-r <repository>` to constrain the source.
7. **Missing dependency:** Run `pkg check -dn`, then repair with `pkg check -d -y <package>` after reviewing the plan.
8. **Missing shared library:** Identify providers and consumers with `pkg shlib -P` and `pkg shlib -R`; repair through the package dependency graph rather than creating ad hoc symlinks.
9. **Checksum failure:** Preserve evidence, compare `pkg check -s` output with logs, and reinstall the identified package only after review.
10. **Locked package:** Inspect `pkg lock -l` and unlock only with approval.
11. **Unwanted orphan risk:** Inspect `%a` state and run `pkg autoremove -n` before cleanup.
12. **Broken pkgbase configuration merge:** Review `.pkgnew` and `.pkgsave` manually; never run `etcupdate` on pkgbase.

Never repair package state by editing SQLite directly or deleting `/var/db/pkg`.
