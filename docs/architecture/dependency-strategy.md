# Dependency strategy: EL9 / PHP 8.5.14

Status: **decided for P03**, encoded in `profiles/os/el9.sh` and `profiles/php/8.5.sh` and printed by `./build.sh plan 8.5.14`. Profile format: [profiles.md](profiles.md). Background inventory: [dependency-map.md](dependency-map.md). Evidence tags **[R] [H] [X] [A] [U]**, finding IDs **F-xx** and observation IDs **O-xx** as in [repository-audit.md](repository-audit.md) and [cwp-compatibility.md §6](cwp-compatibility.md#6-missing-observations).

## 1. Three kinds of evidence, kept apart

| Kind | Source | How it appears in the profile and plan |
| --- | --- | --- |
| **Upstream requirement** | The verified PHP 8.5.14 release archive (sha256 and signature checked, §2), read only, never built or run | `need-basis` `upstream` |
| **Builder requirement** | The builder's own phases (for example `tar` and `xz` to unpack the archive) | `need-basis` `builder` |
| **Documented, not re-verified** | [dependency-map.md](dependency-map.md), derived from the legacy scripts | `need-basis` `dep-map` |
| **Confirmed observation** | V1 on the disposable EL9 CWP test server, December 2026: one partial `rpm -q` of the toolchain, and the availability and contents of `libpq`/`libpq-devel` | `OS_OBSERVED_PRESENT` / `OS_OBSERVED_ABSENT`; the plan prints `V1: installed` or `not observed` |
| **Assumption** | Repository assignments, runtime package names | `repo-basis` `assumed`; the plan states `repository assignments: assumed, except observed for: libpq-devel` |

Observations are point-in-time and partial. Presence of a package does not prove it is needed, and absence does not prove it is not; the plan therefore classifies V1 results against the computed requirements (installed and needed, installed and not needed, absent and needed, absent and not needed) and never reports a prerequisite as satisfied. The `check` command (P04) re-checks every package on the target host.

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

V1 found `automake` installed (not needed) and `libtool bison re2c cmake` absent (not needed). This corrects the toolchain row of the dependency map, which was taken from a legacy PHP 8.4 script.

## 3. Libraries

| Library | Decision | Package (repo, assumed) | Runtime strategy | Notes |
| --- | --- | --- | --- | --- |
| PCRE2 | **Bundled** with php-src 8.5.14, JIT on | none | bundled | No `--with-external-pcre`, no system or private PCRE2 (F-01). Symbol interposition D-4 is inspected in P05 |
| OpenSSL 3 | System | `openssl-devel` (appstream) | `openssl-libs`, distribution RPM | No path argument; never `/usr/local/opensslso` (F-05); AC-07 |
| libzip | System | `libzip-devel` (appstream) | distribution RPM | Replaces any private libzip; the CWP Security Audit alert on `/opt/php-build-deps/lib64/libzip.so.5.5` (§5) concerned such a private copy |
| libavif | System | `libavif-devel` (epel) | approved-repository RPM | Never a source build into `/usr` (F-06); O-05 checks RPM integrity on production |
| libsodium | System | `libsodium-devel` (epel) | approved-repository RPM | `--with-sodium`; no PECL libsodium |
| IMAP / c-client | **Undecided (D-1, blocking)** | `uw-imap-devel` (no approved source) | pending: approved RPM, local versioned RPM, or static private build (§4) | The legacy source was a plain-HTTP CWP repository; O-04 asks which repository could provide it |
| ImageMagick | System | `ImageMagick-devel` (epel) | approved-repository RPM | For the imagick extension |
| oniguruma | System | `oniguruma-devel` (crb) | runtime `oniguruma` from appstream | mbstring regex |
| ICU | System | `libicu-devel` (appstream) | distribution RPM | intl, with `gcc-c++` |
| libargon2 | System | `libargon2-devel` (crb) | runtime from appstream | `--with-password-argon2` |
| libtidy | System | `libtidy-devel` (crb) | approved-repository RPM | `--with-tidy` |
| libpq (PostgreSQL client) | System | `libpq-devel` (appstream, **observed**) | `libpq`, distribution RPM | `--with-pgsql` and `--with-pdo-pgsql`, operator requirement (§3.1) |

### 3.1 PostgreSQL

Approved operator requirement (Prompt 03A): `pgsql` and `pdo_pgsql` are required from the first release, for a planned Laravel application. MySQL (`mysqli`, `pdo_mysql`, mysqlnd and the compiled-in socket) is kept unchanged; both drivers are built together.

- Both options are given **without a path**. PHP 8.5.14 then looks for `libpq >= 10.0` through pkg-config (`PHP_SETUP_PGSQL` in `build/php.m4`).
- **V1 evidence** (confirmed observation): on AlmaLinux 9 x86_64, `libpq` and `libpq-devel` of major version 13 are available from AppStream. `libpq-devel` contains `/usr/bin/pg_config`, `/usr/include/libpq-fe.h`, `/usr/lib64/libpq.so` and `/usr/lib64/pkgconfig/libpq.pc`, so pkg-config can find libpq. The build dependency is `libpq-devel` and the runtime dependency `libpq`, both distribution RPMs. The RPM release is not recorded in the profile, so routine OS updates do not invalidate it. No external PostgreSQL repository and no private libpq build are needed on this evidence. Package availability and contents are verified; **compilation and runtime integration are not**.
- If pkg-config does not find libpq, configure falls back to `pg_config` and searches `/usr/local/pgsql/bin`, `/usr/local/bin`, `/usr/local` and `/usr/local/pgsql`. A stray PostgreSQL there could be linked silently. The clean build environment keeps `/usr/local/bin` off `PATH`, but the fallback loop names those paths explicitly, so P05 must check `config.log` for the pkg-config result and the verify phase must check that `libpq.so` resolves to the RPM-owned file (D-9, AC-39).
- Only the client library is needed. No PostgreSQL server is installed, no cluster is initialized, and no external repository (such as the PostgreSQL project's own) is enabled. If a server already carries another libpq (for example from a third-party repository), O-19 records it and the operator decides; the builder does not replace it.
- Functional tests use a disposable PostgreSQL instance started by the integration harness, never production credentials ([el9-integration.md](../testing/el9-integration.md), AC-38).

`PHP_MANDATORY_EXTENSIONS` in the PHP profile records the requirement, so an edit that drops or downgrades `pgsql`, `pdo_pgsql`, `mysqli` or `pdo_mysql` is rejected ([profiles.md §5.3](profiles.md#53-mandatory-extensions)).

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
| Persistent runtime dependencies | RPM database (§4); a private prefix only by decision | RPM / builder | with the PHP installation that needs them |
| PHP runtime | `/opt/alt/php-fpm85/usr` (CWP contract) | builder, with CWP-owned user pools | until replaced |
| Rollback | `/opt/alt/php-fpm85/usr.prev-<build-id>`, `backups/` | builder | retention N=1 (Q-05) |
| Manifests and journal | `/var/lib/cwp-php-builder/manifests/`, `journal/` | builder | kept |

## 7. Workspace location (Q-09)

The workspace candidate `/usr/local/src/cwp-php-builder/` was evaluated against the architecture default `/var/lib/cwp-php-builder/work/`.

| Criterion | `/var/lib/cwp-php-builder/work` | `/usr/local/src/cwp-php-builder` |
| --- | --- | --- |
| Capacity | Usually the root filesystem; O-18 measures it | Usually the root filesystem too; no advantage |
| `noexec` | `/var` is rarely `noexec`; `/var/tmp` sometimes is, which is why the workspace avoids it. Preflight must test exec anyway | `/usr/local` is rarely `noexec`; same preflight test needed |
| Permissions | Inside the builder's `0700 root` state directory | `/usr/local/src` is `0755` and shared; a private `0700` subdirectory is required |
| Ownership | Only the builder writes under its state directory | Shared: CWP hooks change into `/usr/local/src` (`hooks/el9/8.5/external_modules/pspell.sh:27`, `ssh2.sh:22`) and legacy builders delete and recreate `/usr/local/src/php-build` (`builders/build-php-fpm85-el9.sh:101-103`) **[R]** |
| Cleanup | Workspace deletion stays inside a builder-owned tree | Must never touch neighbours written by CWP or legacy scripts |
| Concurrency | Lock and workspace in one tree | CWP's own build runs may use the same parent at the same time |
| Atomic activation | Not affected: the candidate is assembled on the target filesystem under `/opt/alt` | Same |
| Filesystem boundaries | Staging → candidate is a copy across filesystems in both cases | Same |
| Rollback | Not affected (previous tree under `/opt/alt`) | Same |
| CWP upgrades | CWP does not manage `/var/lib/cwp-php-builder` **[A]** | CWP scripts use the parent directory; an update could clean or reuse it **[U]** |
| Integrity monitoring | Separate from the PHP runtime and from the `/usr/local` tree linked to the incident (F-01) | Inside `/usr/local`, where monitoring and the incident review look for unexpected binaries and libraries; build objects there add noise |

Recommendation: keep `/var/lib/cwp-php-builder/work/<run-id>` (default, as printed by the plan). Q-09 stays open until O-18 confirms capacity and mount options on the test server.

## 8. Repositories

- `baseos` and `appstream`: distribution, expected enabled.
- `crb` and `epel`: approved by the operator; the builder verifies that they are enabled and prints the exact commands if not, but never enables them (Q-03 default).
- No other repository is used. A source for `uw-imap-devel` (D-1) needs an explicit operator decision before it may appear in a profile.

## 9. Outstanding observations

Requested one at a time, in this order, on the disposable EL9 test server (read-only commands in [cwp-compatibility.md §6](cwp-compatibility.md#6-missing-observations)):

1. **O-03**: linker search path and known `libpcre2-8`, `libssl`, `libcrypto` (D-5).
2. **O-04**: repository of every selected package, and any source of `uw-imap-devel` (D-1).
3. **O-01**: `rpm -q` of every selected package (V1 covered the toolchain only).
4. **O-19**: any other PostgreSQL client or repository on the target servers (V1 already confirmed `libpq`/`libpq-devel` 13 in AppStream).
5. **O-18**: `noexec` mounts and free space (Q-09).
6. **O-07**, **O-06**, **O-12**, **O-10**, then **O-05** on a production server.
