# CWP compatibility contract: PHP-FPM 8.5 on EL9

The standalone builder replaces CWP's **compilation** of PHP-FPM. It must leave CWP's **management** of PHP-FPM working: per-user pools, per-domain version selection, service control and panel PHP. Evidence tags and finding IDs are defined in [repository-audit.md](repository-audit.md).

Source of each contract:

- **Repo**: written by `builders/build-php-fpm85-el9.sh` at `89adf16`.
- **CWP-gen**: written by CWP's own generated build script [H: `sh/el9/php-fpm-8.3.sh`], i.e. what the CWP selector itself produces.
- **Observe**: not determinable from the repository; needs a read-only observation (§6) or an integration test.

The builder must not modify CWP application code under `/usr/local/cwpsrv/` or `/usr/local/cwp/`, and must not invent registration steps that CWP itself does not perform.

## 1. Filesystem contract

| Path | Contract | Source | Status |
| --- | --- | --- | --- |
| `/opt/alt/php-fpm85/usr/` | Installation prefix (`--prefix`) | Repo `:12`, CWP-gen | **Established** |
| `…/usr/bin/php` | CLI binary; used by CWP hooks and cron jobs | Repo (via `make install`) | Established; consumers of the CLI path [U] |
| `…/usr/bin/phpize`, `…/usr/bin/php-config` | Extension toolchain; CWP hooks test `php-config` to decide "PHP build succeeded" (`hooks/el9/8.6/external_modules/redis.sh:2`) | Repo, CWP-gen | Established |
| `…/usr/sbin/php-fpm` | FPM master; referenced by unit file and `csf.pignore` | Repo `:268`, CWP-gen `:151` | Established |
| `…/usr/php/php.ini` | Main ini (`--with-config-file-path`); CWP copies `php.ini-production` and applies 4 edits | Repo `:151-156`, CWP-gen `:78-84` | Established. Whether the CWP UI edits this file later [U] (O-13) |
| `…/usr/php/php.d/*.ini` | Scan dir (`--with-config-file-scan-dir`); one ini per extension | Repo, all hooks | Established |
| `…/usr/etc/php-fpm.conf` | **One line**: `include=…/usr/etc/php-fpm.d/*.conf`; no `[global]` section, so FPM defaults apply (pid, error_log) | Repo `:159`, CWP-gen `:99` | Established |
| `…/usr/etc/php-fpm.d/users.conf` | **One line**: `include=…/php-fpm.d/users/*.conf` | Repo `:158`, CWP-gen `:98` | Established |
| `…/usr/etc/php-fpm.d/cwpsvc.conf` | `[cwpsvc]` pool for CWP's own service account | Repo `:161-173`, CWP-gen `:101-125` | Established, but contents **differ** (§3) |
| `…/usr/etc/php-fpm.d/users/` | Per-user pools written **by CWP** when a user/domain selects PHP-FPM 8.5. Must be preserved across upgrades | Repo `:149` creates the dir only | Directory established; file format and writer [U] (O-08, O-09) |
| `…/usr/var/sockets/` | Socket directory; `cwpsvc.sock` and per-user sockets | Repo `:147,163`, CWP-gen `:95,103` | Directory established; per-user socket names [U] (O-09) |
| `…/usr/var/log/`, `…/usr/var/run/` | FPM default `error_log` and `pid` locations when `php-fpm.conf` has no `[global]` | none | [A] created by `make install`; verify in P05 |
| `/usr/lib/systemd/system/php-fpm85.service` | Unit generated from `sapi/fpm/php-fpm.service` with `${prefix}` substitution | Repo `:176-178`, CWP-gen `:127-129` | Established |
| `/usr/local/apache/conf.d/php-fpm.conf` | Loads `mod_proxy_fcgi` if not loaded; created only if absent | Repo `:184-190`, CWP-gen `:133-139` | Established; shared by all FPM versions |
| `/etc/monit.d/php-fpm85` | Monit check. CWP copies a template from its panel resources **only if `/etc/monit.d` exists**; the repo builder writes its own file and installs Monit. V1 (O-12): the template exists, Monit is optional, and on the test server it runs with no application check | Repo `:207-258`, CWP-gen `:155-160` | Answered. Existing files are operator-owned; the builder registers a check only on `--enable-monit` (architecture §19) |
| `/etc/csf/csf.pignore` | `exe:/opt/alt/php-fpm85/usr/sbin/php-fpm` (CWP) plus `exe:…/usr/bin/php` (repo). V1 (O-21): a fresh server lists the panel php-fpm twice and no application entry | Repo `:264-291`, CWP-gen `:150-152` | Answered. Preserved by default; target entry only on `--enable-csf-pignore`, never a generic PHP CLI (architecture §20) |
| `/usr/local/apache/logs/phpmail.log` | `mail.log` target in `php.ini` | Repo `:156`, CWP-gen `:84` | Established; ownership and writability by pool users [U] |
| `/var/lib/mysql/mysql.sock` | Default MySQL socket compiled in | `8.5.ini` `[mysql-sock]` | Established; exists on a fresh CWP (O-10); connectivity tested functionally (AC-24) |

