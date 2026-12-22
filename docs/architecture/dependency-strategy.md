# Dependency strategy: EL9 / PHP 8.5.14

Status: **decided for P03**, encoded in `profiles/requirements/el9-8.5.sh` (operator requirements contract), `profiles/os/el9.sh` and `profiles/php/8.5.sh`, and printed by `./build.sh plan 8.5.14`. Profile format: [profiles.md](profiles.md). Background inventory: [dependency-map.md](dependency-map.md). Evidence tags **[R] [H] [X] [A] [U]**, finding IDs **F-xx** and observation IDs **O-xx** as in [repository-audit.md](repository-audit.md) and [cwp-compatibility.md §6](cwp-compatibility.md#6-missing-observations).

## 1. Three kinds of evidence, kept apart

| Kind | Source | How it appears in the profile and plan |
| --- | --- | --- |
| **Upstream requirement** | The verified PHP 8.5.14 release archive (sha256 and signature checked, §2), read only, never built or run | `need-basis` `upstream` |
| **Builder requirement** | The builder's own phases (for example `tar` and `xz` to unpack the archive) | `need-basis` `builder` |
| **Documented, not re-verified** | [dependency-map.md](dependency-map.md), derived from the legacy scripts | `need-basis` `dep-map` |
| **Confirmed observation** | V1 on the disposable EL9 CWP test server, December 2026: toolchain query, O-01 (installed packages), O-03 (linker), O-04 (repositories), O-18 (filesystems), O-19 (PostgreSQL), D-1 package contents and signatures | `OS_OBSERVED_PRESENT` / `OS_OBSERVED_ABSENT` (the plan prints `V1: installed`, `absent` or `not observed`); `repo-basis` `observed`; open items with status `confirmed` |
| **Assumption** | Repository assignments not covered by O-04, runtime package names | `repo-basis` `assumed`; the plan lists the observed exceptions |

Observations are point-in-time and partial, and come from one disposable test server. Observed RPM versions and releases are recorded here for traceability, never in the profiles, so that OS updates do not invalidate them. Availability of a package does not imply that it is installed, compatible, or that its repository is trusted. Presence of a package does not prove it is needed, and absence does not prove it is not; the plan therefore classifies V1 results against the computed requirements (installed and needed, installed and not needed, absent and needed, absent and not needed) and never reports a prerequisite as satisfied. The `check` command (P04) re-checks every package on the target host.

## 2. Toolchain, from the release archive

The archive `php-8.5.14.tar.xz` was downloaded once to a scratch directory, its sha256 compared with the php.net release record, and its signature verified with the php.net keyring (provenance in `profiles/php/8.5.versions`). It was inspected with `tar` and `grep` only.

| Package | Decision | Evidence |
| --- | --- | --- |
| `gcc`, `make`, `pkgconf-pkg-config` | Needed | C build; every library option uses `PKG_CHECK_MODULES` |
| `gcc-c++` | Needed (intl) | `ext/intl` requires C++17 |
| `autoconf` | Needed (phpize) | `phpize` runs `autoconf` and `autoheader` for each separately built extension |
| `tar`, `xz` | Needed (builder) | unpack the `.tar.xz` archive |
| `bison`, `re2c` | **Not needed** | Release archives ship the generated parsers and scanners; `build/php.m4` requires the generators only when those files are missing |
| `libtool` | **Not needed** | php-src and the installed `phpize` bring `libtool.m4` and `ltmain.sh` |
| `automake` | **Not needed** | neither `configure` nor `phpize` uses it |
| `cmake` | **Not needed** | no library is built from source |
| `gettext-devel` | **Not needed** | glibc provides `libintl.h` and `bindtextdomain` for `--with-gettext` |

V1 found `automake` installed (not needed) and `libtool bison re2c cmake` absent (not needed); O-04 showed `re2c` available from EPEL, which is not needed either. This corrects the toolchain row of the dependency map, which was taken from a legacy PHP 8.4 script.

## 3. Libraries

Repository column: **observed** in O-04 or O-19, otherwise assumed.

| Library | Decision | Build package (repository) | Runtime | Notes |
| --- | --- | --- | --- | --- |
| PCRE2 | **Bundled** with php-src 8.5.14, JIT on | none | bundled | No `--with-external-pcre`, no system or private PCRE2 (F-01). The CWP linker path exposes another copy (§10); D-4 and D-10 |
| OpenSSL 3 | System | `openssl-devel` (appstream) | `openssl-libs`, distribution RPM | No path argument; never `/usr/local/opensslso` (F-05); AC-07 |
| libzip | System | `libzip-devel` (appstream) | distribution RPM | Replaces any private libzip; the CWP Security Audit alert on `/opt/php-build-deps/lib64/libzip.so.5.5` (§5) concerned such a private copy |
| libavif | System | `libavif-devel` (epel, **observed**, 1.1.1) | approved-repository RPM | Never a source build into `/usr` (F-06); O-05 checks RPM integrity on production |
| libsodium | System | `libsodium-devel` (epel, **observed**, 1.0.18) | approved-repository RPM | `--with-sodium`; no PECL libsodium |
| IMAP / c-client | **CWP repository RPMs, preferred candidate (D-1, §3.2)** | `uw-imap-devel` (CWP repository, observed; not an approved repository) | `libc-client`, pending | No private build unless integration fails or provenance cannot be approved |
| Kerberos | System | `krb5-devel` (appstream) | `krb5-libs`, distribution RPM | GSSAPI for libc-client |
| ImageMagick | System | `ImageMagick-devel` (epel, **observed**, 6.9.13) | approved-repository RPM | For the imagick extension |
| oniguruma | System | `oniguruma-devel` (crb, **observed**, 6.9.6) | runtime `oniguruma` from appstream | mbstring regex |
| ICU | System | `libicu-devel` (appstream) | distribution RPM | intl, with `gcc-c++` |
| libargon2 | System | `libargon2-devel` (epel, **observed**, 20171227; the dependency map assumed crb) | runtime from appstream | `--with-password-argon2` |
| libtidy | System | `libtidy-devel` (epel, **observed**, 5.8.0; assumed crb before) | approved-repository RPM | `--with-tidy` |
| aspell | System | `aspell-devel` (crb, **observed**, 0.60.8; assumed appstream before) | from crb | pspell, conditional on Q-07 |
| libpq (PostgreSQL client) | System | `libpq-devel` (appstream, **observed**) | `libpq`, distribution RPM, installed on the baseline | `--with-pgsql` and `--with-pdo-pgsql`, operator requirement (§3.1) |

The operator requirements contract (`profiles/requirements/el9-8.5.sh`, [profiles.md §5.3](profiles.md#53-requirements-contract)) names, per capability, the build packages and runtime libraries above. Removing one from the OS profile, for example `libpq-devel` or `libpq`, is rejected with exit 8.

### 3.1 PostgreSQL

Approved operator requirement (Prompt 03A): `pgsql` and `pdo_pgsql` are required from the first release, for a planned Laravel application. MySQL (`mysqli`, `pdo_mysql`, mysqlnd and the compiled-in socket) is kept unchanged; both drivers are built together.

- Both options are given **without a path**. PHP 8.5.14 then looks for `libpq >= 10.0` through pkg-config (`PHP_SETUP_PGSQL` in `build/php.m4`).
- **V1 evidence** (confirmed observation): on AlmaLinux 9 x86_64, `libpq` and `libpq-devel` of major version 13 are available from AppStream. `libpq-devel` contains `/usr/bin/pg_config`, `/usr/include/libpq-fe.h`, `/usr/lib64/libpq.so` and `/usr/lib64/pkgconfig/libpq.pc`, so pkg-config can find libpq. The build dependency is `libpq-devel` and the runtime dependency `libpq`, both distribution RPMs. The RPM release is not recorded in the profile, so routine OS updates do not invalidate it. No external PostgreSQL repository and no private libpq build are needed on this evidence. Package availability and contents are verified; **compilation and runtime integration are not**.
- If pkg-config does not find libpq, configure falls back to `pg_config` and searches `/usr/local/pgsql/bin`, `/usr/local/bin`, `/usr/local` and `/usr/local/pgsql`. A stray PostgreSQL there could be linked silently. The clean build environment keeps `/usr/local/bin` off `PATH`, but the fallback loop names those paths explicitly, so P05 must check `config.log` for the pkg-config result and the verify phase must check that `libpq.so` resolves to the RPM-owned file (D-9, AC-39).
- Only the client library is needed. No PostgreSQL server is installed, no cluster is initialized, and no external repository (such as the PostgreSQL project's own) is enabled. **O-19 (confirmed):** `libpq` is already installed on the baseline in the same version as the AppStream `libpq-devel`; no PostgreSQL server and no PGDG packages are installed. On this baseline only `libpq-devel` needs installing; the installed runtime is used as it is. External repository configuration is unverified; if a server carries another libpq, the operator decides and the builder does not replace it.
- Functional tests use a disposable PostgreSQL instance started by the integration harness, never production credentials ([el9-integration.md](../testing/el9-integration.md), AC-38).

The `postgresql` and `mysql` capabilities of the requirements contract record the requirement, so an edit of the PHP or OS profile that drops or downgrades `pgsql`, `pdo_pgsql`, `mysqli`, `pdo_mysql`, their configure arguments, `libpq-devel` or `libpq` is rejected ([profiles.md §5.3](profiles.md#53-requirements-contract)).

### 3.2 IMAP and c-client (D-1)

Evidence from V1 (confirmed), recorded without the RPM release in the profile:

- **Availability (O-04):** `uw-imap-devel` version 2007f is available for x86_64 only from the CWP repository.
- **Contents:** `/usr/include/imap/c-client.h`, `mail.h`, `sslio.h` and `/usr/lib64/libc-client.so`. It requires `libc-client` of exactly the same version and release.
- **Runtime requirements of libc-client:** `libssl.so.3`, `libcrypto.so.3` (`OPENSSL_3.0.0`), `libgssapi_krb5.so.2`, `libkrb5.so.3`, `libpam.so.0`. No OpenSSL 1.1 dependency.
- **Baseline (O-01):** `libc-client` is already installed, in exactly the version that `uw-imap-devel` requires; `uw-imap-devel` is not installed.
- **Provenance:** both RPMs were downloaded over HTTPS from the CWP repository (`gpgcheck=1`, local CWP signing key) without installation and passed `rpmkeys --checksig --verbose`: header RSA/SHA256, header SHA256 digest, payload SHA256 digest and RSA/SHA256 signature OK, signing key ID `FD087BA9`. The configured key's fingerprint is `A80DF100803C494C5D4658C733107114FD087BA9`, whose short ID matches.

Decision (operator): these RPMs are the **preferred EL9 implementation** instead of a private c-client build. The imap extension stays the pinned `SirLouen/pecl-mail-imap` fork 1.1.2 (Q-02), built against `uw-imap-devel` with SSL and Kerberos, and runs with the matching `libc-client`. GPG checks are never disabled.

Still open, so D-1 stays pending and the plan keeps `package:uw-imap-devel` as a blocker without naming a repository:

1. independent confirmation of the full signing-key fingerprint (from a source other than the repository itself);
2. PHP 8.5 compilation of the extension (P08);
3. CLI and FPM loading and runtime library resolution (AC-11, AC-14);
4. functional IMAP integration (AC-11).

A private c-client build is considered only if integration fails or the provenance cannot be approved.

### 3.3 Redis and Valkey

PHP Redis support is required (operator decision). The PHP side is the phpredis extension: `redis`, `redis.so`, class `Redis`. It works with a Redis server on EL9 and a Valkey server on future EL10 profiles; the server is not a dependency of the builder. The disposable backend that the integration harness starts is profile data (`OS_TEST_BACKENDS`: `redis`/`redis-server` on EL9), so an EL10 profile names `valkey`/`valkey-server` without code changes, and the harness never assumes the executable is `redis-server`. The builder never installs, replaces, enables, restarts or reconfigures a Redis or Valkey service, and tests never touch production data. EL9 with PHP 8.5 remains the only supported combination.

The server is independent of the PHP build in both directions: compiling PHP never installs or configures a database server, even though CWP's own selector may install a Redis server when Redis is selected (operator-reported, architecture §22). Local and remote Redis-compatible backends are supported, existing Redis and Valkey installations are preserved, and CWP Rspamd's dedicated Redis instance is never used.

### 3.4 Package state on a host (O-01, for P04)

The OS profile always declares the complete dependency set, whatever a particular baseline has installed. The `check` command (P04) resolves the state of each selected package on the host, without assuming that the CWP PHP selector ever ran:

| State | Meaning | Action |
| --- | --- | --- |
| installed and compatible | the installed version satisfies the requirement | nothing; never reinstalled |
| installed but incompatible | installed, but the version or provider does not satisfy the requirement (for example `libc-client` not matching `uw-imap-devel`) | stop with a diagnostic; no replacement |
| missing but available | available from an enabled distribution or approved repository | listed for installation |
| missing and unavailable | no enabled repository provides it | stop with the repository that should provide it |
| conflicting versions | installed packages require different versions of one dependency | stop with both requirements |

Resolution is idempotent: a second run with the same state plans no installation. Observed versions are never hard-coded; compatibility is judged from the package's own dependency metadata.

## 4. Runtime dependency strategy

For every library PHP needs at runtime, the first option that works is used:

1. **Distribution RPM** (BaseOS, AppStream).
2. **RPM from an approved repository** (CRB, EPEL). Approved repositories are verified, never enabled, by the builder (Q-03).
3. **Locally built, versioned RPM**, owned by the RPM database, with a recorded spec and source digest. Not built in P03.
4. **Isolated private library** under a versioned, builder-owned prefix (dependency map §7.2), statically linked where possible, never in a global linker path, never registered with `ldconfig`.

Current outcome: every required library is covered by steps 1 and 2, except c-client (D-1). The plan states `private runtime libraries planned: none (1 pending decision)`.

## 5. CWP Security Audit

Background: on servers built with the legacy scripts, CWP's Security Audit reported alerts for libraries under a private prefix, such as `/opt/php-build-deps/lib64/libzip.so.5.5`. What CWP checks, how it decides, and how it treats RPM-owned files is not documented and was not observed **[U]**.

Principles for the builder:

- Prefer RPM-owned libraries (§4) because they are verifiable (`rpm -V`), updated with the OS, and remove a private copy that has to be maintained, not because they might avoid an alert.
- Do not relocate persistent runtime libraries merely to avoid monitoring. A private library, if one is ever needed, lives in a documented, versioned location that monitoring can see.
- Do not disable, configure around or modify the CWP Security Audit.
- Do not assume RPM ownership removes alerts. Q-10 measures it on the test server: after a build, record which builder-owned and RPM-owned files the audit reports, and treat any alert as a finding to explain, not to hide.
- Keep build-time files (sources, objects, staging) out of persistent runtime locations, and remove the workspace after success, so that temporary build artefacts are not mistaken for installed libraries.

## 6. Separation of concerns

| Concern | Location | Owner | Lifetime |
| --- | --- | --- | --- |
| Builder installation | Git checkout at a tagged commit, for example `/opt/cwp-php-builder` (Q-06) | operator | until replaced |
| Downloads | `/var/lib/cwp-php-builder/cache/<sha256>` | builder | content-addressed, kept |
| Temporary workspace | `/var/lib/cwp-php-builder/work/<run-id>/{src,build,tmp}` | builder | deleted after success (kept on failure) |
| Staging | `/var/lib/cwp-php-builder/work/<run-id>/stage` | builder | until the candidate is prepared |
| Activation candidate | `/opt/alt/php-fpm85/usr.new-<build-id>` (same filesystem as the live tree) | builder | until activated or discarded |
| Failed candidates | `/opt/alt/php-fpm85/usr.failed-<operation-id>` | builder | kept for diagnosis |
| Persistent runtime dependencies | RPM database (§4); a private prefix only by decision | RPM / builder | with the PHP installation that needs them |
| PHP runtime | `/opt/alt/php-fpm85/usr` (CWP contract) | builder, with CWP-owned user pools | until replaced |
| Rollback | `/opt/alt/php-fpm85/usr.prev-<operation-id>`, `backups/` | builder | retention N=1 (Q-05) |
| Manifests and journal | `/var/lib/cwp-php-builder/manifests/`, `journal/` | builder | kept |

## 7. Workspace location (Q-09)

The workspace candidate `/usr/local/src/cwp-php-builder/` was evaluated against the architecture default `/var/lib/cwp-php-builder/work/`.

| Criterion | `/var/lib/cwp-php-builder/work` | `/usr/local/src/cwp-php-builder` |
| --- | --- | --- |
| Capacity | Usually the root filesystem; O-18 measures it | Usually the root filesystem too; no advantage |
| `noexec` | `/var` is rarely `noexec`; `/var/tmp` sometimes is, which is why the workspace avoids it. `check` reports execution from evidence; the build probes it actively before compiling (P04-D2) | `/usr/local` is rarely `noexec`; same checks needed |
| Permissions | Inside the builder's `0700 root` state directory | `/usr/local/src` is `0755` and shared; a private `0700` subdirectory is required |
| Ownership | Only the builder writes under its state directory | Shared: CWP hooks change into `/usr/local/src` (`hooks/el9/8.5/external_modules/pspell.sh:27`, `ssh2.sh:22`) and legacy builders delete and recreate `/usr/local/src/php-build` (`builders/build-php-fpm85-el9.sh:101-103`) **[R]** |
| Cleanup | Workspace deletion stays inside a builder-owned tree | Must never touch neighbours written by CWP or legacy scripts |
| Concurrency | Lock and workspace in one tree | CWP's own build runs may use the same parent at the same time |
| Atomic activation | Not affected: the candidate is assembled on the target filesystem under `/opt/alt` | Same |
| Filesystem boundaries | Staging → candidate is a copy across filesystems in both cases | Same |
| Rollback | Not affected (previous tree under `/opt/alt`) | Same |
| CWP upgrades | CWP does not manage `/var/lib/cwp-php-builder` **[A]** | CWP scripts use the parent directory; an update could clean or reuse it **[U]** |
| Integrity monitoring | Separate from the PHP runtime and from the `/usr/local` tree linked to the incident (F-01) | Inside `/usr/local`, where monitoring and the incident review look for unexpected binaries and libraries; build objects there add noise |

Recommendation: keep `/var/lib/cwp-php-builder/work/<run-id>` as the default, and support an explicitly configured alternative workspace that `check` validates like the default (§11). Q-09 records that choice.

O-18 (confirmed, test server only): an XFS root filesystem of about 44 GB with about 40 GB free, shared by `/tmp`, `/var/tmp`, `/var/lib`, `/opt` and `/usr/local/src`; no `noexec`; user and group quotas enabled. This is one provider's layout and is not assumed elsewhere.

## 8. Repositories

- `baseos` and `appstream`: distribution, expected enabled.
- `crb` and `epel`: approved by the operator; the builder verifies that they are enabled and prints the exact commands if not, but never enables them (Q-03 default).
- No other repository is used. The CWP repository provides `uw-imap-devel` and `libc-client` (D-1, §3.2); it may appear in a profile only after the operator approves it, which needs the independent fingerprint confirmation. Packages are always installed with signature checks.

## 9. Outstanding observations

Answered in V1 and recorded as confirmed evidence: O-01, O-03, O-04, O-06, O-07, O-12, O-18, O-19, O-20, O-21 (CSF baseline), O-22 (fresh filesystem baseline and inherited INI files), O-23 (mixed OpenSSL in the CWP global PHP and lsphp), O-24 (cwp-php-libs), O-25 (cross-phase PCRE2 contamination on a production host), O-26 (production PCRE2 integrity differences), O-10 (MySQL socket), O-05 (libavif build input contamination), O-15 (SELinux disabled on the test server). Outstanding:

None. Every V1 observation is answered; P04 rediscovers each one at run time.

Also outstanding outside the observation list: the independent fingerprint confirmation for D-1 (§3.2).

## 10. Global linker exposure (O-03)

O-03 (confirmed) on a fresh EL9 CWP test server:

- `/etc/ld.so.conf.d/cwp-php-libs.conf` adds the `/usr/local` library directories (`lib` and `lib64`); `/etc/ld.so.conf.d/cwpsecure-tools.conf` adds `/usr/lib`.
- The dynamic linker cache lists `libpcre2-8.so.0` both from the `/usr/local` library directory and from `/lib64`, and the development link `libpcre2-8.so` only from `/usr/local`. `libssl.so.3` and `libcrypto.so.3` come from `/lib64`.

This confirms that a CWP-provided PCRE2 is globally exposed on the baseline (D-5 answered: yes, on a fresh install, not only on production). O-03 alone does not show which copy a binary loads; **O-07** does for the panel: the running masters of both panel FPM services map the `/usr/local` `libpcre2-8` (their PHP is built with `--with-external-pcre`) and OpenSSL 3 from `/usr/lib64`. Removing or replacing that library would break the panel, which is why it is preserved (architecture §15).

Consequences:

- The builder **preserves** the global linker configuration and **never overwrites or removes** CWP-provided libraries; it adds no linker path and runs no `ldconfig`.
- PHP keeps its bundled PCRE2 with JIT. With no direct `NEEDED libpcre2-8`, ext/pcre cannot pick up the CWP copy, but a transitive dependency (for example `libselinux`) still can (dependency map §7.1).
- Runtime verification moves to the implementation milestones (D-10): the stage tests (P06) and the live verification (P11A) record the actual resolution, direct and transitive, of the CLI, FPM and every extension (`ldd`, `LD_DEBUG=libs`), and report every library loaded from `/usr/local`.
- The CWP panel PHP's linkage is captured before and after a deployment and must be identical (AC-20).
- Unintended new global exposure is detected by comparing `/etc/ld.so.conf*`, the linker cache and the `/usr/local` library directories before and after a run (AC-14).

### 10.1 PCRE2 dependency contamination (F-20, consolidated)

This section supersedes the earlier incremental PCRE2 notes. The full evidence is in [repository-audit.md F-20](repository-audit.md#f-20--pcre2-dependency-contamination-across-build-phases-high-o); the historical investigation is closed.

- **Clean CWP baseline (O-24):** `cwp-php-libs` installs PCRE2 10.45 (`libpcre2-8.so.0.14.0`, `libpcre2-posix.so.3.0.6`) into the `/usr/local` library directory and lists that directory in the global linker configuration; `rpm -V` is clean. The panel PHP is built with an external PCRE2 and maps this vendor copy (O-07, O-20). The builder coexists with it and never changes it (D-PCRE-02).
- **Production (O-26, anonymized):** changed vendor symlink targets, added static and libtool files, four PCRE2 generations (10.39, 10.40, 10.45, 10.47), a startup failure `Unable to start pcre module` that an operator symlink correction resolved. The original cause is not established.
- **Experiment (O-25):** metadata 10.40, header 10.39 from `/usr/local/include`, link input 10.40 from the distribution, runtime 10.45 from `/usr/local`; compilation, linking and execution all succeeded.

Consequences: PHP keeps its bundled PCRE2 with JIT (D-PCRE-01); environment sanitization is kept but is not sufficient (D-PCRE-03, D-11); every native dependency is verified in four phases with dependency-specific rules (D-PCRE-04, architecture §5.5); host findings and candidate violations are classified separately (D-PCRE-05); the recovery model distinguishes the pre-operation state from the last known-good installation (architecture §13.4). Acceptance: AC-62 to AC-65.

### 10.1.1 Build input contamination: libavif (F-21, O-05)

On a production server the RPM-owned `libavif-devel` header, pkg-config and CMake files belong to an older release and the development symlink points at an older ABI, while the RPM's runtime library is intact; three providers share the name. The selected build inputs are therefore checked with `rpm -V` and in the four phases (architecture §5.5, build input integrity; AC-66). A contaminated input is rejected or replaced by an independently verified isolated alternative (D-11); production RPMs are never repaired.

### 10.2 CWP's private OpenSSL 1.1 and cwp-php-libs (O-23, O-24)

The CWP-supplied global PHP CLI (`/usr/local/bin/php`, 8.3 series) and LiteSpeed `lsphp` on a fresh server were built with `PKG_CONFIG_PATH` pointing into `/usr/local/opensslso`. Each needs `libssl.so.1.1` and `libcrypto.so.1.1` directly through `DT_RPATH /usr/local/opensslso/lib`, and also `libcurl.so.4` and `libc-client.so.2007`, which themselves need the distribution `libssl.so.3` and `libcrypto.so.3`. Both OpenSSL majors are therefore loaded into one process, together with the CWP `libpcre2-8` and the legacy `libpcre.so.1` (O-23). The RPM `cwp-php-libs` owns the CWP linker configuration file, the CWP `libpcre2-8`, `libpcre2-posix` and `libavif` copies, and the whole `/usr/local/opensslso` tree with headers, static and shared libraries and pkg-config metadata (O-24).

Rules for **newly built artifacts only** (AC-60, AC-61):

- On EL9, OpenSSL is the distribution `openssl-libs` 3.x, through the distribution pkg-config directories only. `PKG_CONFIG_PATH`, `PKG_CONFIG_LIBDIR` and every compiler and linker variable of the caller are cleared; `/usr/local/opensslso` and the other `/usr/local` trees are never searched.
- `DT_NEEDED`, `DT_RPATH` and `DT_RUNPATH` of the CLI, FPM and every shared extension (and of future CGI and LSAPI binaries) are inspected, with the transitive closure. Rejected: `libssl.so.1.1` or `libcrypto.so.1.1` anywhere, more than one OpenSSL major in the closure, any path into `/usr/local/opensslso`, and any RPATH or RUNPATH that is not explicitly approved (none is for 8.5).
- PHP's OpenSSL header and library versions, as `php -i` reports them for the CLI and a FastCGI request reports them for FPM, must both be major 3; cURL's SSL backend (`curl_version()['ssl_version']`) is checked separately; IMAP over TLS is exercised; the running FPM master and workers are checked through `/proc/<pid>/maps`.
- A legacy `libpcre.so.1` or any `libpcre2` in the closure is reported; PHP keeps its bundled PCRE2 with JIT.
- `tests/fixtures/elf` holds the observed mixed structure (rejected) and the accepted shape, for the P06 checker.
- Existing vendor binaries are never repaired: no RPATH patching, no SONAME symlinks, no replacement of `cwp-php-libs` files. `cwp-php-libs` is a protected package (`OS_PROTECTED_PACKAGES`): never overwritten, removed or replaced, its linker configuration never changed, its private OpenSSL metadata never used. Its version, `rpm -V` output and file hashes are recorded before and after a run; pre-existing verification differences are kept apart from changes made by the run; an update between build and activation is drift (architecture §17).

## 11. Filesystems and storage (O-18, for P04)

Layouts differ between providers (for example Contabo, Tarhely.eu, self-hosted KVM). The builder hard-codes no filesystem type, device name, partition structure or mount option, and the plan stays independent of the host it runs on.

`check` (P04) inspects at run time, for every location it will write (cache, workspace, staging, candidate, previous tree, state):

- the resolved mount point and mount identity (device number), to know which locations share a filesystem;
- filesystem type, free space and free inodes;
- read-only and `noexec` mounts, and the effective ability to write and execute as `VERIFIED`, `DENIED` or `UNVERIFIED` from evidence, without writing a test file (P04-D2, [standalone-builder.md §2.1](standalone-builder.md#21-check-p04)); the build performs the active probes before compiling;
- applicable user and group quotas for root;
- the SELinux mode and the relevant contexts.

It computes the **peak storage need per filesystem**, counting a shared filesystem once and not counting space already occupied: downloaded archives, extracted sources, compiler intermediates, staging, the activation candidate, the previous installation kept for rollback (already present, so not counted again), retention of failed candidates, temporary files and a safety margin.

Rules:

- Default workspace: `/var/lib/cwp-php-builder/work/`. An explicitly configured alternative is allowed and is validated in the same way.
- The workspace may be on a different filesystem from the activation target.
- The candidate, the previous installation and failed candidates are always created on the filesystem of the live prefix, and activation uses `rename(2)` only. If source and target are on different filesystems, activation stops; it never degrades into a copy.
- The builder never remounts filesystems, changes quotas, disables SELinux or weakens other security settings. If no suitable workspace exists, `check` fails with a diagnostic that names the location, the missing capability and the configuration option to choose another workspace.

P04 implementation: the locations are the state directory, the cache, the workspace and the candidate directory (the parent of the live prefix, where candidate, previous and failed trees live). Each is inspected at its nearest existing parent and never created. The needs are estimates until P05 measures a build: state 64 MiB and 2,000 inodes, cache 64 MiB and 200 inodes, workspace 3,072 MiB and 150,000 inodes, candidate 1,024 MiB and 40,000 inodes (candidate plus one retained failed candidate), plus a 20% margin, summed once per filesystem (device number). Quotas are evaluated when the mount options enable them, from `quota -w` for root; without the tool they are reported as unverified. A live prefix on another filesystem than its parent directory is refused (activation would need a copy).
