# FreeBSD Package Repositories

## Configuration Model

Use UCL repository definitions. The default main configuration is `/usr/local/etc/pkg.conf`; a `pkg.conf` file is not required. Repository configuration is searched in this order:

1. `/etc/pkg/`
2. `/usr/local/etc/pkg/repos/`

Files within one directory are processed alphabetically. A later definition of the same repository tag overrides fields defined earlier. Do not edit the packaged `/etc/pkg/FreeBSD.conf` merely to make a local change; place an override in `/usr/local/etc/pkg/repos/`.

Persistent enable/disable overrides under `$PKG_DBDIR/repos_state/` take precedence over configuration files. On releases that support `pkg repositories enable|disable|reset`, use those actions or inspect their effect. On older releases, edit the UCL configuration directly.

Inspect the effective state:

```sh
pkg -vv
pkg repositories
pkg repositories -l
pkg repositories -e
pkg repositories -d
pkg repositories <repository> disable
pkg repositories <repository> enable
pkg repositories <repository> reset
```

`reset` removes a persistent override and returns to the configuration-file state. Verify local support before using the action forms.

Global overrides include:

```sh
pkg -R <repository-configuration-directory> ...
pkg -C <pkg-configuration-file> ...
pkg -o CONSERVATIVE_UPGRADE=NO ...
pkg -o REPO_AUTOUPDATE=NO ...
```

Use global `-R` to select a repository configuration directory. Do not confuse it with subcommand `-r`, which selects a repository tag.

## Official Quarterly and Latest Branches

Quarterly supplies security fixes, bug fixes, and non-feature updates. Latest supplies newer upstream package versions and is not the conservative production default.

FreeBSD 15.x also ships `FreeBSD-ports-kmods` for Quarterly kernel modules matching the release minor version. Its URL is `pkg+https://pkg.FreeBSD.org/${ABI}/kmods_quarterly_${VERSION_MINOR}`, with the normal `/usr/share/keys/pkg` fingerprints. Inspect this tag along with `FreeBSD-ports`; do not point it at another release or ABI.

Inspect existing tags before writing an override. When the active tag is `FreeBSD-ports`, use the following complete signed Quarterly definition:

```ucl
FreeBSD-ports: {
    url: "pkg+https://pkg.freebsd.org/${ABI}/quarterly",
    mirror_type: "srv",
    signature_type: "fingerprints",
    fingerprints: "/usr/share/keys/pkg",
    enabled: yes,
    priority: 0
}
```

Save it as `/usr/local/etc/pkg/repos/FreeBSD.conf`, then refresh:

```sh
pkg update -f
pkg version -vR
```

To switch deliberately to Latest, change only the URL path:

```ucl
url: "pkg+https://pkg.freebsd.org/${ABI}/latest"
```

Keep the signing and mirror settings. Do not copy a repository tag from an example onto a system whose effective tag differs. Use `${ABI}` so the URL follows the host or jail release and architecture.

Preview the consequences of a branch change before upgrading:

```sh
pkg update -f
pkg version -vR
pkg upgrade -n -U
```

Review the full replacement and dependency plan. Do not silently change a production jail or host to Latest.

## Add a Signed Custom Repository

Obtain the repository URL, signing method, trusted public key or fingerprint, and ABI-specific path from the repository operator. Use HTTPS for network transport and keep catalogue signature verification enabled.

For a repository signed by `pkg repo` with a local key, configure `PUBKEY`:

```ucl
Internal: {
    url: "https://packages.example.invalid/${ABI}/stable",
    mirror_type: "none",
    signature_type: "pubkey",
    pubkey: "/usr/local/etc/pkg/keys/internal.pub",
    enabled: yes,
    priority: 10
}
```

Replace the example URL with the actual repository URL. Use `${ABI}` only when the server layout includes the ABI; some build farms instead use a build-set name such as `15amd64-default`. Use `mirror_type: "none"` for a direct URL. Use `mirror_type: "srv"` only with a `pkg+http://` or `pkg+https://` URL and correctly configured SRV records.

Install the public key through a trusted channel separate from the repository download:

```sh
install -d -m 0755 /usr/local/etc/pkg/keys
install -m 0644 /root/internal.pub /usr/local/etc/pkg/keys/internal.pub
```

Save the repository definition as `/usr/local/etc/pkg/repos/Internal.conf`, then test:

```sh
pkg -vv
pkg update -r Internal
pkg rquery -U -r Internal '%n %v %R' <package>
pkg install -n -r Internal <package>
```

`-r <repository>` works even when that repository is disabled. It is a transaction-level selection, not a substitute for configuring trust.

For an externally signed repository, use `FINGERPRINTS` instead:

```ucl
Internal: {
    url: "https://packages.example.invalid/${ABI}/stable",
    mirror_type: "none",
    signature_type: "fingerprints",
    fingerprints: "/usr/local/etc/pkg/fingerprints/internal",
    enabled: yes,
    priority: 10
}
```

Create `trusted/` and `revoked/` below the fingerprint directory. Trusted files use the documented form:

```ucl
function: sha256
fingerprint: "<sha256-of-public-key>"
```

Distribute fingerprints independently and securely. Never fetch the trust root only from the same unsigned channel it is supposed to authenticate.

`SIGNATURE_TYPE: NONE` disables repository signature checking. Do not use it as a normal custom-repository configuration or as a workaround for a failed signature. If an intentionally unsigned isolated test is explicitly approved, disclose that catalogues and packages have no repository signature protection.

## Repository Selection and Precedence

Higher numeric `PRIORITY` values are searched first. Default priority is `0`. However, priority is not an absolute version ceiling: with multiple repositories, pkg normally chooses the highest package version even when a lower version appears earlier. Naming an older version does not override this behavior.

Constrain the source when an exact repository matters:

```sh
pkg install -r Internal <package>
pkg upgrade -r Internal <package>
pkg fetch -r Internal <package>
pkg search -r Internal <pattern>
pkg rquery -r Internal '%n %v %R' <pattern>
pkg update -r Internal
```

Current upstream pkg documentation states that an installed package remains tied to the repository recorded in its `repository` annotation regardless of `CONSERVATIVE_UPGRADE`. The setting chooses among candidate repositories: `YES` prefers repository priority, or the newest version when priorities are unset; `NO` prefers the newest version and uses priority to break same-version ties. It does not move an installed package between repositories. Release-hosted FreeBSD manual pages can lag upstream pkg documentation, so verify the target's local `pkg.conf(5)` and `pkg-repository(5)` before relying on this behavior.

To deliberately move an installed package to another repository, preview and use an explicit source:

```sh
pkg upgrade -n -r Internal <package>
pkg upgrade -r Internal <package>
pkg install -n -f -r Internal <package>
pkg install -f -r Internal <package>
```

Use `upgrade -r` when the destination has a newer version; `install -f -r` reinstalls from the destination and also works when the version is unchanged. The `repository` annotation records package metadata:

```sh
pkg annotate -M <package> repository Internal
```

Changing that annotation alone does not fetch or reinstall package files. Confirm the result with `pkg query '%n %v %R' <package>`.

Inspect installed origins and repositories:

```sh
pkg query '%n %v %o %R'
```

Do not mix repositories with incompatible ABIs or conflicting package identities merely to obtain a higher version.

## Disable an Official Repository

To use only a custom repository, disable the effective official tag with a later override. For a system using `FreeBSD`:

```ucl
FreeBSD: { enabled: NO }
```

Save it as `/usr/local/etc/pkg/repos/FreeBSD.conf`. For a system using `FreeBSD-ports`, override that tag instead. Exclusive custom-repository use can also require disabling `FreeBSD-ports-kmods` on FreeBSD 15.x; otherwise kernel modules remain available from the official Quarterly repository. Alternatively, on supported releases:

```sh
pkg repositories <repository> disable
```

Refresh and confirm that the custom repository is the intended source:

```sh
pkg update -f
pkg repositories
pkg rquery '%n %v %R' <package>
```

Keep the official repository enabled unless exclusive custom-repository use is intended.

## Configure a Jail Repository

