# Acceptance criteria: milestone 1 (EL9 / PHP 8.5.14)

Milestone 1 is accepted when every **required** criterion below passes on a VPS restored from snapshot `03-cwppro-clean-firewall`, using a tagged builder commit, with evidence stored as described in [el9-integration.md](el9-integration.md). Presence of an extension in `php -m` is never sufficient: each extension criterion has a functional check.

Architecture references: [standalone-builder.md](../architecture/standalone-builder.md). Finding IDs (F-xx): [repository-audit.md](../architecture/repository-audit.md).

## 1. Test levels

| Level | Name | Runs where | Tooling | What it proves |
| --- | --- | --- | --- | --- |
| L1 | Static analysis | Local, any Linux | `bash -n`, ShellCheck (`-S style`, `-x`), `shfmt -d`, grep-based policy checks | Syntax, quoting, forbidden patterns (`curl -k`, `http://`, `ldconfig`, `/usr/local/lib`, `eval`, `LD_LIBRARY_PATH`, references to `/usr/local/cwp/.conf` or the CWP hook tree) |
| L2 | Unit | Local, unprivileged | Bats-core with `bats-support`/`bats-assert` vendored as Git submodules or pinned tarballs | Pure functions: profile validation, support matrix, version parsing, job calculation, configure line assembly, manifest comparison, ini merge decisions, template rendering, `phpize` relocation |
| L3 | Fixture | Local, unprivileged, temporary root | Bats + fake `os-release`, fake `rpm`/`dnf`/`systemctl` shims on `PATH`, fake `phpize`/`php-config`, temp directories | Phase contracts without root: plan output, preflight decisions, activation/rollback file moves on a fake prefix, merge policy on sample configs, exit codes |
| L4 | Disposable build | Local container or VM with AlmaLinux 9 (no CWP) | Podman/Docker `almalinux:9` | `fetch` + `build` + stage tests (no activation): PHP compiles with the profile, extensions load, PCRE JIT and OpenSSL checks. Catches package-list gaps early |
| L5 | Clean CWP install | VPS from snapshot 03 | `tests/integration/` scripts run by the operator | AC-01…AC-25, AC-27…AC-29, AC-32 |
| L6 | Upgrade | VPS from snapshot 03 with a CWP-built php-fpm85, and with a previous builder release | same | AC-26, AC-30, AC-33 |
| L7 | Failure injection | VPS | Environment switches understood only by the test build (`CPB_TEST_FAIL_AT=<phase>`), corrupted cache entries, a broken template | AC-31, AC-34 |
| L8 | Functional PHP | Stage (L4) and live (L5) | `tests/integration/php/*.php`, each prints `OK <name>` or fails with a reason | AC-04…AC-13, AC-16…AC-19, AC-24, AC-25, AC-27, AC-28, AC-38 |
| L9 | CWP compatibility | VPS | Manual UI steps with a checklist + scripted HTTP checks | AC-20…AC-22, AC-26, AC-29, AC-36 |
| L10 | Incident regression | L3 and L5 | Dedicated tests | AC-08, AC-09, AC-14, AC-37, AC-39 |

### 1.1 Tool evaluation

| Tool | Decision | Reason |
| --- | --- | --- |
| ShellCheck | Adopt, pinned version, zero findings required | Catches the classes of bugs seen in the audit (unquoted globs, `cd` without check, ignored exit codes) |
| Bats-core | Adopt for L2/L3 | Bash-native, no runtime beyond Bash, TAP output, simple mocking through `PATH` shims |
| shfmt | Adopt in check mode | Consistent formatting reduces diff noise in reviews |
| shellspec | Not adopted | More features than needed; Bats is enough |
| Molecule/Ansible/Testinfra | Not adopted | Adds a Python stack the servers do not need |

### 1.2 Local vs. VPS

- **Local** (no server, no root): L1, L2, L3, and L4 if a container runtime is available. These are the TDD loop of every prompt.
- **VPS only**: L5–L7, L9 and the live part of L8. Run by the operator; the assistant never connects to the VPS.
- No test requires a production server. Production observations (cwp-compatibility §6) are inputs to design, not tests.

### 1.3 CI