## 2. Users, services and processes

| Item | Contract | Status |
| --- | --- | --- |
| `cwpsvc` user and group | Exists on every CWP server; owner of `cwpsvc.sock`; FPM runs the `[cwpsvc]` pool as this user | Assumed by repo and CWP-gen; existence on snapshot 03 [U] (O-06) |
| `php-fpm85.service` | Name `php-fpm<MAJOR><MINOR>`; enabled; started by CWP service management | Established. How CWP's service page discovers it [U] |
| Master process command line | Monit matches `.*/opt/alt/php-fpm85/usr/etc/php-fpm.conf.*` (repo `:227`), so the unit must pass `--fpm-config …/php-fpm.conf` | Depends on upstream unit template [A]; verify in P05 |
| Pool users | One pool per CWP account, running as that account | [A]; O-09 |
| CWP panel PHP | Separate binary (seen: `/usr/local/cwp/php71/bin/php` in `history:sh/el9/php-build.sh:29`) and a separate panel FPM service | Must remain operational. Exact binary, service and linkage [U] (O-07) |

## 3. `cwpsvc` pool differences

| Directive | CWP-gen (`php-fpm-8.3.sh:101-125`) | Repo (`build-php-fpm85-el9.sh:161-173`) | Proposed |
| --- | --- | --- | --- |
| `listen`, `listen.owner/group`, `listen.mode = 0640`, `user`, `group` | present | present | keep |
| `pm = ondemand`, `pm.max_children = 25`, `pm.process_idle_timeout = 15s` | present | present | keep |
| `request_terminate_timeout` | `0s` | `0` | keep |
| `listen.allowed_clients = 127.0.0.1` | present | **missing** | keep (ignored for Unix sockets, harmless) [A] |
| `rlimit_files = 131073`, `rlimit_core = unlimited` | present | **missing** | restore |
| `catch_workers_output = yes` | present | **missing** | restore |
| `env[HOSTNAME]`, `env[TMP]`, `env[TMPDIR]`, `env[TEMP]`, `env[PATH]` | present | **missing** | restore; the panel may rely on `PATH` for shell-outs [A] |

The new builder renders the CWP-gen variant from a template and never overwrites a pool that differs from the last rendered version without keeping a backup.

## 4. Behavioural contracts

