# Dependency map: EL9 / PHP 8.5

Scope: AlmaLinux 9 x86_64, PHP 8.5.14, PHP-FPM, NTS. Evidence tags (**[R] [H] [X] [A] [U]**) and finding IDs (**F-xx**) are defined in [repository-audit.md](repository-audit.md). Observation IDs (**O-xx**) are defined in [cwp-compatibility.md §6](cwp-compatibility.md#6-missing-observations).

## 1. Classification summary

| Class | Meaning | Members (milestone 1) |
| --- | --- | --- |
| **A** OS-managed | AlmaLinux / EPEL / CRB RPMs | Toolchain, all `-devel` libraries in §4, OpenSSL 3, ImageMagick, aspell, libsodium, libargon2, libavif, libpq (PostgreSQL client) |
| **B** Private, builder-owned | Compiled by the builder into an isolated prefix | **None required.** Contingency only: UW c-client if no trusted RPM exists (O-04) |
| **C** PHP-bundled | Shipped and maintained in `php-src` | PCRE2 (with JIT), OPcache, mysqlnd, pgsql and pdo_pgsql (against system libpq), libgd, libmbfl, bcmath, sockets, pcntl, posix, sysv*, exif, ftp, calendar, soap, phar, the 8.5 URI extension libraries [A] |
| **D** CWP runtime contracts | Must stay compatible | Prefix layout, `cwpsvc`, `php-fpm85.service`, pools, sockets, Apache `proxy_fcgi`, `csf.pignore`, Monit. See [cwp-compatibility.md](cwp-compatibility.md) |
| **E** External PHP extensions | Built with `phpize` after PHP is staged | imap (fork 1.1.2), redis, imagick, apcu, memcache, pspell |
| **F** Optional | Only when explicitly selected | memcached, mongodb, xdebug, ioncube, sourceguardian, ssh2, yaz, mailparse, uploadprogress, sqlsrv, ldap, firebird; Redis/Memcached **servers** |
| **G** Obsolete / removed | Removed with justification | §5 |

## 2. Dependency inventory

| Dependency | Class | Needed by | Build / runtime | Source today | Proposed source | Evidence |
| --- | --- | --- | --- | --- | --- | --- |
| PCRE2 | **C** | ext/pcre | both | `/usr/local` 10.39/10.47 (F-01) or system 10.40 via `--with-external-pcre` | Bundled in php-src, JIT on | F-01, F-16 |
| OpenSSL 3.x | A | openssl, curl, mysqlnd, imap, redis(TLS) | both | `openssl-devel` + leftover `/usr/local/opensslso` | `openssl-devel` only; verify at runtime | F-05 |
| libcurl | A | ext/curl | both | assumed present | `libcurl-devel` | F-04 |
| libxml2 | A | dom, xml, soap, simplexml, xmlreader/writer | both | assumed | `libxml2-devel` | F-04 |
| SQLite 3 | A | pdo_sqlite, sqlite3 (default-on) | both | assumed | `sqlite-devel` | [A] |
| zlib, bzip2 | A | zlib, bz2, zip | both | assumed | `zlib-devel bzip2-devel` | F-04 |
| libzip | A | ext/zip | both | builder list | `libzip-devel` | `builders/build-php-fpm85-el9.sh:28` |
| oniguruma | A | mbstring | both | assumed (CRB) | `oniguruma-devel` | `hooks/el9/8.6/external_modules/mbstring.sh:9-13` |
| ICU | A | intl | both | assumed | `libicu-devel` + `gcc-c++` | [A] |
| GMP | A | gmp | both | assumed | `gmp-devel` | [A] |
| libtidy | A | tidy | both | assumed | `libtidy-devel` | [A] |
| libxslt | A | xsl | both | assumed | `libxslt-devel` | [A] |
| libjpeg, libpng, freetype, libwebp, libXpm | A | gd | both | assumed | `libjpeg-turbo-devel libpng-devel freetype-devel libwebp-devel libXpm-devel` | [A] |
| libavif | A | gd AVIF | both | RPM 1.1.1, but pkg-config reported 0.11.1 (F-06) | `libavif-devel` (EPEL); verify `.pc` belongs to the RPM (O-05) | [H] `php85-build.log:23,394` |
| gettext | A | gettext | build | assumed | none: glibc provides `libintl.h` (P03, verified in the 8.5.14 archive) | [X] |
| libsodium | A | sodium (`--with-sodium`) | both | `pre_run/sodium.sh` (EPEL) | `libsodium-devel` | `hooks/el9/8.5/pre_run/sodium.sh:22-25` |
| libargon2 | A | password-argon2 | both | builder list | `libargon2-devel` | `builders/build-php-fpm85-el9.sh:27` |
| libpq (PostgreSQL client) | A | pgsql, pdo_pgsql (required since P03A) | both | not used today | `libpq-devel` (AppStream, observed in V1: major version 13, ships `libpq.pc` and `pg_config`); runtime `libpq`; no server | `ext/pgsql/config.m4`, `build/php.m4` `PHP_SETUP_PGSQL` (libpq ≥ 10) of 8.5.14 |
| systemd-devel | A | `--with-fpm-systemd` (proposed) | build | not used today | `systemd-devel` | [A] §3 |
| UW c-client (`uw-imap-devel`) | A (B contingency) | imap extension | both | `2007f-30.el9.remi` installed from CWP HTTP repo | CWP repository RPMs over HTTPS with signature checks (preferred, D-1); private build only if integration fails or provenance cannot be approved | F-05, O-04, D-1 |
| krb5 | A | imap `--with-kerberos` | both | builder list | `krb5-devel` | `imap-setup.sh:43` |
| ImageMagick | A | imagick | both | `imagick.sh:18` | `ImageMagick-devel` (EPEL) | [R] |
| aspell | A | pspell | both | `pspell.sh:23` | `aspell-devel` | [R] |
| Toolchain | A | all | build | partly | `gcc gcc-c++ make autoconf pkgconf-pkg-config tar xz`; **not** `bison re2c libtool automake cmake` (corrected in P03, [dependency-strategy.md §2](dependency-strategy.md#2-toolchain-from-the-release-archive)) | `history:build-php84-switch.sh:9-18`; 8.5.14 archive |
| Builder utilities | A | builder | build | assumed | `curl coreutils findutils util-linux(flock) rsync` (rsync only if kept) | [A] |
| imap ext 1.1.2 | E | IMAP | runtime | GitHub fork `SirLouen/pecl-mail-imap@99fd6f14…` | Same pin + sha256; record why the fork is preferred over PECL `imap` 1.0.3 [X] | `imap-setup.sh:15-17` |
| redis ext | E | Laravel, Mautic | runtime | PECL latest (unpinned) | Pinned 6.3.0 + sha256 (version CWP used for 8.5) | `hooks/el10/8.5/external_modules/redis.sh:10-11` |
| imagick ext | E | Mautic, apps | runtime | PECL 3.8.1 | Pinned + sha256 | `imagick.sh:10` |
| apcu ext | E | apps | runtime | PECL 5.1.28 | Pinned + sha256 | `apcu.sh:9` |
| memcache ext | E | apps | runtime | skipped for 8.5 | PECL 8.2 if it passes P08 tests; otherwise documented exclusion | F-12 |
| pspell ext | E | apps | runtime | PECL 1.0.1 | Pinned + sha256 | `pspell.sh:11` |
| Redis server | F | — | runtime | installed by `redis.sh:22-23` | **Not** installed by the PHP builder | F-15 |
| `/usr/local/opensslso`, `/usr/local/ssls`, `/usr/local/curls` | G | legacy CWP builds | — | CWP CDN | Ignored; detected and reported | F-05 |

## 3. Configure option review

Reference: the production `./configure` line in the task brief and `history:sh/el9/php-fpm_selector/8.5.ini`. Option behaviour for 8.5 is **[A]** unless marked; every row must be confirmed by `./configure --help` of the pinned 8.5.14 tarball in roadmap P05 (cheap, offline, deterministic).

| Option | Decision | Reason |
| --- | --- | --- |
| `--prefix=/opt/alt/php-fpm85/usr` | Keep | CWP contract |
| `--with-config-file-path=…/usr/php` | Keep | CWP contract |
| `--with-config-file-scan-dir=…/usr/php/php.d` | Keep | CWP contract |
| `--enable-fpm` | Keep | |
| *(new)* `--with-fpm-systemd` | Add, proposed | Makes the upstream unit `Type=notify`, so `systemctl start` waits for readiness. Needs `systemd-devel`. Verify the generated unit in P05 |
| *(new)* `--with-fpm-user=cwpsvc --with-fpm-group=cwpsvc` | Optional | Only defaults for pools that omit `user`; harmless |
| `--with-libdir=lib64` | Keep | EL9 multilib layout |
| `--with-openssl` | Keep, no path | System OpenSSL 3 via pkg-config; prove at runtime (AC-07) |
| `--with-external-pcre` | **Remove** | F-01; bundled PCRE2 with JIT is the target |
| *(implicit)* `--with-pcre-jit` | Keep default (on) | Assert in tests: `PCRE_JIT_SUPPORT` and `pcre.jit=1` |
| `--enable-opcache` | **Remove** | OPcache is always built statically in 8.5 [X: RFC "Make OPcache a non-optional part of PHP", implemented for 8.5] |
| `--with-zlib=/usr` | Change to `--with-zlib` | Path unnecessary with pkg-config [A] |
| `--with-zlib-dir=/usr` | Remove | Stripped by the builder already (`:119`); obsolete since 7.4 [A] |
| `--with-bz2=/usr`, `--with-gettext=/usr` | Keep or drop the path | Path accepted; harmless [A] |
| `--with-imap`, `--with-imap-ssl`, `--with-kerberos` | **Remove** | IMAP left core in PHP 8.4 [X]; built as an extension (class E) |
| `--with-pspell` | **Remove** | Unbundled in 8.4 [X]; class E |
| `--enable-mbstring --enable-intl --with-zip --with-curl --with-iconv --with-gmp --with-tidy --with-xsl --enable-soap --enable-phar --enable-bcmath --enable-calendar --enable-exif --enable-ftp --enable-pcntl --enable-posix --enable-sockets --enable-sysvmsg --enable-sysvsem --enable-sysvshm` | Keep | Feature preservation; `pcntl`/`posix` needed for Laravel workers |
| `--enable-gd --with-jpeg --with-freetype --with-webp --with-avif --with-xpm --enable-gd-jis-conv` | Keep (`--with-xpm` optional) | AC-10 requires AVIF/JPEG/PNG/WebP; XPM and JIS are legacy but cheap |
| `--with-pdo-mysql=mysqlnd --with-mysqli --with-mysql-sock=/var/lib/mysql/mysql.sock` | Keep | Socket path must match the server (O-10) |
| *(new)* `--with-pgsql --with-pdo-pgsql` | **Add, required** (operator decision, P03A) | PostgreSQL for a planned Laravel application; no path, so libpq is found through pkg-config (D-9) |
| `--with-sodium`, `--with-password-argon2` | Keep | |
| *(implicit)* `--disable-zts` | Keep default | NTS requirement; assert `PHP_ZTS === 0` |
| `--enable-shmop`, `--with-ldap`, `--with-pdo-firebird` | Not in milestone | Class F, profile-selectable later |

## 4. EL9 package requirements

Repository assignment is **[A]** and must be confirmed by observation O-04 before the profile file is frozen. The P03 decision is recorded in `profiles/os/el9.sh` and [dependency-strategy.md](dependency-strategy.md); this table is the original proposal with the P03 corrections.

| Package | Expected repository | Purpose |
| --- | --- | --- |
| `gcc gcc-c++ make autoconf pkgconf-pkg-config tar xz` | AppStream / BaseOS | Toolchain (P03: `bison re2c libtool` are not needed for a release archive) |
| `openssl-devel libcurl-devel libxml2-devel sqlite-devel zlib-devel bzip2-devel libzip-devel` | AppStream | Core |
| `oniguruma-devel libtidy-devel libargon2-devel` | CRB (or EPEL for tidy) | mbstring, tidy, argon2 |
| `libicu-devel gmp-devel libxslt-devel systemd-devel libpq-devel` | AppStream | intl, gmp, xsl, fpm-systemd, pgsql/pdo_pgsql (P03: `gettext-devel` not needed) |
| `libjpeg-turbo-devel libpng-devel freetype-devel libwebp-devel libXpm-devel` | AppStream / CRB | gd |
| `libavif-devel libsodium-devel ImageMagick-devel` | EPEL | gd AVIF, sodium, imagick |
| `uw-imap-devel krb5-devel` | Third-party (Remi build observed) + AppStream | imap |
| `aspell-devel` | AppStream / CRB | pspell |

Repositories to enable: `crb`, `epel`. A third-party source for `uw-imap-devel` is the only unresolved package source (O-04). The builder must **check** that repositories are enabled and fail with a clear message; whether it may enable them itself is an operator decision (open question Q-03 in [standalone-builder.md](standalone-builder.md#10-open-decisions)).

Runtime packages: the non-devel counterparts are pulled in as dependencies of the `-devel` packages. The verify phase must still assert, with `ldd`, that every `DT_NEEDED` library of `php`, `php-fpm` and every extension resolves to an RPM-owned path (`rpm -qf`), see AC-14.

## 5. Obsolete or removed dependencies (class G)

| Item | Justification | Evidence |
| --- | --- | --- |
| `pre_run/php85.sh` (global PCRE2 10.47) | Caused the incident; replaced by bundled PCRE2 | F-01 |
| `pre_run/php84.sh` (PCRE2 10.39, no JIT) | Same | `hooks/el9/8.4/pre_run/php84.sh` |
| `--with-external-pcre` | Couples PHP to whatever `libpcre2-8.so.0` the linker finds | F-01 |
| `/usr/local/opensslso` OpenSSL 1.1 hack | Legacy; target is system OpenSSL 3 | F-05 |
| CWP `php-dependencies.sh` (HTTP download, unknown content) | Replaced by an explicit, versioned package list | `history:sh/el9/php-build.sh:9-10` |
| `libc-client` from `http://repo.centos-webpanel.com` | Plain HTTP RPM install | `history:sh/el9/php-fpm-8.3.sh:14` |
| CWP `gdavif.sh` source build of libavif 0.11.1 | RPM provides 1.1.1; source build overwrote `/usr` | F-06, F-11 |
| PECL `libsodium` extension (`external_modules/sodium.sh`, EL9/8.6, EL10) | Duplicates built-in `--with-sodium` | §3.4 of the audit |
| `mbstring.sh` shared rebuild | Duplicates `--enable-mbstring` | §3.4 of the audit |
| `zend_extension=opcache.so` / `--enable-opcache` | OPcache is built in for 8.5 [X] | F-16 |
| `mcrypt` | Not supported on 8.5 (hook skips it) | `hooks/el9/8.5/external_modules/mcrypt.sh` |
| `ldap.sh` symlink hack, `firebird.sh` libncurses symlink | Global symlinks into system lib dirs | F-11 |
| Redis / Memcached server installation in extension hooks | Server lifecycle is not the PHP builder's job | F-15 |
| Monit **installation** | Builder never installs Monit; preserves existing monitoring and registers a check only on `--enable-monit` (O-12, architecture §19) | F-15 |

## 6. Execution order

Derived from the implementations, not from directory names (F-19).

```mermaid
flowchart TD
    S0[0 Preflight: root, OS=EL9 x86_64, lock, disk, RAM, repos] --> S1[1 OS packages: install exact profile list]
    S1 --> S2[2 Fetch sources: php, extensions, verify sha256]
    S2 --> S3[3 Configure PHP in isolated workspace<br/>clean env, explicit options, bundled PCRE2]
    S3 --> S4[4 make -j N, N from CPU and RAM]
    S4 --> S5[5 make install INSTALL_ROOT=staging]
    S5 --> S6[6 Build class-E extensions with phpize against STAGED PHP<br/>imap, redis, imagick, apcu, memcache, pspell]
    S6 --> S7[7 Stage tests: php -n -m, PCRE JIT, OpenSSL, ldd ownership, each extension functional check]
    S7 --> S8[8 Render config: php.ini merge, php.d, cwpsvc pool, unit file]
    S8 --> S9[9 Candidate FPM config test php-fpm -t]
    S9 --> S10[10 Backup current prefix, activate by directory swap]
    S10 --> S11[11 Restart php-fpm85, health checks, CWP panel PHP check]
    S11 -->|fail| R[Rollback: swap back, restart, report]
    S11 -->|ok| S12[12 Integrations: csf.pignore if changed, Monit file if Monit present]
```

Ordering constraints with their evidence:

| Constraint | Evidence |
| --- | --- |
| IMAP, pspell, imagick, redis, apcu, memcache need `phpize` and `php-config` → after step 5 | `imap-setup.sh:46-50`, `pspell.sh:13`, `redis.sh:9` |
| They must be built against the **new** PHP, never the installed one | F-09 |
| `libsodium-devel`, `libavif-devel` must be present before step 3 | `pre_run/sodium.sh`, `pre_run/gdavif.sh` |
| OPcache configuration is written after the binary exists, without `zend_extension` | `external_modules/opcache.sh:30-37` |
| Services are touched only after every artefact is verified | F-07, F-15 |

## 7. Linker isolation

### 7.1 How PCRE2 reaches PHP today and after the change

```mermaid
flowchart LR
    subgraph Today["Today (CWP panel and global PHP, F-20)"]
      PHPa["php / php-fpm<br/>external PCRE2"] -->|DT_NEEDED libpcre2-8.so.0| LDa{ld.so search}
      LDa -->|cwp-php-libs.conf: /usr/local first| VEN[vendor 10.45 JIT]
      LDa -->|/usr/lib64| SYS[10.40 system]
      LDa -.->|production: replaced links| OLD[10.39 / 10.47 generations]
    end
    subgraph Target
      PHPb[php / php-fpm<br/>bundled PCRE2 JIT] -. no direct NEEDED .-> NONE[no libpcre2 DT_NEEDED]
      PHPb -->|libcurl → krb5 → libselinux| LDb{ld.so search}
      LDb --> SYS2[libpcre2-8.so.0 transitively]
    end
```

- With bundled PCRE2, PHP no longer has a direct `DT_NEEDED` on `libpcre2-8.so.0`, so the "Unable to start pcre module" failure mode disappears **for ext/pcre** [A].
- **Transitive dependency remains.** On EL9 `libselinux` links `libpcre2-8`, and `libselinux` is a dependency of `krb5-libs`, which `libcurl`, IMAP and OpenSSL users pull in [A]. Because `cwp-php-libs` puts the `/usr/local` library directory on the global linker path (O-24), that transitive `libpcre2-8.so.0` can resolve to the vendor copy inside the new PHP process. This is a legitimate system dependency, not PHP using an external PCRE2 (D-PCRE-01): it is recorded with its provider and canonical path and classified under D-PCRE-05 (an unrelated vendor dependency on a clean CWP host, a host inconsistency where the links were changed), while PHP's own PCRE2 must be proven bundled. AC-14 lists every resolved library with `ldd` and `LD_DEBUG=libs` and reports each one resolved under `/usr/local` with the library that pulls it in [U].
- **Symbol interposition.** If the bundled PCRE2 exports the same `pcre2_*_8` symbols as the system library, the two copies can interpose in one process [U]. P05 must inspect `nm -D --defined-only php | grep -c pcre2_` and the PHP build's symbol visibility. If symbols are exported, the regression test must load an extension that transitively links system PCRE2 (e.g. via `libselinux`) and exercise `preg_match` with JIT.

### 7.2 Suitability of `/opt/php-build-deps/`

| Question | Assessment |
| --- | --- |
| Is a private prefix needed for milestone 1? | **No** [A]. Every required library is available as an EL9/EPEL RPM, except possibly c-client (O-04). |
| When is it justified? | Only when no trusted RPM exists or the RPM version is insufficient, and only for build inputs of a specific extension. |
| Layout | Versioned and builder-owned: `/opt/php-build-deps/<name>/<version>-<sha8>/{include,lib64,lib64/pkgconfig}` plus a manifest. Never a flat shared `lib/`. |
| Linking preference | Static archives built with `-fPIC`, linked into the extension `.so`. No runtime lookup, no linker path, no `ldconfig`. |
| If shared is unavoidable | Embed an absolute path with `-Wl,-rpath,<dir>`. Note that `DT_RUNPATH` (the modern default with `--enable-new-dtags`) applies only to the object's own `DT_NEEDED`, not to their transitive dependencies; `DT_RPATH` (`--disable-new-dtags`) does propagate but is overridden differently by `LD_LIBRARY_PATH` [X: `ld.so(8)`]. The verify phase must check `readelf -d` and `ldd` for every artefact. |
| pkg-config | Use per-step `PKG_CONFIG_LIBDIR=<dep>/lib64/pkgconfig:/usr/lib64/pkgconfig:/usr/share/pkgconfig` in a subshell. Never export a global `PKG_CONFIG_PATH`, never write `.pc` files to system directories. |
| Forbidden | Writing to `/usr/local/lib*`, `/usr/lib*`, `/etc/ld.so.conf.d/`, running `ldconfig`, exporting `LD_LIBRARY_PATH`. |
| Ownership | Deleting `/opt/php-build-deps/<name>/<version>` must be safe once no installed artefact references it; the manifest records the reverse references. |

### 7.3 Build environment hygiene

The builder must run `configure`, `make` and every extension build with a **controlled environment** (`env -i` plus an allow-list: `PATH=/usr/bin:/usr/sbin`, `HOME`, `LANG=C.UTF-8`, `MAKEFLAGS`, and explicitly set `CFLAGS`/`LDFLAGS`), so that values from `/root/.bashrc`, a previous run or CWP scripts cannot leak in (F-06). `/usr/local/bin` must not be on the build `PATH`, so that a stray `pcre2-config` or `pkg-config` there is never picked up [A]. Hygiene of the environment is not isolation: GCC's built-in include order and the linker configuration remain (F-20, O-25); dependency selection is verified in four phases (architecture §5.5, D-PCRE-03, D-PCRE-04).

## 8. Unresolved dependency questions

| ID | Question | Resolution path |
| --- | --- | --- |
| D-1 | Which repository provides `uw-imap-devel` on a fresh CWP Pro EL9 server, and is it GPG-signed? | **Partly answered (V1):** the CWP repository over HTTPS, signed (key ID `FD087BA9`, signatures verified); preferred candidate. Open: independent fingerprint confirmation, compilation, linkage, IMAP function ([dependency-strategy.md §3.2](dependency-strategy.md#32-imap-and-c-client-d-1)) |
| D-2 | Does PECL memcache 8.2 build and pass functional tests on PHP 8.5.14? | Integration build, roadmap P08 (F-12) |
| D-3 | Why the `SirLouen/pecl-mail-imap` fork instead of PECL `imap` 1.0.3? | Operator decision; record rationale (Q-02) |
| D-4 | Does PHP's bundled PCRE2 export interposable symbols? | P05 static inspection of the built binary |
| D-5 | Is `/usr/local/lib` in the linker search path on the 03 snapshot or only on production? | **Answered (O-03):** yes, on the fresh CWP install (`cwp-php-libs.conf`); per-binary resolution is D-10 |
| D-10 | Which library does each PHP binary and extension actually load, directly and transitively, with the CWP linker path in place? | P06 stage tests, P11A live verify; AC-14 |
| D-6 | Exact `configure --help` acceptance of every kept option for 8.5.14 | P05, offline |
| D-7 | Is the CRB/EPEL `libavif` version the one pkg-config reports on production servers? | **Answered (O-05, F-21):** no. On a production server the RPM-owned header, pkg-config and CMake files were overwritten with an older release and the development symlink points at an older ABI; build inputs are verified with `rpm -V` and the four phases (AC-66) |
| D-8 | Does `--with-fpm-systemd` produce the expected unit with `Type=notify`? | P05 |
| D-9 | Does configure find libpq through pkg-config, and not through its `pg_config` fallback that searches `/usr/local`? | P05 `config.log`; AC-39; O-19 |
| D-11 | Which build isolation mechanism controls headers, pkg-config providers, configure detection, link and runtime resolution (D-PCRE-03)? | P05 evaluation: controlled build root, verified compiler search paths, isolated EL9 build environment, provider allowlists; a mandatory container needs a separate decision; an isolated EL9 build root such as Mock is a further alternative; no isolation technology is mandatory yet |