GitHub Actions, if added, uses **only** `on: workflow_dispatch`, runs L1–L3 (and optionally L4 in a container), and has no secrets and no deployment steps. No `push`, `pull_request` or `schedule` triggers.

## 2. Criteria

Legend: **Req** = required for milestone 1; **Cond** = required if the stated condition holds. "Stage" = checked against the staged tree before activation; "Live" = checked after activation.

### 2.1 Starting conditions and inputs

| ID | Criterion | Pass condition | Verification | Level |
| --- | --- | --- | --- | --- |
| AC-01 | Installs from snapshot 03 | Run starts on a VPS restored from `03-cwppro-clean-firewall`; `/opt/alt/php-fpm85` does not exist before the run; run exits 0 | Baseline capture shows prefix absent; run log; exit code | L5 |
| AC-02 | No generated CWP build configuration required | `/usr/local/cwp/.conf/php-fpm_conf/php85*.conf` absent before and after the run; builder source contains no reference to `/usr/local/cwp/.conf` or `/usr/local/cwpsrv/htdocs/resources/conf` | Baseline listing; L1 policy grep | L1, L5 |
| AC-03 | No dependency on an existing PHP 8.5 toolchain | Until `activate`, the builder executes no binary under `/opt/alt/php-fpm85/usr`; all `phpize`/`php-config`/`php` invocations point into `work/` | L3 test asserting every recorded `run` command path; on the VPS, AC-01 (prefix absent at start) covers the fresh case | L3 |
| AC-04 | Requested version | CLI `PHP_VERSION === "8.5.14"`, `PHP_ZTS === 0`; FPM request returns the same version and `PHP_SAPI === "fpm-fcgi"` | `php -r`; FastCGI request via `cgi-fcgi` to `cwpsvc.sock` (test tool installed by the harness, not the builder) | L8 Stage+Live |
| AC-05 | Working CLI | `php -v` exit 0; `php -m` exit 0 with empty stderr (no startup warnings) | Command capture | L8 Stage+Live |
| AC-06 | Working PHP-FPM | `php-fpm85` active; `cwpsvc.sock` exists, owner `cwpsvc:cwpsvc`, mode `0640`; a FastCGI request to it returns HTTP 200 with the expected body | `systemctl is-active`; `stat`; `cgi-fcgi` | L5 |

### 2.2 Libraries and isolation

| ID | Criterion | Pass condition | Verification | Level |
| --- | --- | --- | --- | --- |
| AC-07 | System OpenSSL 3 at compile time and runtime | `OPENSSL_VERSION_TEXT` starts with `OpenSSL 3.` and equals the major/minor of `rpm -q openssl-libs`; `ldd` of `php`, `php-fpm` and every extension resolves `libssl`/`libcrypto` to `/lib64` files owned by `openssl-libs`; no resolved path contains `opensslso`, `ssls` or `/usr/local`; a TLS handshake with a local `openssl s_server` succeeds | `php -r`; `ldd` + `rpm -qf`; scripted TLS test | L8 Stage+Live |
| AC-08 | Bundled PCRE2 with working JIT | `php -i` shows `PCRE JIT Support => enabled`; `PCRE_VERSION` equals the version bundled in 8.5.14; `readelf -d` of `php` and `php-fpm` has **no** `NEEDED libpcre2-8`; a JIT-dependent workload (`preg_match` over 1 MB with `pcre.jit=1`) returns a match and `preg_last_error() === PREG_NO_ERROR` | `php -i`; `readelf`; test script | L8, L10 |
| AC-09 | No builder-installed global PCRE2 | The set of `libpcre2*` files under `/usr/local`, `/usr/lib64`, `/lib64` is identical before and after the run, including the CWP-provided copy under the `/usr/local` library directory that O-03 found on the baseline (never overwritten or removed); every one under `/usr/lib64` is RPM-owned | Before/after `find` + `rpm -qf` + hashes | L10 |
| AC-14 | No unintended global library changes; actual resolution verified | Baseline (O-03, O-07): CWP's `cwp-php-libs.conf` and `cwpsecure-tools.conf` put the `/usr/local` library directories and `/usr/lib` on the linker path, the cache lists a CWP `libpcre2-8`, and the panel PHP really maps it. Pass: `/etc/ld.so.conf`, `/etc/ld.so.conf.d/*`, the `ldconfig -p` output, and the file lists, hashes, symlink targets and inode identities under the `/usr/local` library, include and bin directories are identical before and after (preserved, nothing added, removed or replaced); for the CLI, FPM and every extension, the actual resolution of every direct and transitive dependency (`ldd`, `LD_DEBUG=libs` for a CLI and an FPM start, and `/proc/<pid>/maps` of the running FPM master) is recorded, resolves to RPM-owned files and loads nothing from `/usr/local`, or each exception is reported with the library that pulls it in; no running process of the panel or of other PHP versions maps a deleted or replaced library after the run | Snapshot diff; `ldd`/`rpm -qf` loop; `LD_DEBUG`; `maps` comparison | L10, L5 |
| AC-15 | Write scope respected | `rpm -Va` output identical before and after (no RPM-owned file modified); filesystem diff outside `/proc /sys /run /tmp /var/tmp /var/log /var/cache /var/lib/dnf /var/lib/rpm` shows changes only in the allowed list of the architecture §6 plus newly installed RPM files | Snapshot diff tool in the harness | L5 |