| Area | What is known | Status |
| --- | --- | --- |
| Domain-specific PHP version selection | CWP lets a user/domain choose PHP-FPM 8.5 and then writes a pool into `users/` and a vhost that proxies to a socket in `var/sockets/` | Mechanism not in the repository [U]. Observe on a working server (O-09, O-11) and test on the VPS (AC-21) |
| Apache `proxy_fcgi` integration | `mod_proxy_fcgi` loaded via `conf.d/php-fpm.conf`; vhosts use `SetHandler "proxy:unix:<socket>|fcgi://localhost"` style handlers | Loader established; handler format [U] (O-11) |
| Nginx | CWP's nginx-php-fpm mode proxies to the same sockets | [U]; out of milestone-1 acceptance unless used on the target servers |
| CWP PHP version discovery | How CWP decides that PHP-FPM 8.5 is "installed" and offers it for selection is **unknown**. Candidate signals: existence of `/opt/alt/php-fpm85/usr/sbin/php-fpm`, the unit file, or state under `/usr/local/cwp/.conf/php-fpm_conf/` | [U]. Do not fabricate files; observe (O-08, O-14) |
| CWP configuration regeneration | CWP rewrites user pools and vhosts on account/domain changes. It may also rewrite `php-fpm.d` files it owns | [U]; the builder must treat `users/` as CWP-owned |
| CWP nightly updates | Can overwrite files in `/usr/local/cwpsrv/htdocs/resources/conf/el9/php-fpm_selector/` (README; evidence: `php85.sh` changed between runs, F-01) | The builder must not read from that tree at all |
| CWP service management | Uses `systemctl` on `php-fpm85` | [A]; AC-22 |
| Monit | CWP copies a template if `/etc/monit.d` exists; the repo builder installs Monit itself; a CWP cron reportedly rewrites unmarked checks (O-12, unverified) | Preserve by default: never install, enable, start or reload Monit without a change; suspend only a monitored target check and restore its recorded state; register only with `--enable-monit` after `monit -t` (architecture §19) |
| CSF/LFD | `csf.pignore` stops LFD process-tracking alerts for PHP binaries | Preserve operator entries and duplicates; add the target's executable only with explicit approval, once; run `csf -r` **only when the file changed**; never touch `csf.conf`, `csf.allow`, SSH settings (architecture §20) |
| Logs | FPM master log `…/usr/var/log/php-fpm.log` [A]; per-pool logs per CWP template [U]; `phpmail.log` | Verify after install |
| SELinux | Disabled on the test server (O-15); not generalized | Mode detected at run time (Disabled, Permissive, Enforcing); never disabled or weakened; contexts preserved; Enforcing untested (architecture §25, AC-67) |

## 5. Ownership boundaries

```mermaid
flowchart LR
    subgraph B["Builder-owned"]
      BIN["usr/bin, usr/sbin, usr/lib/php/extensions, usr/include, builder php.d ini files"]
      UNIT["php-fpm85.service"]
      STATE["/var/lib/cwp-php-builder: manifests, backups, logs"]
    end
    subgraph S["Shared: merge, never blind overwrite"]
      INI["usr/php/php.ini"]
      CONF["usr/etc/php-fpm.conf, php-fpm.d/users.conf, php-fpm.d/cwpsvc.conf"]
      PIGNORE["/etc/csf/csf.pignore"]
      MONIT["/etc/monit.d/php-fpm85"]
      APACHE["/usr/local/apache/conf.d/php-fpm.conf"]
    end
    subgraph C["CWP-owned: never written"]
      USERS["usr/etc/php-fpm.d/users/*.conf"]
      SOCK["usr/var/sockets/*.sock"]
      CWPCONF["/usr/local/cwp, /usr/local/cwpsrv"]
      VHOSTS["Apache and Nginx vhosts"]
    end
```

## 6. Missing observations

Each observation is one small read-only command. Run them **one at a time**; the result of each decides whether the next is still needed. Where a command reads production data, redact user names and domains before sharing.

Priority: **P1** blocks Prompt 02/03 design, **P2** needed before the first VPS install, **P3** needed before production rollout.

**Answered in V1 (December 2026, disposable EL9 CWP test server), recorded as confirmed evidence** in `profiles/os/el9.sh` and [dependency-strategy.md](dependency-strategy.md):