Each filesystem-rooted running jail reads repository files from its own filesystem. Writing `/usr/local/etc/pkg/repos/Internal.conf` on the host does not configure that jail. Service jails share the host filesystem, so repository changes inside a service jail affect the host.

Create and edit the jail-local file:

```sh
jexec <jail> mkdir -p /usr/local/etc/pkg/repos /usr/local/etc/pkg/keys
jexec <jail> vi /usr/local/etc/pkg/repos/Internal.conf
jexec <jail> install -m 0644 /root/internal.pub /usr/local/etc/pkg/keys/internal.pub
pkg -j <jail> update -r Internal
pkg -j <jail> -vv
```

Place `/root/internal.pub` inside the jail through an approved transfer method first. Alternatively, use host-side targeting after configuring the jail:

```sh
pkg -j <jail> update -r Internal
pkg -j <jail> rquery -U -r Internal '%n %v %R' <package>
```

Do not point several filesystem-rooted jails at the same writable repository state or package database. Shared read-only package archives are acceptable only when their ABI matches every consumer.

## Bootstrap from a Private Repository

The bootstrap shim uses `PACKAGESITE` before installed pkg repository configuration is available:

```sh
env PACKAGESITE='<approved-packagesite-url>' /usr/sbin/pkg bootstrap
```

For noninteractive operation, add `ASSUME_ALWAYS_YES=yes` to the environment. For a jail:

```sh
jexec <jail> env ASSUME_ALWAYS_YES=yes PACKAGESITE='<approved-packagesite-url>' /usr/sbin/pkg bootstrap
```

`pkg -j <jail> install pkg` installs the pkg package into the jail so an in-jail `pkg` command is available. Host-side `pkg -j` operations require installed `pkg(8)` on the host but do not require or bootstrap jail-local pkg. If the host has only the shim, bootstrap the host first; once host `pkg(8)` is installed, `pkg -j` does not bootstrap either environment. Use the explicit `/usr/sbin/pkg` shim form above when the host has no installed pkg or when `PACKAGESITE` must be supplied directly to the bootstrap shim. Installed `pkg(8)` accepts `bootstrap` as a compatibility command, but the explicit shim form is clearer for an actual bootstrap.

Configure normal signed repositories after bootstrap. Preserve `ABI` in the bootstrap URL when the server is ABI-specific. Do not disable signature verification to make bootstrap succeed.

## Publish a Small Signed Repository

Use ABI-compatible package archives and a valid `meta.conf` at the repository root. If no signing key exists, create one in a private directory and capture its public key:

```sh
install -d -m 0700 /root/pkg-repo-keys
pkg key --create -t rsa /root/pkg-repo-keys/internal > /root/internal.pub
```

`pkg key --create` overwrites an existing key file and writes the public key to standard output. Keep the private key off client systems and outside published repository content. Create archives with `pkg create`, then generate the version 2 catalogue with `pkg repo`:

```sh
pkg repo /usr/local/pkg/internal /root/pkg-repo-keys/internal
```

Optional hash mode reorganizes packages under `Hashed/`; add symlinks for compatibility when appropriate:

```sh
pkg repo -h -s /usr/local/pkg/internal <private-key-file>
```

`data.pkg` is the primary catalogue. `packagesite.pkg` is generated for backward compatibility but is deprecated. Share the matching public key through a trusted channel and configure clients with `SIGNATURE_TYPE: PUBKEY`.

Use the full procedures in `pkg-repo(8)` and `pkg-repository(5)` for external signing, fingerprints, metadata fields, and production repository layout.

## Repository Troubleshooting

- Inspect `pkg -vv` for the merged configuration, ABI, repository directories, and enabled state.
- Check for persistent `pkg repositories` overrides before blaming UCL files.
- Verify that a later same-tag file is not unintentionally replacing the URL or trust settings.
- Verify the key or fingerprint independently; never weaken trust to bypass a mismatch.
- Confirm the repository contains packages for the exact FreeBSD release and architecture.
- Use `pkg update -r <repository>` to isolate one failing repository.
- Use `-U` after a successful explicit update to prevent diagnostic queries from refreshing catalogues again.