### 2.3 Extensions (functional, not just loaded)

| ID | Criterion | Pass condition | Verification | Level |
| --- | --- | --- | --- | --- |
| AC-10 | GD with AVIF, JPEG, PNG, WebP | `gd_info()` reports AVIF, JPEG, PNG, WebP support; for each format: create 16×16 truecolor image, write, read back, size and a sampled pixel match within codec tolerance | `tests/integration/php/gd.php` | L8 |
| AC-11 | IMAP | `phpversion('imap') === '1.1.2'` (or the pinned version); `imap_rfc822_parse_adrlist`, `imap_utf7_encode/decode`, `imap_mime_header_decode` return expected values; **Cond** (Dovecot reachable on the VPS): `imap_open` to `{127.0.0.1:993/imap/ssl/novalidate-cert}` with a disposable test account lists `INBOX` | test script | L8 |
| AC-12 | Redis extension (phpredis) | In CLI and in an FPM request: `extension_loaded('redis')` and `class_exists('Redis')`; pinned version loaded. Against a disposable backend started by the harness from `OS_TEST_BACKENDS` (Redis on EL9, Valkey on EL10; the executable name comes from the profile): connection, `PING`, `SET`/`GET`, expiry, increment, pipeline, `MULTI`/`EXEC` transaction, Lua script execution, authentication with a throw-away password, each over a Unix socket and over TCP on loopback. Never against a production Redis or Valkey, and no production service is installed, replaced, enabled, restarted or reconfigured | `tests/integration/php/redis.php` | L8 |
| AC-13 | Imagick | Pinned version loaded; `Imagick::queryFormats()` includes PNG, JPEG and WEBP; resize + format conversion PNG→JPEG→WEBP succeeds; `Imagick::getVersion()` matches the installed ImageMagick RPM major | test script | L8 |
| AC-16 | Memcache | **Req unless Q-01 grants an exception**: pinned PECL memcache loaded; `set/get/delete` against a temporary `memcached` started by the harness | test script | L8 |
| AC-17 | APCu | CLI with `apc.enable_cli=1`: `apcu_store/fetch/inc` work; FPM: a value stored in request 1 is fetched in request 2 of the same pool | test script + two FastCGI requests | L8 |
| AC-18 | Sodium and Argon2 | `sodium_crypto_secretbox` round-trip; `sodium_crypto_sign_detached` verify; `password_hash(..., PASSWORD_ARGON2ID)` + `password_verify` succeed | test script | L8 |
| AC-19 | OPcache with PHP 8.5 semantics | `php -n -m` lists `Zend OPcache` (built in); no ini file contains `zend_extension=…opcache`; in an FPM request `opcache_get_status(false)['opcache_enabled'] === true`; no startup warning | `grep -r`; FastCGI request | L8 |
| AC-24 | MySQLnd, PDO MySQL, MySQLi | `mysqli_get_client_info()` contains `mysqlnd`; against the local MariaDB with a disposable test database: PDO prepared insert/select round-trip, MySQLi prepared statement round-trip, connection over the default socket | test script | L8 |
| AC-25 | Intl, ZIP, mbstring | `NumberFormatter('hu_HU')` formats `1234.5` as expected; `Collator` sorts Hungarian accented words; `ZipArchive` create → add → reopen → extract round-trip; `mb_strtoupper('árvíztűrő tükörfúrógép')` correct; `mb_regex_encoding()` usable | test script | L8 |
| AC-27 | Process control for Laravel workers | CLI: `pcntl_async_signals(true)`; a forked child receives `SIGTERM`, runs its handler and exits with the expected code; `posix_getpid`, `posix_kill`, `pcntl_waitpid` behave; `proc_open` available | test script | L8 |
| AC-28 | PSpell | **Cond** (pspell in the selected profile, Q-07): loaded; with `aspell-en` installed by the harness, `pspell_check` accepts "house" and rejects "hhouse" | test script | L8 |

