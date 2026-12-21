# Repository audit: existing CWP PHP-FPM build material

| Item | Value |
| --- | --- |
| Repository | `trianity/cwp-php-builder` |
| Audited commit | `89adf16a8ca8d8bc3d5caa7d9dd2d65b363fb256` (`main`, equal to `origin/main` at audit time) |
| Audit date | 2026-12-21 |
| Audit type | Static, read-only. No script was executed. |
| Additional read-only evidence | `/home/holbok/web/sh/el9/*` and `/home/holbok/web/sh/el10/*` (operator's history of earlier experiments, not part of the repository) |

Related documents: [dependency-map.md](dependency-map.md), [cwp-compatibility.md](cwp-compatibility.md), [standalone-builder.md](standalone-builder.md).

## 1. Evidence classes

Every statement in this document set is tagged with one of these classes.

| Tag | Meaning |
| --- | --- |
| **[R]** | Verified repository fact. Cited as `path:line` at commit `89adf16`. |
| **[H]** | Verified fact from the read-only history folders (`sh/el9`, `sh/el10`). Cited as `history:path[:line]`. |
| **[X]** | External documentation finding (php.net, PECL, PHP RFCs). |
| **[A]** | Reasoned assumption. Must be confirmed before it is relied upon. |
| **[U]** | Unverified runtime behaviour. Needs observation on a server or an integration test. |
| **[O]** | Operator-supplied observation from the disposable EL9 CWP test server or an anonymized production server (V1 evidence, `profiles/os/el9.sh` open items). |

## 2. Method

1. Listed all tracked files and computed content hashes of every shell script to find duplicates.
2. Read both builders and every EL9/PHP 8.5 hook in full; compared every other hook against its EL9/8.5 or EL9/8.6 sibling with normalised diffs (`84`/`85`/`86` substituted).
3. Read the history folders: CWP selector definitions (`*.ini`), a CWP-generated build script (`php-fpm-8.3.sh`), a CWP selector wrapper (`php-build.sh`), example generated configuration (`conf/php56*.conf`) and four build logs.
4. Ran `bash -n` on all 144 scripts. Result: **0 syntax errors** [R]. ShellCheck and Bats are **not installed** on the audit workstation; nothing was installed, so no ShellCheck results are available yet (see roadmap P02).
5. Checked file modes: all 144 scripts are stored as `100644` (not executable) and all start with `#!/bin/bash` [R].

## 3. Repository inventory

### 3.1 Top-level layout

| Path | Content at `89adf16` |
| --- | --- |
| `README.md` | Hungarian import instructions for collected scripts. States the goal: PHP's own PCRE2, system OpenSSL 3, no `php85_pre.conf`/`php85_external.conf`. |
| `builders/` | `build-php-fpm84-el9.sh` (283 lines), `build-php-fpm85-el9.sh` (296 lines). |
| `hooks/<os>/<php>/pre_run/` | CWP "pre-script" hooks, run before PHP `configure`. |
| `hooks/<os>/<php>/external_modules/` | CWP "script" hooks, run after `make install`. |
| `config/<os>/<php>/` | Empty (`.gitkeep` only). No `php85.conf` was committed. |
| `templates/`, `tests/` | Empty (`.gitkeep` only). |
| `.github/` | Does not exist. No workflows. |

### 3.2 Script counts

| Profile | `pre_run` | `external_modules` | Total |
| --- | ---: | ---: | ---: |
| `el9/8.4` | 6 | 17 | 23 |
| `el9/8.5` | 7 | 18 | 25 |
| `el9/8.6` | 5 | 18 | 23 |
| `el10/8.4` | 5 | 18 | 23 |
| `el10/8.5` | 6 | 19 | 25 |
| `el10/8.6` | 5 | 18 | 23 |
| `builders/` | | | 2 |
| **Total** | | | **144** (113 distinct contents) |

All 144 scripts were examined. The EL9/PHP 8.5 path (2 builders + 25 hooks) was read line by line; the rest was read through normalised diffs.

### 3.3 Origin classification

Origin was inferred from style, comments and comparison with the history copy of the CWP resource tree [H: `sh/el9/php-fpm_selector/`].

| Origin class | Recognition | Members |
| --- | --- | --- |
| **CWP original, legacy** | No `set -e`, `yum`, `cd /usr/local/src`, `rm -rf name*`, `static.cdn-cwp.com`, `grep ... \|\| echo extension=...` idiom | All `el9/8.6/*` except `php86.sh`; most `el10/*`; `el9/8.4,8.5/pre_run/{firebird,ldap}.sh`; `el9/8.4/pre_run/{php84,imap7,gdavif}.sh` |
| **CWP original, revised (ticket #1005601)** | Header comment `#1005601`, `mktemp -d`, sha256 check, load test before enabling | `el10/*/external_modules/{redis,mongodb,mcrypt}.sh` |
| **Operator-corrected** | `set -euo pipefail`, `dnf`, `PHPFPM=` variables, Hungarian comments, `pecl.php.net` sources | `el9/8.4/*` and `el9/8.5/*` external modules, `el9/8.4,8.5/pre_run/sodium.sh`, `el9/8.5/pre_run/gdavif.sh`, `*/8.5/pre_run/imap-setup.sh` |
| **Operator-modified CWP original** | CWP layout but with operator changes | `el9/8.5/pre_run/php85.sh`, `el9/8.6/pre_run/php86.sh`, `el10/8.5,8.6/pre_run/php8x.sh` (PCRE2 10.47) |
| **Probably overwritten / misnamed** | Content does not match the file name | `el9/8.5/pre_run/imap7.sh` and `el10/8.5/pre_run/imap7.sh` are byte-identical to `imap-setup.sh` (140 lines), not the CWP 3-line `imap7.sh` |

### 3.4 Duplicate and conflicting implementations

| Cluster | Observation | Tag |
| --- | --- | --- |
| `ldap.sh` | Identical in all 6 profiles (`f2735aa7`). | [R] |
| `firebird.sh` | Two variants that differ only by `http://` (EL9/8.4, EL9/8.5) vs `https://` (others). | [R] |
| `imap-setup.sh` / `imap7.sh` (8.5) | 4 byte-identical 140-line copies in `el9/8.5` and `el10/8.5` `pre_run`. The `external_modules/imap-setup.sh` wrappers call the **live CWP path** of the pre-run copy. | [R] |
| `php85.sh` / `php86.sh` | `el9/8.5/pre_run/php85.sh` and `el9/8.6/pre_run/php86.sh` are byte-identical (both install PCRE2 10.47 into `/usr/local`). | [R] |
| `php85.sh` repo vs history | Repo copy has `./configure --enable-jit` (`hooks/el9/8.5/pre_run/php85.sh:11`); history copy has plain `./configure` [H: `sh/el9/php-fpm_selector/pre_run/8.5/php85.sh:11`]. The history copy is the one that ran in the incident log. | [R][H] |
| `php84.sh` EL9 vs EL10 | EL9: PCRE2 10.39 over `http://`, **no JIT** (`hooks/el9/8.4/pre_run/php84.sh:5,8`). EL10: same source over `https://` with `--enable-jit`. | [R] |
| `gdavif.sh` | Three generations: EL9/8.4 builds libavif 0.11.1 with default CMake prefix; EL9/8.6 + EL10 build 0.11.1 into **`/usr`** (overwrites RPM-owned paths) + `ldconfig`; EL9/8.5 uses the system RPM only. | [R] |
| `memcache.sh` | EL9/8.4 builds memcache 8.2; **EL9/8.5 skips memcache** with "not compatible with PHP 8.5" (`hooks/el9/8.5/external_modules/memcache.sh:6`) and deletes `memcache.ini`; EL10/8.5 (CWP) still builds 8.2. Contradictory evidence. | [R] |
| `sodium.sh` | EL9/8.4, 8.5: pre-run that installs `libsodium-devel` and writes a comment-only `sodium.ini`. EL9/8.6, EL10: CWP post-build that compiles the **PECL** `libsodium` extension, which would conflict with `--with-sodium`. | [R] |
| `opcache.sh` | EL9/8.5 writes a complete ini (overwrites user tuning); CWP EL10/8.5 appends missing keys only. Both handle the built-in OPcache of 8.5. | [R] |
| `redis.sh` | EL9/8.4 pins 6.3.0; **EL9/8.5 downloads unpinned latest**; EL10/8.5 pins 6.3.0 + sha256. | [R] |
| `mbstring.sh` | Exists only in EL9/8.6 and EL10; downloads the full PHP source again to build `mbstring.so` as a shared module. Conflicts with `--enable-mbstring` (static). | [R] |
| Builders 8.4 vs 8.5 | Same structure; 8.5 adds stripping of `--with-external-pcre`, `--enable-opcache`, a different pre-conf filter, and late `imap-setup.sh`/`pspell.sh` calls. 8.4 keeps `--with-external-pcre`. | [R] |

## 4. EL9/PHP 8.5 execution path

The production path as it actually runs today, reconstructed from `builders/build-php-fpm85-el9.sh` and the CWP selector definition [H: `sh/el9/php-fpm_selector/8.5.ini`].

```mermaid
flowchart TD
    A[Run 1: CWP PHP-FPM Selector] -->|writes| C1["/usr/local/cwp/.conf/php-fpm_conf/php85.conf"]
    A -->|writes| C2[php85_pre.conf]
    A -->|writes| C3[php85_external.conf]
    A -->|runs| D[php-dependencies.sh from CWP CDN<br/>installs -devel RPMs]
    A -->|may install| O["/usr/local/opensslso OpenSSL 1.1 hack"]
    B[Run 2: build-php-fpm85-el9.sh] --> B1[dnf install short list]
    B1 --> B2[export PKG_CONFIG_PATH, LDFLAGS=-lssl -lcrypto]
    B2 --> B3{php85_pre.conf exists?}
    B3 -->|yes| B4[sed delete lines containing /php85.sh, pipe to bash]
    B4 --> B5[download PHP: CWP http CDN, php.net, GitHub]
    B5 --> B6["sed -i strips flags IN PLACE in php85.conf"]
    B6 --> B7[bash php85.conf = ./configure]
    B7 --> B8[make -j nproc, make install over live prefix]
    B8 --> B9[php.ini, pools, systemd unit, Apache conf]
    B9 --> B10[bash php85_external.conf or true]
    B10 --> B11[imap-setup.sh, pspell.sh from live CWP path]
    B11 --> B12[Monit, restarts, csf -r, rm -rf build dirs]
    C1 -. required .-> B6
    C2 -. optional .-> B3
    C3 -. optional .-> B10
```

### 4.1 Builder: `builders/build-php-fpm85-el9.sh`

| Property | Finding |
| --- | --- |
| Purpose | Second-pass corrective build of PHP-FPM 8.5 into `/opt/alt/php-fpm85/usr`. |
| Origin | Operator script derived from CWP's generated `php-fpm-8.x.sh` [H: `sh/el9/php-fpm-8.3.sh`]. |
| OS / arch | EL9 only (`dnf`, `lib64`). The `uname -m` branch sets `platform`/`libdir` that are never used (`:15-22`). |
| PHP version | Hardcoded `PHPMAJOR=85`, `PHPVER=8.5.14` (`:10-11`). |
| Input files | **Required**: `/usr/local/cwp/.conf/php-fpm_conf/php85.conf` (`:117-134`, no existence check; `set -e` aborts in `sed`). Optional: `php85_pre.conf` (`:45`), `php85_external.conf` (`:193`), live hooks under `/usr/local/cwpsrv/htdocs/resources/conf/el9/php-fpm_selector/external_modules/8.5/` (`:200`). |
| Environment variables | Exports `PKG_CONFIG_PATH=/usr/lib64/pkgconfig`, `OPENSSL_CFLAGS`, `OPENSSL_LIBS`, `LDFLAGS="-lssl -lcrypto"` (`:39-42`); these leak into every pre and post hook. |
| Executables | `dnf curl wget file tar make gcc rsync sed systemctl monit csf nproc`. `rsync`, `wget`, `file` are not installed by the script. |
| RPM packages installed | `krb5-devel glibc-common gnutls-devel libargon2(-devel) libbsd-devel perl libzip(-devel) pcre2(-devel) libavif(-devel) uw-imap-devel openssl-devel` (`:25-31`); `monit` if missing (`:220`). Most `-devel` packages that `configure` needs are **not** in this list (see F-04). |
| Repositories | Implicit: EPEL (libavif, monit), CRB, and a repo that provides `uw-imap-devel` (`2007f-30.el9.remi` per [H: `php85-build.log:25`]). Never enabled by the script. |
| Downloads | PHP source from `http://static.cdn-cwp.com` (plain HTTP), `https://www.php.net`, `https://codeload.github.com` (`:51-53`). |
| Integrity | Only `file` MIME sniffing (`:75`). **No checksum or signature.** The tarball is downloaded twice; the verified copy is deleted and a second unverified download is used (`:76`, `:105`). |
| Build workspace | Fixed `/usr/local/src/php-build`, deleted with `rm -rf` at start and end (`:101`, `:293`). Also deletes `/usr/local/src/build-dir` (`:294`) which it never creates (CWP `gdavif.sh` does). |
| Files created/overwritten | `/opt/alt/php-fpm85/usr/**` via `make install`; `php/php.ini` **overwritten unconditionally** from `php.ini-production` (`:151`); `etc/php-fpm.conf`, `etc/php-fpm.d/users.conf`, `etc/php-fpm.d/cwpsvc.conf` overwritten (`:158-173`); `/usr/lib/systemd/system/php-fpm85.service` (`:176`); `/etc/monit.d/php-fpm85` (`:225`); `/usr/local/apache/conf.d/php-fpm.conf` if absent (`:184`); appends to `/etc/csf/csf.pignore` (`:264-287`). |
| Files modified outside its scope | `sed -i` rewrites the **CWP-owned** `php85.conf` in place (`:117-131`). |
| Global library changes | None directly, but it executes `php85_pre.conf` whose `php85.sh` installs PCRE2 into `/usr/local/lib` (F-01). |
| Services | `systemctl enable` php-fpm85; `restart monit`; `restart php-fpm85` (twice, `:248`, `:261`); `csf -r` (`:290`, restarts CSF **and LFD**); post hooks may `enable --now` redis/memcached. |
| Privileges | root (never checked). |
| Idempotency | Partial. Re-running rebuilds and **overwrites** `php.ini` and the `cwpsvc` pool; CSF and Monit edits are guarded. `php85.conf` is progressively mutated. |
| Failure handling | `set -euo pipefail` + `set -x`. However `make install` writes directly over the live prefix, so a failure after it leaves a half-replaced installation (F-07). External modules are `\|\| true` (`:194`, `:202`). No lock, no rollback. |
| CWP dependencies | Generated `php85.conf` (hard), `_pre.conf`/`_external.conf` (soft), live CWP hook tree, `cwpsvc` user, `/usr/local/apache`. |

### 4.2 EL9/8.5 hooks (selected by the 8.5 selector definition)

Phase column: **when it must run**, determined from the implementation, not from the directory name.

| Hook | Real phase | Purpose | Inputs / preconditions | Downloads (pin, integrity) | Global side effects | Failure behaviour | Verdict |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `pre_run/php85.sh` | pre-configure | Builds PCRE2 10.47 and `make install` to `/usr/local` | none | GitHub release, pinned version, **no checksum** | Writes `/usr/local/lib/libpcre2-8.so*`, headers, `.pc`; **root cause of the incident** | `set -e` | **Remove** (G) |
| `pre_run/gdavif.sh` (`:5`) | pre-configure | Installs `libavif-devel` RPM and checks pkg-config | EPEL/CRB enabled | none | none | `exit 1` if pkg-config fails | Replace with OS package list (A) |
| `pre_run/sodium.sh` | pre-configure **and** post-install | Installs `libsodium-devel`; writes comment-only `php.d/sodium.ini`; verifies sodium if PHP exists | none | none | none | Never fails after packages (`exit 0`, `:86`) | Replace with OS package list + verify step (A) |
| `pre_run/imap-setup.sh` | **post-install** (needs `phpize`/`php-config`, `:46-50`) | Builds IMAP 1.1.2 from a GitHub fork at a pinned commit | PHP 8.5 installed | `github.com/SirLouen/pecl-mail-imap` commit `99fd6f14…`, **no checksum** | `systemctl restart php-fpm85` (`:133`) | Good: `set -e`, ERR trap, load test before install | Keep logic, move to extension phase (E) |
| `pre_run/imap7.sh` | — | Byte-identical copy of `imap-setup.sh` | | | | | Duplicate, ignore |
| `pre_run/firebird.sh` | pre-configure | Firebird client from CWP CDN | EPEL | `http://`, unpinned, no checksum | `ln -s libncurses.so.6.1 → .so.5` in `/usr/lib64`; `rm -rf /opt/firebird`; extracts to `cwd` = `/usr/local` | none (`set -e` absent) | Not selected (F) |
| `pre_run/ldap.sh` | pre-configure | LDAP packages | | none | Symlinks in `/usr/lib`; typo `libldap_r.s` (`:6`); requests `.i686` and `openldap-servers` | none | Not selected; obsolete (G) |
| `external_modules/imagick.sh` | post-install | Imagick 3.8.1 from PECL | PHP | HTTPS, pinned, no checksum | `rm -rf /usr/local/src/imagick-*` | `set -e` | Keep (E) |
| `external_modules/redis.sh` | post-install | phpredis **latest** + Redis server | PHP | `pecl.php.net/get/redis` **unpinned** (`:29`) | `dnf install redis`, `systemctl enable redis --now` (`:22-23`) | Missing `.so` → `exit 0` (`:41`) | Keep extension, pin, drop server install (E) |
| `external_modules/memcache.sh` | post-install | **Skips** memcache, deletes `memcache.ini` | PHP | none | deletes ini | `exit 0` | Contradicts acceptance criterion; unresolved (F-12) |
| `external_modules/opcache.sh` | post-install | Writes `opcache.ini` (8.5: no `zend_extension`) | PHP | none | **Overwrites** `opcache.ini` (`:27`) | `set -e` | Keep as config template (C) |
| `external_modules/apcu.sh` | post-install | APCu 5.1.28 | PHP | HTTPS, pinned, no checksum | `rm -rf /usr/local/src/apcu-*` | **No `set -e`**; missing `.so` only printed (`:35`) | Keep (E) |
| `external_modules/pspell.sh` | post-install | PECL pspell 1.0.1 + `aspell-devel` | PHP | HTTPS, pinned, no checksum | | `set -e`, load test | Keep (E, optional per profile) |
| `external_modules/imap-setup.sh` | post-install | Wrapper: runs the **live CWP copy** of `pre_run/8.5/imap-setup.sh` | live CWP tree | — | — | — | Replace by direct call (E) |
| `external_modules/{ioncube,sourceguardian}.sh` | post-install | Proprietary loaders | | Unpinned vendor archives (ioncube **beta**) | `rm -rf /usr/local/ioncube`, `/usr/local/sourceguardian` | | Optional (F) |
| `external_modules/{mongodb,memcached,uploadprogress,xdebug,ssh2,yaz,mailparse,sqlsrv}.sh` | post-install | Optional PECL extensions | | Mostly **unpinned** latest; `sqlsrv` beta; `yaz.sh:30` plain HTTP | `ssh2.sh` and `yaz.sh` install **libssh2 / YAZ into `/usr/local` + `ldconfig`**; `memcached.sh` enables memcached | Several `exit 0` on failure | Optional (F) |
| `external_modules/mcrypt.sh` | post-install | Skips mcrypt, deletes ini | | | | | Obsolete for 8.5 (G) |

## 5. Findings

Severity: **Critical** = can break production PHP or the CWP panel; **High** = blocks the fresh-install goal or breaks safety; **Medium** = correctness or reproducibility; **Low** = hygiene.

### F-01 — Global PCRE2 installation into `/usr/local/lib` (Critical) [R][H]

- `hooks/el9/8.5/pre_run/php85.sh:6-12` builds PCRE2 10.47 with autotools defaults (`--prefix=/usr/local`) and runs `make install`. `hooks/el9/8.4/pre_run/php84.sh:3-9` does the same with 10.39 **without JIT**. Identical copies exist for 8.6 and EL10.
- History log proves it ran: `history:sh/el9/php85-build.log:42` (`bash php85_pre.conf`), `:229` (`Install prefix : /usr/local`), `:242` (**`Enable JIT compiling support : no`**), `:326-328` (`/usr/local/lib/libpcre2-8.so.0` installed).
- Immediately afterwards the existing PHP 8.5 failed: `history:sh/el9/php85-build.log:412` `PHP Fatal error: Unable to start pcre module`. This is the production incident.
- The repo copy now passes `--enable-jit`, but the history copy did not. The file was changed between runs (operator edit or CWP update). **This alone shows that a hook's content cannot be trusted to stay stable.**
- `/etc/ld.so.conf.d/` on EL9 does not list `/usr/local/lib` by default [A]; on the affected server it evidently does, or `LD_LIBRARY_PATH` is set, because the linker picked `/usr/local/lib` [U]. Observation O-03. *Superseded in part by F-20:* a fresh CWP installation already puts the `/usr/local` library directories on the linker path through `cwp-php-libs` [O].

### F-02 — The 8.5 builder's pre-conf filter can silently drop every pre-script (High) [R][H]

- `builders/build-php-fpm85-el9.sh:46-47`: `sed '\|/php85\.sh|d' php85_pre.conf | bash` deletes **whole lines** containing `/php85.sh`.
- CWP writes `_pre.conf` as a **single line** of `sh <path>; sh <path>; …` [H: `sh/el9/conf/php56_pre.conf`, `sh/el9/conf/php56_external.conf`].
- If `php85_pre.conf` has the same format, the filter removes `gdavif.sh`, `imap-setup.sh` and `sodium.sh` too. The build still works only because those packages are already present from an earlier build (F-04). [A] until O-02 confirms the file format.

### F-03 — Generated CWP configuration is a hard dependency (High) [R]

- `php85.conf` is required (`builders/build-php-fpm85-el9.sh:117-134`); there is no fallback and no existence check, so `sed -i` fails under `set -e` on a fresh server.
- The builder edits CWP-owned state in place (`:117-131`), so each run changes the input of the next run.
- The configure line itself lives outside the repository; `config/el9/8.5/` is empty. The build is not reproducible from the repository.

### F-04 — Hidden dependency on a previous CWP selector run for build packages (High) [R][H]

- The builder installs 16 packages (`:25-31`). `configure` with the reference options also needs at least `libxml2-devel sqlite-devel libcurl-devel oniguruma-devel libtidy-devel gmp-devel libicu-devel libxslt-devel libjpeg-turbo-devel libpng-devel freetype-devel libwebp-devel libXpm-devel bzip2-devel gettext-devel libsodium-devel zlib-devel systemd-devel(optional)` plus `gcc gcc-c++ make autoconf bison re2c pkgconf rsync wget file` [A, derived from the option list; the operator's own list in `history:sh/el9/build-php84-switch.sh:9-18` matches].
- On existing servers those packages came from CWP's `php-dependencies.sh`, downloaded over HTTP and run by the selector wrapper [H: `sh/el9/php-build.sh:9-10`].
- The 8.5 log shows every package as "already installed" [H: `php85-build.log:12-27`]. On snapshot 03 they are probably absent [U]. Observation O-01.

### F-05 — Legacy OpenSSL 1.1 hack is part of the CWP flow (High) [H][R]

- CWP's generated script downloads `opensslso.zip` over HTTP into `/usr/local/opensslso` and builds with `PKG_CONFIG_PATH=/usr/local/opensslso/lib/pkgconfig` [H: `sh/el9/php-fpm-8.3.sh:16-21,63`].
- It also installs `libc-client` from `http://repo.centos-webpanel.com/…libc-client-2007f-30.el9.remi.x86_64.rpm` [H: `php-fpm-8.3.sh:14`].
- The corrective builder only warns (`builders/build-php-fpm85-el9.sh:34-36`) and forces `/usr/lib64/pkgconfig`. It does not prove the resulting binary links only system OpenSSL 3; `LDFLAGS="-lssl -lcrypto"` (`:42`) has no `-L`, so the linker search order decides [A]. Runtime proof (`ldd`, `OPENSSL_VERSION_TEXT`) is missing.
- The PHP 5.6 builder still relies on `/usr/local/ssls` and `/usr/local/curls` and exports `LD_LIBRARY_PATH` [H: `sh/el9/build-php-fpm56-el9.sh:19-20,161`]. Out of scope for 8.5, but such prefixes may exist on production servers.

### F-06 — `LDFLAGS` and `PKG_CONFIG_PATH` leak into third-party builds (Medium) [R][H]

- The exported `LDFLAGS="-lssl -lcrypto"` was linked into PCRE2: `history:php85-build.log:235` (`Linker flags : -lssl -lcrypto`) and `:331` (`libpcre2-posix` relinked with `-lssl -lcrypto`). Every hook inherits it.
- `PKG_CONFIG_PATH=/usr/lib64/pkgconfig` put RPM paths first, yet `gdavif.sh` reported **libavif 0.11.1** while the installed RPM was **1.1.1** [H: `php85-build.log:23,394`]. Most likely an earlier CWP `gdavif.sh` (EL9/8.6 variant, `-DCMAKE_INSTALL_PREFIX=/usr`, `hooks/el9/8.6/pre_run/gdavif.sh:24`) overwrote RPM-owned files in `/usr/lib64` [A]. Observation O-05 (`rpm -V libavif-devel`).

### F-07 — Installation is in place, non-atomic and has no rollback (High) [R]

- `make install` writes directly to `/opt/alt/php-fpm85/usr` while `php-fpm85` is running (`:143`). Old extensions in `lib/php/extensions/no-debug-non-zts-*` stay; a new API version creates a new directory and old `.ini` files point to modules that no longer load [A].
- Post-install hooks run against the new binary with `|| true` (`:194`, `:202`), so a broken extension is only discovered when the service restarts (`:261`).
- No backup of the previous prefix, `php.ini`, pools or unit file.

### F-08 — User configuration is overwritten on every run (High) [R]

- `php.ini` replaced from `php.ini-production` (`:151`); `php-fpm.conf`, `users.conf`, `cwpsvc.conf` replaced (`:158-173`); `opcache.ini` and `redis.ini` recreated (`opcache.sh:27`, `redis.sh:48`).
- `php-fpm.d/users/*.conf` (CWP per-user pools) are **not** touched by the builder [R]; they survive because `make install` does not write there [A].

### F-09 — Pre-run hooks execute the previously installed PHP (High) [R][H]

- `pre_run/imap-setup.sh:46-68` runs the existing `/opt/alt/php-fpm85/usr/bin/php` and may rebuild IMAP against the **old** PHP, then restarts `php-fpm85` (`:133`) before the new PHP is compiled.
- In the incident log this aborted the build: `history:php85-build.log:412-415` (`ERROR: IMAP setup failed at line 52`).
- `pre_run/sodium.sh:69-81` also inspects the old binary.

### F-10 — Unverified and insecure downloads (High) [R]

| Pattern | Evidence |
| --- | --- |
| Plain HTTP | `builders/build-php-fpm85-el9.sh:51`; `hooks/el9/8.5/pre_run/firebird.sh:7`; `hooks/el9/8.4/pre_run/php84.sh:5`; `hooks/el9/8.5/external_modules/yaz.sh:30`; scheme-less `wget static.cdn-cwp.com/…` in `hooks/el9/8.4/pre_run/gdavif.sh:5`, `hooks/el9/8.6/pre_run/gdavif.sh:18` |
| Unpinned "latest" | `hooks/el9/8.5/external_modules/{redis.sh:29, memcached.sh:40, mongodb.sh:28, uploadprogress.sh:27, xdebug.sh:28, yaz.sh:43, ssh2.sh:42}`; ioncube **beta** channel `ioncube.sh:13`; SourceGuardian `sourceguardian.sh:30` |
| Checksum verification | **Only** `hooks/el10/*/external_modules/{redis,mongodb,mcrypt}.sh` (CWP #1005601). Nothing on the EL9/8.5 path. |
| Certificate verification disabled | **Not found** in any script. |
| CWP CDN serves invalid content | The HTTP CDN returned a non-tarball for 8.4.17 and 8.3.x and the builder fell back to php.net [H: `renewal_log/php84-build.log:1159-1166`]. |

### F-11 — Global library and system modifications by hooks (High) [R]

| Location | Effect |
| --- | --- |
| `hooks/el9/8.5/external_modules/ssh2.sh:28-36` | libssh2 1.11.0 into `/usr/local/lib` + `ldconfig` |
| `hooks/el9/8.5/external_modules/yaz.sh:29-38` | YAZ into `/usr/local` + `ldconfig` |
| `hooks/el9/8.6/pre_run/gdavif.sh:24-27`, `hooks/el10/*/pre_run/gdavif.sh` | libavif 0.11.1 into **`/usr`** (RPM territory) + `ldconfig` |
| `hooks/*/pre_run/firebird.sh:4` | `ln -s /usr/lib64/libncurses.so.6.1 /usr/lib64/libncurses.so.5` |
| `hooks/*/pre_run/ldap.sh:5-6` | Symlinks in `/usr/lib` (one misspelt) |
| `hooks/el9/8.6/external_modules/imagick.sh:9` | Symlink in `/usr/local/include` |
| `hooks/el9/8.6/external_modules/memcached.sh:8-12` | Possible libmemcached 1.0.18 into `/usr/local` |

### F-12 — Memcache support is contradictory (Medium, blocks AC) [R][X]

- EL9/8.5 hook refuses to build memcache (`hooks/el9/8.5/external_modules/memcache.sh:6`); the acceptance criteria require working Memcache.
- PECL `memcache` 8.2 (2023-04-30) declares "PHP 8.0.0 or newer" with no upper bound [X: pecl.php.net/package/memcache]. CWP's EL10/8.5 hook still builds 8.2. Whether 8.2 compiles and works on PHP 8.5.14 is **unknown** [U]. Must be decided by an integration build (roadmap P08).

### F-13 — Destructive wildcard cleanup in shared directories (Medium) [R]

`rm -rf` of `name*` patterns inside the shared `/usr/local/src`: `apcu.sh:17`, `imagick.sh:21`, `redis.sh:27`, `memcached.sh:37`, `mongodb.sh:25`, `xdebug.sh:25`, `yaz.sh:25` (`yaz*` also matches the library and extension trees), `php85.sh:6` (`/usr/local/src/pcre2*`). Builder: `rm -rf /usr/local/src/php-build` and `/usr/local/src/build-dir` (`:101`, `:293-294`). Vendor dirs: `ioncube.sh:21`, `sourceguardian.sh:22`, `firebird.sh:6`. No script deletes outside these, and no unquoted empty-variable `rm -rf` was found [R].

### F-14 — Suppressed failures (Medium) [R]

`|| true` / `exit 0` on error: builder `:194`, `:202`, `:241-255`; `redis.sh:22-23,41`; `memcached.sh:31-33,63`; `mongodb.sh:21,50`; `sqlsrv.sh:11-13,52,69`; `apcu.sh` (no `set -e`, `:35`); `yaz.sh:38,59`; `sodium.sh:86`. A "successful" build can therefore lack required extensions.

### F-15 — Unconditional service restarts and global firewall reload (Medium) [R]

`systemctl restart monit` (`:251`), `systemctl restart php-fpm85` twice (`:248` via start, `:261`), `csf -r` (`:290`; restarts CSF and LFD on every run, even when `csf.pignore` was not changed), `imap-setup.sh:133`, redis/memcached `enable --now`. The builder also installs Monit when absent (`:218-221`), which is a scope expansion.

### F-16 — Option set contains obsolete and conflicting flags (Medium) [R][X]

See [dependency-map.md §3](dependency-map.md#3-configure-option-review) for the full review. Key points: `--with-external-pcre` (remove: F-01), `--enable-opcache` (no-op/removed in 8.5 [X: RFC make_opcache_required]), `--with-imap*`, `--with-pspell`, `--with-kerberos` (unbundled in PHP 8.4 [X]), `--with-zlib=/usr` and `--with-gettext=/usr` style paths are accepted but unneeded [A].

### F-17 — Concurrency and resource control missing (Medium) [R][H]

- No lock: two concurrent runs share `/usr/local/src/php-build`.
- `make -j"$(nproc)"` without memory check. A previous 8.3 build died with `cc: fatal error: Killed signal terminated program cc1` [H: `php83-build.log:2077`]. With 4 vCPU / 8 GB the risk is lower but non-zero for `-j4` plus running services [A].

### F-18 — Hardcoded values (Low) [R]

PHP version and major (`builders/*:10-11`, every hook `PHPFPM=/opt/alt/php-fpm8x`), OS path segment `el9` (`builders/build-php-fpm85-el9.sh:200`), `--with-libdir=lib64`, `/var/lib/mysql/mysql.sock`, `/usr/local/apache/logs/phpmail.log` (`:156`), pool values (`:169-172`), Monit thresholds (`:231-232`).

### F-19 — Misleading phase names (Low) [R]

`imap-setup.sh` in `pre_run/` can only work post-install; `sodium.sh` in `pre_run/` does a post-install check; `mbstring.sh` in `external_modules/` rebuilds a core extension. Directory names do not describe the correct execution phase.

### F-20 — PCRE2 dependency contamination across build phases (High) [O]

Confirmed dependency contamination. Affected: compiler dependency resolution, native library selection, dynamic linker resolution, PHP startup reliability, availability of the CWP panel, the application PHP-FPM and CLI workers, upgrade and rollback reliability, and vendor package integrity. The exact historical sequence that installed every conflicting library is not established, and no builder is held responsible for it. This finding consolidates the earlier incremental observations O-03, O-07, O-20, O-24, O-25 and O-26.

**Clean CWP baseline** (disposable AlmaLinux 9 server, CWP installed, application PHP selector never run):

- The RPM `cwp-php-libs` owns `/etc/ld.so.conf.d/cwp-php-libs.conf` (listing the `/usr/local` `lib` and `lib64` directories), `libpcre2-8.so`, `.so.0` and `.so.0.14.0` and `libpcre2-posix.so`, `.so.3` and `.so.3.0.6` in the `/usr/local` library directory, `libavif.so.15` in the `/usr/local` `lib64` directory, and the private OpenSSL 1.1 tree `/usr/local/opensslso` with its development files and pkg-config metadata.
- The linker cache lists `libpcre2-8.so.0` in both the `/usr/local` library directory and `/lib64`. Even a fresh CWP exposes vendor libraries globally.
- `rpm -V cwp-php-libs` reports no differences. This is the vendor baseline the builder must coexist with, unchanged.
- The panel PHP (two FPM services, one executable under the legacy `php71` directory, PHP 8.3) is built with `--with-external-pcre --disable-rpath`; its running masters map the vendor `libpcre2-8.so.0.14.0` (PCRE2 10.45, JIT on) and OpenSSL 3 from `/usr/lib64`. The panel therefore depends at run time on the vendor PCRE2. Prefix, version, library version and PIDs are discovered, never hard-coded.

**Production incident environment** (anonymized EL9 server with historical installations from the CWP vendor builder, a third-party builder and an operator-maintained builder):

- PHP failed at startup with `Unable to start pcre module`, affecting the panel and the application PHP. The operator restored service by correcting a symbolic link manually, so the current state includes that intervention and is not the original failure state.
- `rpm -V cwp-php-libs` reports changed link targets (`....L....`) for `libpcre2-8.so`, `libpcre2-posix.so` and `libpcre2-posix.so.3`: they point at `libpcre2-8.so.0.10.4`, `libpcre2-posix.so.3.0.1` and `libpcre2-posix.so.3.0.7` instead of the vendor files `libpcre2-8.so.0.14.0` and `libpcre2-posix.so.3.0.6`, while `libpcre2-8.so.0` still points at the vendor file. Static archives and libtool files that the vendor package does not ship were added. Development and runtime links do not identify the same generation.
- Four PCRE2 generations are evidenced: 10.39 (a source tree and headers under `/usr/local`), 10.40 (distribution), 10.45 (vendor), and 10.47 (a historical `libpcre2-8.so.0.15.0` recorded by the vendor repair log, together with three failing consumers: the application PHP-FPM 8.5 CLI and FPM and the panel PHP CLI). The JIT capability of the 10.47 library was not reproduced. The immediate cause of the incident is not established.

**Cross-phase experiment** (minimal PCRE2 C program under `env -i PATH=/usr/bin:/usr/sbin LANG=C` and `bash --noprofile --norc`):

| Phase | Evidence | Selected |
| --- | --- | --- |
| Metadata | `pkg-config --modversion libpcre2-8`, `pcfiledir` `/usr/lib64/pkgconfig`, flags `-lpcre2-8` | 10.40 |
| Compiler header | GCC header tracing: `/usr/local/include/pcre2.h` although `/usr/include/pcre2.h` (10.40) exists | 10.39 |
| Link input | `-Wl,-t` and canonical paths: `/usr/lib64/libpcre2-8.so.0.11.0`, owned by the distribution `pcre2` | 10.40 |
| Runtime | loader: `libpcre2-8.so.0` from the `/usr/local` library directory; `pcre2_config()` | 10.45, JIT on |

Compilation, linking and execution all succeeded; the environment is still inconsistent. Environment sanitization does not remove GCC's built-in include order or the linker configuration. This is a permanent regression scenario.

**Vendor repair script** (`fix_local_pcre2` in the CWP panel resources; reviewed from the operator-supplied source, not copied, not executed). It acknowledges PCRE2 shadowing, JIT-related PHP startup failures and vendor-distribution version conflicts, and has useful mechanisms: consumer discovery, health snapshots before the operation, PHP, Apache and PHP-FPM checks, backups, regression detection with conditional rollback, refusal to downgrade, and logging. Its limitations, which this builder must not repeat:

1. It can rebuild and install PCRE2 globally in place (`configure --enable-jit`, `make install`, `ldconfig`), changing shared host state.
2. Backup and restore cover the `libpcre2-8` shared objects only, not headers, the POSIX library, static archives, libtool and pkg-config metadata, or utilities.
3. Isolation is limited to unsetting `LD_LIBRARY_PATH`; compiler built-in search paths, inherited compiler settings and other runtime overrides remain.
4. Its fixed discovery patterns miss consumers such as the actual panel FPM executable and `lsphp`.
5. A configuration error in FPM or Apache can count as a broken consumer without evidence that PCRE2 caused it.
6. A successful `preg_match()` with JIT requested does not prove that JIT compilation happened.
7. Source integrity is not checked against pinned digests.
8. When every tested consumer works, it can exit without correcting inconsistent headers, linker inputs or metadata.
9. Restoring the pre-operation state can restore an environment that was already broken.

**Consequence:** decisions D-PCRE-01 to D-PCRE-05 ([standalone-builder.md §5.5](standalone-builder.md#55-four-phase-dependency-provenance)), recovery states (§13.4), AC-62 to AC-65, and the regression matrix in [el9-integration.md §5.8](../testing/el9-integration.md#58-pcre2-contamination-and-recovery-matrix-ac-63-ac-64).

### F-21 — RPM-owned build inputs overwritten: libavif (High) [O]

Confirms the suspicion in F-06. On an anonymized production EL9 server the installed `libavif` and `libavif-devel` RPMs are the 1.1 series, but:

- `rpm -V libavif-devel` reports as modified `/usr/include/avif/avif.h`, both CMake files under `/usr/lib64/cmake/libavif/`, `/usr/lib64/pkgconfig/libavif.pc` and the development symlink `/usr/lib64/libavif.so`;
- the header and the pkg-config metadata report 0.11.1;
- the RPM expects `libavif.so -> libavif.so.16 -> libavif.so.16.1.1`, but the development symlink now points at `libavif.so.15` (`.15.0.1`), an older ABI; the RPM's ABI 16 runtime library is still present;
- further providers exist: the vendor `libavif.so.15.0.1` in the `/usr/local` `lib64` directory (`cwp-php-libs`, O-24) and a private `libavif.so.16.1.1` under `/opt/php-build-deps/lib64`, which differs in size from the RPM file of the same name and SONAME.

RPM-owned system development files were overwritten and the development symlink redirected to an older ABI. Package presence, RPM ownership and approved filesystem paths therefore do not establish dependency integrity: a build would compile against the 0.11 header, link against ABI 15 and run against whichever copy the loader finds. Responsibility is not attributed to any builder.

**Consequence:** build input integrity verification (architecture §5.5, AC-66), the regression scenarios in [el9-integration.md §5.9](../testing/el9-integration.md#59-build-input-integrity-avif-ac-66), and isolation alternatives for D-11. Production RPMs are never repaired automatically.

## 6. Cross-cutting checklist

| Item from the brief | Present? | Primary evidence |
| --- | --- | --- |
| References to generated CWP configuration | Yes | `builders/build-php-fpm85-el9.sh:13,45-47,111-134,193` |
| References to live CWP installation scripts | Yes | `builders/build-php-fpm85-el9.sh:200`; `hooks/el9/8.5/external_modules/imap-setup.sh:4`; `/scripts/update_ioncube` in `hooks/el9/8.6/external_modules/ioncube.sh:12` |
| Hardcoded PHP versions | Yes | F-18 |
| Hardcoded OS versions | Yes | `el9` path segment, `dnf` only |
| Hardcoded installation paths | Yes | F-18 |
| Legacy OpenSSL dependencies | Indirect | F-05 |
| PCRE2 installation and selection | Yes | F-01, F-16 |
| Uncontrolled `/usr/local/lib` modifications | Yes | F-01, F-11 |
| Global `ldconfig` changes | Yes | F-11 |
| Destructive wildcard cleanup | Yes | F-13 |
| Unverified downloads | Yes | F-10 |
| Insecure HTTP downloads | Yes | F-10 |
| Disabled certificate verification | **No** | — |
| Unpinned source references | Yes | F-10 |
| Suppressed failures | Yes | F-14 |
| Unconditional service restarts | Yes | F-15 |
| Dependencies on previous successful builds | Yes | F-03, F-04, F-09; `apcu.sh`/`redis.sh` etc. silently skip when `php-config` is absent |
| Conflicting duplicate implementations | Yes | §3.4 |

## 7. What to keep

- The idea and most of the logic of `imap-setup.sh`: pinned commit, version check, `php -n -d extension=…` load test **before** `make install`, post-install check. This is the best pattern in the repository [R].
- The CWP #1005601 pattern (`mktemp -d`, sha256, load test before enabling) from `hooks/el10/8.5/external_modules/redis.sh` [R].
- The 8.5-aware OPcache handling (`hooks/el9/8.5/external_modules/opcache.sh:30-37`) [R].
- The CWP filesystem layout and `cwpsvc` pool contract (see [cwp-compatibility.md](cwp-compatibility.md)).
- The idempotent `grep -q … || echo … >>` CSF pattern, restricted to the PHP binaries.

The existing scripts stay in the repository unchanged as reference material. The new builder must not execute them.
