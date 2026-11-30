# Official Sources

Facts were checked on 2026-11-29 against the FreeBSD 15.1-RELEASE and Ports.quarterly documentation baseline. Version-sensitive behavior is called out in the skill. Verify the target system's local man pages before execution.

## FreeBSD Handbook

- [Chapter 4: Installing Applications - Packages and Ports](https://docs.freebsd.org/en/books/handbook/ports/)
  - Binary package bootstrap and operations.
  - Quarterly versus Latest branches.
  - Repository configuration and poudriere clients.
  - Install, query, upgrade, audit, removal, automatic packages, cache cleanup, and locks.
- [Chapter 17: Jails](https://docs.freebsd.org/en/books/handbook/jails/)
  - Host-side `pkg -j` jail administration and ordinary in-jail commands.
  - Distribution-set, source-built, and pkgbase jail updates.
  - Major jail upgrades and forced package rebuilds.
  - `.pkgnew`, `.pkgsave`, and the prohibition on `etcupdate` for pkgbase.
- [Chapter 27: Updating and Upgrading FreeBSD](https://docs.freebsd.org/en/books/handbook/cutting-edge/)
  - ABI changes across major releases.
  - Host pkgbase patch and major-upgrade procedures.
  - Forced third-party package rebuilds after a major upgrade.

## Core Manual Pages

- [`pkg(7)` - bootstrap shim](https://man.freebsd.org/cgi/man.cgi?query=pkg&sektion=7&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly)
- [`pkg(8)` - package manipulation and global options](https://man.freebsd.org/cgi/man.cgi?query=pkg&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly)
- [`pkg.conf(5)` - configuration and repository fields](https://man.freebsd.org/cgi/man.cgi?query=pkg.conf&sektion=5&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly)
- [`pkg-repository(5)` - repository format and selection](https://man.freebsd.org/cgi/man.cgi?query=pkg-repository&sektion=5&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly)
- [`jexec(8)` - command execution inside a jail](https://man.freebsd.org/cgi/man.cgi?query=jexec&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly)
- [`jls(8)` - jail selection and inspection](https://man.freebsd.org/cgi/man.cgi?query=jls&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly)
- [`service(8)` - host-side jail service management](https://man.freebsd.org/cgi/man.cgi?query=service&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly)
- [`sysrc(8)` - jail-local rc.conf settings](https://man.freebsd.org/cgi/man.cgi?query=sysrc&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly)
- [`freebsd-base(7)` - base-system packages](https://man.freebsd.org/cgi/man.cgi?query=freebsd-base&sektion=7&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly)

## Upstream pkg Sources

Release-hosted manual pages can lag the installed pkg package. Repository-selection behavior was also checked on 2026-11-29 against upstream pkg commit `7b995e76d2aee52aea006b5667bd01f1142553ca`:

- [`pkg.conf(5)` - configuration and candidate selection](https://github.com/freebsd/pkg/blob/7b995e76d2aee52aea006b5667bd01f1142553ca/docs/pkg.conf.5)
- [`pkg-repository(5)` - installed-repository retention and migration](https://github.com/freebsd/pkg/blob/7b995e76d2aee52aea006b5667bd01f1142553ca/docs/pkg-repository.5)

Bootstrap compatibility behavior was checked against:

- [`src/main.c` - installed-pkg bootstrap compatibility handler](https://github.com/freebsd/pkg/blob/7b995e76d2aee52aea006b5667bd01f1142553ca/src/main.c)
- [`usr.sbin/pkg/pkg.c` - FreeBSD 15.1 base-system shim](https://github.com/freebsd/freebsd-src/blob/releng/15.1/usr.sbin/pkg/pkg.c)

## Package Operation Manual Pages

- [`pkg-add(8)`](https://man.freebsd.org/cgi/man.cgi?query=pkg-add&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly) - local and remote package archives.
- [`pkg-annotate(8)`](https://man.freebsd.org/cgi/man.cgi?query=pkg-annotate&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly) - freeform annotations.
- [`pkg-audit(8)`](https://man.freebsd.org/cgi/man.cgi?query=pkg-audit&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly) - vulnerability database checks.
- [`pkg-autoremove(8)`](https://man.freebsd.org/cgi/man.cgi?query=pkg-autoremove&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly) - orphaned automatic packages.
- [`pkg-check(8)`](https://man.freebsd.org/cgi/man.cgi?query=pkg-check&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly) - dependency, checksum, and metadata checks.
- [`pkg-clean(8)`](https://man.freebsd.org/cgi/man.cgi?query=pkg-clean&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly) - cache cleanup.
- [`pkg-create(8)`](https://man.freebsd.org/cgi/man.cgi?query=pkg-create&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly) - package archive export.
- [`pkg-delete(8)`](https://man.freebsd.org/cgi/man.cgi?query=pkg-delete&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly) - package removal.
- [`pkg-fetch(8)`](https://man.freebsd.org/cgi/man.cgi?query=pkg-fetch&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly) - download without installation.
- [`pkg-info(8)`](https://man.freebsd.org/cgi/man.cgi?query=pkg-info&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly) - installed package and archive information.
- [`pkg-install(8)`](https://man.freebsd.org/cgi/man.cgi?query=pkg-install&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly) - installation and reinstallation.
- [`pkg-key(8)`](https://man.freebsd.org/cgi/man.cgi?query=pkg-key&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly) - repository signing-key creation and extraction.
- [`pkg-lock(8)`](https://man.freebsd.org/cgi/man.cgi?query=pkg-lock&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly) - package locks.
- [`pkg-query(8)`](https://man.freebsd.org/cgi/man.cgi?query=pkg-query&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly) - installed database formats and selection.
- [`pkg-repo(8)`](https://man.freebsd.org/cgi/man.cgi?query=pkg-repo&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly) - catalogue creation and signing.
- [`pkg-repositories(8)`](https://man.freebsd.org/cgi/man.cgi?query=pkg-repositories&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly) - repository inspection and persistent enable/disable overrides.
- [`pkg-rquery(8)`](https://man.freebsd.org/cgi/man.cgi?query=pkg-rquery&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly) - remote catalogue queries.
- [`pkg-search(8)`](https://man.freebsd.org/cgi/man.cgi?query=pkg-search&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly) - available package search.
- [`pkg-set(8)`](https://man.freebsd.org/cgi/man.cgi?query=pkg-set&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly) - installed package metadata.
- [`pkg-shlib(8)`](https://man.freebsd.org/cgi/man.cgi?query=pkg-shlib&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly) - shared-library providers and consumers.
- [`pkg-unlock(8)`](https://man.freebsd.org/cgi/man.cgi?query=pkg-unlock&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly) - remove locks.
- [`pkg-update(8)`](https://man.freebsd.org/cgi/man.cgi?query=pkg-update&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly) - catalogue refresh.
- [`pkg-updating(8)`](https://man.freebsd.org/cgi/man.cgi?query=pkg-updating&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly) - Ports Collection update notices.
- [`pkg-upgrade(8)`](https://man.freebsd.org/cgi/man.cgi?query=pkg-upgrade&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly) - installed package upgrades.
- [`pkg-version(8)`](https://man.freebsd.org/cgi/man.cgi?query=pkg-version&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly) - version comparison and filtering.
- [`pkg-which(8)`](https://man.freebsd.org/cgi/man.cgi?query=pkg-which&sektion=8&manpath=FreeBSD+15.1-RELEASE+and+Ports.quarterly) - installed file ownership.

## Runtime Validation

A disposable directory jail on FreeBSD 15.1-RELEASE-p3 amd64 was tested on 2026-11-29 with host pkg 2.7.5 and jail pkg 2.9.2. The test exercised host-side jail installation, in-jail shim bootstrap, repository inspection, exact search, install/query, upgrade previews, locks, checksums, audit, annotations, archive creation/reinstallation, deletion, and autoremove previews. It confirmed that exact name search needs `-S name`, `pkg annotate -S` needs a tag, and mixed host/jail pkg versions can make repository catalogues unreadable across targeting models.

Installed `pkg(8)` accepts `bootstrap` as a compatibility command: without `-f` it reports that pkg is already installed, and with `-f` it delegates to `/usr/sbin/pkg bootstrap -f`. Upstream `src/main.c` contains the same handler at tags 2.5.1 through 2.9.4; installed pkg 2.7.5 and 2.5.1 were tested directly. `pkg help bootstrap` reports `'bootstrap' is not a valid command` because the compatibility handler runs before command-table lookup, so it cannot validate this command. The skill therefore uses explicit `/usr/sbin/pkg` forms for an actual bootstrap.

Read-only inspection of the VM's shipped `/etc/pkg/FreeBSD.conf` confirmed the `FreeBSD-ports-kmods` definition and the `FreeBSD-base` fingerprint path `/usr/share/keys/pkgbase-${VERSION_MAJOR}`. Custom signed repositories, repository branch transitions, pkgbase and distribution-set upgrades, and service-jail shared-state behavior were not exercised.

## Local Verification

On each target, use:

```sh
man pkg
man pkg.conf
man pkg-repository
man pkg-key
man freebsd-base
man service
man jls
pkg help <command>
man pkg-<command>
pkg -vv
freebsd-version -u
uname -m
```

Treat the installed manual pages as authoritative for that release, especially for pkgbase and `pkg repositories` actions.