### 2.4 Service, configuration and CWP integration

| ID | Criterion | Pass condition | Verification | Level |
| --- | --- | --- | --- | --- |
| AC-20 | CWP panel PHP stays operational and untouched | Both panel FPM services, discovered at run time (architecture §15; O-07: `cwp-phpfpm` and `cwpsrv-phpfpm` on the test server), keep the same `MainPID` and `ActiveEnterTimestamp` before, during (sampled every 5 s) and after the run, and are never stopped, restarted or reloaded by the builder; their executables, configurations, unit files and drop-ins have unchanged hashes; the libraries their running masters map (`/proc/<pid>/maps`) have unchanged paths, hashes and inode identities, none is `(deleted)` or replaced, and the global PCRE2 libraries and symlink targets are unchanged; the panel answers functionally (login page 200 on the panel HTTPS port, a request through each panel FPM service); the panel binary's version, read from the binary, is unchanged. A restart by CWP's own recovery (`Restart=always`, AI-Robot) is reported as an anomaly | Harness sampler; before/after capture of `systemctl show`, `/proc/<pid>/exe`, `/proc/<pid>/maps`, hashes | L9, L5 |
| AC-21 | User and domain PHP selection | In the CWP UI, a disposable test account/domain is switched to PHP-FPM 8.5; a request to the domain returns `PHP_VERSION 8.5.14`, `fpm-fcgi`, and the process user equals the account; switching back to another handler works | Manual checklist + scripted HTTP check | L9 |
| AC-22 | Valid systemd service | `systemd-analyze verify php-fpm85.service` clean; enabled; `systemctl restart` and `reload` succeed; unit reaches `active (running)` only after FPM is ready (`Type=notify` if `--with-fpm-systemd` is adopted); CWP's service page can restart it | `systemctl`, `systemd-analyze`, manual UI step | L5, L9 |
| AC-23 | Valid FPM configuration | `php-fpm -t` exits 0 for the live config; `cwpsvc.conf` matches the CWP-gen contract (cwp-compatibility §3) | command; template diff | L5 |
| AC-29 | Firewall and SSH unharmed; CSF exclusions only on opt-in | Hashes of `/etc/csf/csf.conf`, `csf.allow`, `csf.deny`, `/etc/ssh/sshd_config`, `/etc/ssh/sshd_config.d/*` unchanged; `sshd` and LFD active; a new SSH session succeeds after the run. **Default:** `csf.pignore` is byte-identical, CSF and LFD are not reloaded, and pre-existing duplicate entries (O-21: the panel php-fpm listed twice) are reported, not removed. **With `--enable-csf-pignore`:** only the target's exact FPM executable is added, exactly once, never a generic PHP CLI binary or a pattern; a second run adds nothing and does not reload; rollback removes only the builder's entry; the panel prefix is discovered, not hard-coded (architecture §20) | Snapshot diff; L3 with fixture `csf.pignore` files (clean, with duplicates, with an existing target entry); operator SSH | L3, L5, L9 |
| AC-36 | Monit: preservation by default, registration only on opt-in | **Preservation (default, Monit installed or not):** Monit is never installed, enabled, started or reloaded; the installed, active, configured and monitored states are discovered separately (architecture §19); with the V1 baseline (Monit running, `monit summary` lists only System) nothing is registered and every Monit file and the summary are unchanged; a monitored target check is unmonitored alone, confirmed before the FPM stop, and returned to its recorded state after success, rollback or `recover`; other checks stay monitored; operator-owned and customized files are byte-identical; no CWP marker is written; Monit is reloaded only after a change and a passing `monit -t`. **Registration (`--enable-monit`, new installations):** one builder-owned check, matched by configuration path, validated with `monit -t` before one reload, recorded in the manifest, removed by rollback; an existing target check is reported and left. Failure injection: el9-integration §5.3 | L3 with fake `monit`, `systemctl` and configuration trees; L9 on the test server | L3, L9 |