| ID | Result |
| --- | --- |
| O-01 | Installed: `gcc gcc-c++ make autoconf libxml2-devel libcurl-devel libc-client`; every other selected devel package missing (§3.4 of the strategy) |
| O-03 | CWP adds the `/usr/local` library directories and `/usr/lib` to the linker path; the cache lists a `/usr/local` copy of `libpcre2-8` besides `/lib64`; OpenSSL 3 from `/lib64`. Exposure, not per-binary resolution (strategy §10) |
| O-04 | EPEL: ImageMagick-devel, libargon2-devel, libavif-devel, libsodium-devel, libtidy-devel, re2c; CRB: aspell-devel, oniguruma-devel; CWP repository: uw-imap-devel |
| O-06 | `cwpsvc` user and group exist (nologin, home under the CWP tree); resolved through NSS, never hard-coded |
| O-07 | Panel: `cwp-phpfpm` and `cwpsrv-phpfpm` run one CWP php-fpm with two configurations; their masters map the `/usr/local` `libpcre2-8` and OpenSSL 3 from `/usr/lib64` (architecture §15) |
| O-20 | Panel PHP version read from the binary: 8.3 series under the legacy `php71` prefix; external PCRE2 with JIT |
| O-18 | Test server only: one XFS root filesystem shared by all build locations, no `noexec`, quotas enabled; not universal (strategy §11) |
| O-19 | `libpq` installed, matching the AppStream `libpq-devel`; no PostgreSQL server, no PGDG packages |
| O-12 | Monit 6 optional, installed and running with no application check (`monit summary`: System only); CWP's php-fpm85 template exists as a reference (architecture §19) |
| O-21 | `csf.pignore` lists the panel php-fpm executable twice, no application PHP-FPM entry (architecture §20). Reported under the label O-10; recorded as O-21 because O-10 is the MySQL socket question |
| O-22 | Fresh CWP before any PHP selector run (corrected): `/opt/alt` absent; a global PHP 8.3 in `/usr/local/bin` (`php`, `php-cgi`, `phpdbg`, `lsphp`, `phpize`, `php-config`) with `/usr/bin/php` linking to it, configured under `/usr/local/php` (`php.ini`, `php.d`, `php.d.prebuild`, no `bin`); `mbstring.ini` only in `php.d.prebuild`; panel PHP and CWP configuration present (architecture §21, §22). Reported under the label O-05; recorded as O-22 because O-05 is the production `rpm -V libavif` check |
| O-23 | CWP global PHP CLI (8.3 series) and LiteSpeed `lsphp`: OpenSSL 1.1 needed directly through an RPATH into `/usr/local/opensslso`, OpenSSL 3 through the system `libcurl` and the CWP `libc-client`: mixed majors in one process; also the CWP `libpcre2-8` and legacy `libpcre` (strategy §10.1, architecture §23) |
| O-24 | `cwp-php-libs` RPM owns the CWP linker configuration, the CWP PCRE2 and libavif copies and the private OpenSSL 1.1 tree with its pkg-config metadata; protected vendor package (`OS_PROTECTED_PACKAGES`) |
| O-25 | Production EL9 host with several earlier PHP builders: a C probe under `env -i` took the PCRE2 header from `/usr/local/include`, linked the distribution library and loaded a newer `/usr/local` copy at run time, with one SONAME, and ran; four-phase provenance is required (architecture §5.5) |
| O-26 | Production EL9 host (anonymized): `rpm -V cwp-php-libs` reports changed PCRE2 symlink targets; static and libtool files added; four PCRE2 generations; a `Unable to start pcre module` failure resolved by an operator symlink correction; cause not established (audit F-20) |
| O-10 | `/var/lib/mysql/mysql.sock` exists as a Unix socket owned by the `mysql` account; `--with-mysql-sock` kept; ownership and permissions never changed or assumed; connectivity tested functionally |
| O-05 | Production EL9 host (anonymized): `rpm -V libavif-devel` reports the RPM-owned header, pkg-config and CMake files and the development symlink modified; header and metadata from an older release, symlink to an older ABI, RPM runtime intact; three providers share the name (audit F-21) |
| O-15 | Test server: SELinux disabled; not generalized (architecture §25) |