### 2.5 Lifecycle and robustness

| ID | Criterion | Pass condition | Verification | Level |
| --- | --- | --- | --- | --- |
| AC-26 | Upgrade of an existing installation | Starting from a CWP-selector-built php-fpm85 (created on a 03 clone) and from a previous builder release: after the run all `users/*.conf` are byte-identical, `php.ini` is unchanged (policy §5.4), all user sockets reappear, domains answer, interruption of FastCGI service ≤ 10 s measured by the sampler | Harness diff + sampler | L6 |
| AC-30 | Repeatable result | A second `install` with identical inputs exits 0 as a no-op: no file under the write scope changes (hash diff empty), `ActiveEnterTimestamp` of `php-fpm85` unchanged, `csf -r` not executed | Snapshot diff; `systemctl show` | L6 |
| AC-31 | Failure does not destroy a working installation | For each injected failure — bad sha256, configure error, compile error, required extension build failure, extension load failure, candidate `php-fpm -t` failure, failure after restart — the run exits with the documented code, live PHP version and file hashes equal the pre-run state (or are restored), `php-fpm85` is active, and the log names the phase | L7 matrix | L7, L3 |
| AC-32 | Works after reboot | After `reboot`: `php-fpm85` active, `cwpsvc.sock` present, AC-04/05/06/19/20 smoke passes, no failed units related to PHP | Harness after reboot | L5 |
| AC-33 | Rollback | `rollback 8.5` restores the previous tree, verify passes, version equals previous | command + verify | L6 |
| AC-34 | Exclusive execution | A second concurrent run exits 6 immediately without side effects | L3 with `flock` on a temp dir; L7 on the VPS | L3, L7 |
| AC-35 | Diagnostics | Each run produces `logs/<run-id>.log` with phase banners, the resolved plan, the configure line, all external command output and a final status line; no credentials appear | Log inspection; L3 test on log format | L3, L5 |
| AC-37 | Incident regression | **On a disposable VPS clone only**: the baseline already puts the `/usr/local` library directory on the linker path (O-03); plant a deliberately non-JIT `libpcre2-8.so.0` there, after backing up the CWP-provided copy, and refresh the cache on the clone. The new PHP CLI and FPM still start and AC-08 passes; the test reports whether any transitive library (e.g. `libselinux`) loads the planted copy. The clone is discarded afterwards | L10 scenario on a throw-away clone, never on 03 itself | L10 |

### 2.6 PostgreSQL (operator requirement, Prompt 03A)

Required from the first release. Tests use a disposable PostgreSQL instance started by the integration harness, with a throw-away database and role; no production credentials. MySQL criteria (AC-24) are unchanged.

| ID | Criterion | Pass condition | Verification | Level |
| --- | --- | --- | --- | --- |
| AC-38 | PostgreSQL extensions | In CLI and in an FPM request: `extension_loaded('pgsql')` and `extension_loaded('pdo_pgsql')` are true; `PDO::getAvailableDrivers()` contains `pgsql`; `pg_connect` to the disposable instance succeeds; a PDO `pgsql:` connection succeeds; a prepared statement executes with bound parameters (`pg_query_params`, PDO named and positional binding); a transaction commits and another rolls back with the expected row counts; a UTF-8 string (`árvíztűrő tükörfúrógép`) and a JSONB document round-trip unchanged | `tests/integration/php/pgsql.php`, CLI and FastCGI | L8 Stage+Live |
| AC-39 | libpq runtime linkage | `config.log` shows libpq found through pkg-config; `ldd` of `php` and `php-fpm` resolves `libpq.so.5` to `/usr/lib64` owned by the `libpq` RPM (`rpm -qf`); nothing resolves under `/usr/local`; no PostgreSQL server package was installed by the builder and no cluster was initialized | `ldd` + `rpm -qf`; snapshot diff | L8, L10 |