| ID | Pri | Where | Question | Why it matters | Command (read-only) | Expected output | Effect on architecture |
| --- | --- | --- | --- | --- | --- | --- | --- |
| **O-03** | P1 | snapshot 03, then one production server | Does the dynamic linker search `/usr/local/lib*`, and which `libpcre2-8`/`libssl`/`libcrypto` does it know? | Defines the clean baseline for "no global library changes" and shows whether a fresh CWP already exposes `/usr/local/lib` (incident mechanism, transitive PCRE2 risk) | `grep -rH . /etc/ld.so.conf /etc/ld.so.conf.d/ ; ldconfig -p \| grep -E 'libpcre2-8\|libssl\.so\|libcrypto\.so'` | Clean EL9: only `include ld.so.conf.d/*.conf` plus RPM-owned files; libraries only in `/lib64`. A `/usr/local/lib` entry means CWP adds it | If present at baseline: AC-14 must also assert nothing new appears under `/usr/local/lib*`, and verify must check `ldd` resolution per artefact. Decides D-5 |
| O-01 | P1 | snapshot 03 | Which build packages are already installed? | Sizes the OS-package phase and shows what CWP's installer pre-provides | `rpm -q gcc gcc-c++ make autoconf pkgconf-pkg-config libxml2-devel sqlite-devel openssl-devel libcurl-devel oniguruma-devel libicu-devel libzip-devel libsodium-devel libavif-devel libpq-devel uw-imap-devel ImageMagick-devel aspell-devel systemd-devel` (P03 list: [dependency-strategy.md](dependency-strategy.md); V1 answered the toolchain part) | Mostly "is not installed" | Fixes the EL9 package profile; confirms F-04 |
| O-04 | P1 | snapshot 03 | Which enabled repositories provide the required packages, and from where would `uw-imap-devel` come? | Repository enablement and trust; only unresolved package source | `dnf -C -q repoquery --qf '%{name}-%{evr} %{repoid}' uw-imap-devel libavif-devel libsodium-devel oniguruma-devel libtidy-devel libpq-devel ImageMagick-devel aspell-devel libargon2-devel` (`-C` uses cache only; drop `-C` if the cache is empty, which only refreshes metadata) | One line per available package with repo id; nothing for `uw-imap-devel` if no third-party repo is configured | Decides whether c-client becomes a class-B private dependency (D-1) |
| O-02 | P1 | snapshot 03; production server | Does generated CWP build state exist on a fresh install, and what format is `php85_pre.conf` on production? | F-02, F-03 | Snapshot: `ls -la /usr/local/cwp/.conf/php-fpm_conf/ 2>&1`. Production: `cat -A /usr/local/cwp/.conf/php-fpm_conf/php85_pre.conf` | Snapshot: missing or empty. Production: one line, `sh …;` separated, `$` only at the end | Confirms F-02 and that the builder needs no CWP-generated input |
| O-07 | P1 | snapshot 03 | Which PHP does the CWP panel use and how is it linked? | The panel must stay operational; it is the second victim of a global PCRE2/OpenSSL change | `systemctl list-units --type=service --all \| grep -iE 'php\|cwp'` then `ldd /usr/local/cwp/php71/bin/php \| grep -E 'pcre\|ssl\|crypto'` | `cwpsrv`, `cwp-phpfpm` (names [U]); panel PHP linked against system or `/usr/local/cwp` libraries | Defines AC-20 health check and the libraries that must not change |
| O-06 | P2 | snapshot 03 | Do `cwpsvc` user and group exist? | `[cwpsvc]` pool fails to start otherwise | `getent passwd cwpsvc; getent group cwpsvc` | One line each | Preflight check vs. hard failure |
| O-12 | P2 | snapshot 03 | Does CWP ship a Monit template for php-fpm85, and is Monit installed? | Monit contract conflict | `ls -l /usr/local/cwpsrv/htdocs/resources/conf/monit.d/ 2>&1 \| grep -i php; rpm -q monit` | Template list; Monit installed or not | **Answered in V1** (above): the template is a reference; preservation by default, `--enable-monit` to register |
| O-18 | P2 | snapshot 03 | Is `/tmp` or `/var/tmp` mounted `noexec`, and how much space is free? | `configure` and `phpize` execute scripts in the workspace; disk for sources, build and backups | `findmnt -no TARGET,OPTIONS /tmp /var/tmp; df -h / /opt /usr/local /var` | Mount options; free space ≥ 5 GB | Workspace location (`/var/lib/cwp-php-builder/work`) and preflight thresholds |
| O-08 | P2 | production server | What does a working php-fpm85 tree look like (owners, modes, extra files)? | Exact layout and permissions to reproduce, and any CWP-written registration files | `find /opt/alt/php-fpm85/usr/etc /opt/alt/php-fpm85/usr/var /opt/alt/php-fpm85/usr/php -maxdepth 2 -printf '%M %u:%g %p\n'` | Pools under `users/`, sockets owned by users, `php.d/*.ini` | Template for render phase; backup scope |
| O-09 | P2 | production server | What does a CWP-written user pool contain? | Socket naming, user, includes that the builder must keep working | `sed -n '1,40p' "$(ls /opt/alt/php-fpm85/usr/etc/php-fpm.d/users/*.conf \| head -1)"` (redact names) | `[user]` pool, `listen = …/var/sockets/<user>.sock` [A] | Confirms socket path contract and preserved directories |
| O-11 | P2 | production server | How do vhosts reference PHP-FPM sockets? | Apache `proxy_fcgi` contract | `grep -rhoE 'proxy:unix:[^"|]+' /usr/local/apache/conf.d/vhosts/ \| sort -u \| head -5` | `proxy:unix:/opt/alt/php-fpm85/usr/var/sockets/<user>.sock` | Confirms that sockets are the only coupling between CWP vhosts and the builder |
| O-14 | P2 | production server | Where does CWP record that PHP-FPM 8.5 exists? | Version discovery; must not fabricate registration | `grep -rlE 'php-fpm85\|8\.5\.1[0-9]' /usr/local/cwp/.conf/ 2>/dev/null \| head` | Generated conf files, possibly a version/state file | If only the selector files reference it, discovery is probably filesystem/unit based [U]; confirm by VPS test AC-21 |
| O-15 | P3 | snapshot 03 | SELinux mode? | Socket labels and `ldd` behaviour | `getenforce` | `Disabled` | **Answered in V1** (above): disabled on the test server; detected at run time on every host |
| O-10 | P3 | snapshot 03 | Does the compiled-in MySQL socket path exist? | mysqli/pdo_mysql default socket | `ls -l /var/lib/mysql/mysql.sock` | Socket owned by `mysql` | Keep or change `--with-mysql-sock` |
| O-05 | P3 | production server | Are RPM-owned libavif files intact? | F-06: source build into `/usr` | `rpm -V libavif libavif-devel` | No output if intact | If modified, document a production clean-up step (outside builder scope); **answered** (above, F-21) |
| O-13 | P3 | production server | Does CWP's UI edit `php.ini` of php-fpm85 after installation? | Merge strategy for `php.ini` | `rpm -qf /opt/alt/php-fpm85/usr/php/php.ini 2>&1; stat -c '%y' /opt/alt/php-fpm85/usr/php/php.ini` | Not owned by any package; mtime later than last build if the UI edits it | Decides whether `php.ini` is "shared, merge" or "builder-owned" |
| O-19 | P2 | snapshot 03, then target servers | Which repository provides the PostgreSQL client library, in which version, and is another PostgreSQL client or repository present? **V1 answered the first two**: `libpq` and `libpq-devel` 13 from `appstream`, with `pg_config`, `libpq-fe.h`, `libpq.so` and `libpq.pc`. Open: other clients or repositories on target servers | `pgsql`/`pdo_pgsql` are required (P03A); PHP 8.5.14 needs `libpq >= 10` found through pkg-config | `rpm -q libpq libpq-devel postgresql; dnf -C -q repoquery --qf '%{name}-%{evr} %{repoid}' libpq libpq-devel; dnf -C -q repolist` | `libpq-devel` available from `appstream`, version ≥ 10; no PostgreSQL repository besides the distribution | Confirms the assumed repository of `libpq-devel`; a different provider needs an operator decision (D-9) |
| O-16 | P3 | production server | What does the production unit look like? | Type, PIDFile, command line used by Monit | `systemctl cat php-fpm85` | Upstream template with prefix substituted | Template for unit rendering |

**Next command:** none. Every V1 observation is answered; P04 rediscovers each one at run time instead of relying on these records.