### 2.7 Upgrade lifecycle and recovery (Prompt 03A)

Design in [standalone-builder.md §11–14](../architecture/standalone-builder.md#11-production-upgrade-lifecycle). AC-26 keeps its 10-second FastCGI interruption limit.

| ID | Criterion | Pass condition | Verification | Level |
| --- | --- | --- | --- | --- |
| AC-40 | Independent build and activation | `build` leaves the live tree, unit, user pools and `ActiveEnterTimestamp` of `php-fpm85` unchanged and prints a build id; a later `activate <build-id>` executes no compiler; `activate` refuses a version string, an unknown id, a failed build and a candidate whose hashes differ from its manifest | L3 with fake prefix; L6 hash diff and process accounting | L3, L6 |
| AC-41 | Interruption measured separately | The operation report lists build time, drain time and FastCGI interruption separately; the interruption (stop to first successful FastCGI response) is ≤ 10 s, measured by the sampler | report + sampler | L6 |
| AC-42 | Isolated candidate test | Before activation, a temporary FPM instance of the candidate answers FastCGI requests on a private socket; it never binds a CWP socket and is stopped afterwards | L3 fake; L5 `ss -xlp` capture | L3, L5 |
| AC-43 | Concurrent configuration change | A user pool added or changed between build and activation appears unchanged in the activated tree, and the candidate checks were re-run without recompiling | L3; L6 with a CWP UI change between build and activate | L3, L6 |
| AC-44 | Application process coordination | For each configured integration (supervisor, systemd worker and timer, Laravel queue and Horizon, scheduler, Symfony Messenger, Mautic consumers, cron wrapper, Monit): the original running or stopped state is restored; no replacement worker starts during activation; drains finish within their bounded timeout; a drain timeout aborts before the service stop and restores everything; no scheduled job runs twice; `crond`, other PHP versions and unrelated services keep their `ActiveEnterTimestamp`; no PHP process is killed by pattern | L3 with fake `supervisorctl`, `systemctl`, `artisan`, `monit`; L6 with disposable workers | L3, L6 |
| AC-45 | Unknown affected processes | A process running from the target prefix that no integration covers is reported; with policy `abort` activation does not start, with `wait` it waits within the bound, `proceed` needs an explicit option for that run | L3 | L3, L6 |
| AC-46 | Crash recovery | For each interruption point (SSH disconnect, builder killed, reboot, between the two renames, FPM start failure, missing socket, failed FastCGI check, worker restart failure), `recover` reaches a verified installation and restores the recorded application state; running `recover` twice gives the same result | L3 journal fixtures; L7 on a disposable VPS | L3, L7 |
| AC-47 | Retention | The last known-good installation is never deleted automatically; failed candidates are kept as `usr.failed-<operation-id>` | L3 | L3, L6 |
| AC-48 | Outcome classification | Build failure, activation failure with rollback or abort, rollback failure, application recovery failure and manual intervention required end with exit 3, 4, 5, 9 and 10 respectively and are named in the report | L3, L7 matrix | L3, L7 |
| AC-49 | Permissions and SELinux contexts | After a swap, owners, modes and (if SELinux is enabled, O-15) contexts of the prefix, sockets directory and user pools equal the recorded values | snapshot diff | L5, L6 |
| AC-50 | Operation report | Each activation writes a report with the build id, every lifecycle step and its duration, suspended and restored integrations, verification results and the final outcome; no credentials appear | L3 format test; L6 inspection | L3, L6 |

### 2.8 Preflight, discovery and drift (P04, P11A)

| ID | Criterion | Pass condition | Verification | Level |
| --- | --- | --- | --- | --- |
| AC-51 | Package state classification | For every selected package, `check` reports one of: installed and compatible, installed but incompatible, missing but available, missing and unavailable, conflicting versions; compatibility is judged from package metadata, not from hard-coded versions; compatible packages are never reinstalled; a second run with the same state plans nothing; no prior CWP PHP selector run is assumed | L3 with fake `rpm` and `dnf` fixtures for each state; V2 on the test server | L3, L5 |
| AC-52 | Filesystem and storage preflight | For each location the run writes, `check` reports the mount identity, filesystem type, free space and inodes, read-only and `noexec` state, effective write and execute capability, applicable quotas and SELinux mode, and the peak storage need per filesystem with shared mounts counted once and existing occupied space not double-counted. It fails with an actionable diagnostic when no suitable workspace exists, accepts an explicitly configured alternative workspace, and refuses an activation target on a different filesystem from its candidate. It never remounts, changes quotas or SELinux | L3 with fake `findmnt`, `df`, `stat`, quota and SELinux tools for each scenario of el9-integration §5.1 | L3, L5 |
| AC-53 | Runtime discovery of the panel PHP | `check` identifies each panel FPM service by unit identity, executable (`/proc/<pid>/exe`) and configuration path, reads the PHP version from the binary, and works unchanged when fixtures rename the prefix (`php71` to `php83` or an arbitrary path), upgrade the panel PHP patch level, or let two services share one executable; no prefix, version, PID or library version is hard-coded; hidden `/proc` entries (hidepid) are reported, not treated as absent processes | L3 with fake `systemctl show`, `/proc` trees and binaries | L3, L5 |
| AC-54 | Environment drift between build and activation | With a fixture or a real change between `build` and `activate`: a changed PCRE2 or OpenSSL runtime, a changed linker configuration, a changed panel or application unit, a renamed panel prefix, a panel PHP upgrade, a changed mount identity, or a CWP update during the build or during activation, `activate` classifies each difference (harmless, revalidatable, blocking), re-runs the affected checks, and stops with exit 10 when compatibility cannot be established; PID changes alone are harmless; a stale panel configuration or library is never restored | L3 fixture fingerprints; L6 with a simulated CWP update on a disposable VPS | L3, L6 |
| AC-55 | Service account resolution | `cwpsvc` and its group are resolved through NSS; ownership checks use the resolved identities; fixtures with a different UID, a different GID, UID ≠ GID, a missing user or a missing group give a pass or an actionable failure respectively; no account is created or modified | L3 with fake `getent` | L3 |
| AC-56 | Graceful application FPM stop | The application service is stopped gracefully (`SIGQUIT` or an equivalent recorded drop-in), its effective `KillSignal`, `Restart` and `OnFailure` are discovered, an in-flight request completes, and the service is not restarted automatically between stop and rename | L3 with fake `systemctl`; L6 with a slow request during activation | L3, L6 |
| AC-57 | Target installation state | `check` classifies the target as one of `FRESH_INSTALL`, `CONFIG_ONLY`, `EXISTING_CWP_BUILD`, `EXISTING_CUSTOM_BUILD`, `EXISTING_MANAGED_BUILD`, `PARTIAL_INSTALL`, `INCONSISTENT` from binaries, units, sockets, manifests and package ownership, never from directory existence alone; builder ownership requires a valid manifest; `PARTIAL_INSTALL` leads to `recover`, `INCONSISTENT` to exit 10; a missing target path is inspected at its nearest existing parent (filesystem identity, ownership, permissions, symlink safety, SELinux); `plan` and `check` create nothing (architecture §21) | L3 with an independent fixture tree per state, including the V1 fresh baseline (O-22) | L3, L5 |
| AC-58 | First installation and its rollback | On a fresh CWP without any PHP selector run (`/opt/alt` absent), `install` succeeds without a previous runtime, service, socket or rollback directory; a failure injected at each activation step rolls back to the original absence of every builder-created resource, while every pre-existing file (panel PHP, global PHP configuration, CWP configuration) is byte-identical | L3 fixture; L6 on a disposable clone of snapshot 03 | L3, L6 |
| AC-59 | Inherited configuration and module inventories | No INI file is copied from a prebuild directory; installation origin is not inferred from INI files; built-in and shared extensions are classified from the binary; a duplicate load or an incompatible inherited extension binary is rejected; CLI and FPM module inventories are verified separately and both equal the plan; any startup warning fails validation (architecture §22) | L3 fixture INI trees; L5 `php -m`, `php-fpm -m`, FastCGI `get_loaded_extensions()` with warnings captured | L3, L5 |
