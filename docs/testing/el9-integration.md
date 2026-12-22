# EL9 integration testing on the disposable VPS

This document covers test levels L5–L7, L9 and the live part of L8 from [acceptance-criteria.md](acceptance-criteria.md). Local levels (L1–L4) need no server.

## 1. Ground rules

- The **operator** restores snapshots and runs every command on the VPS. The assistant prepares scripts and reads results the operator chooses to share; it never connects to the VPS and holds no credentials.
- Snapshot `03-cwppro-clean-firewall` is the official baseline and is **never modified in place**: every scenario starts with a restore, and destructive scenarios (AC-37) run only on a disposable restore that is discarded afterwards.
- Test tooling that is not part of the builder (`fcgi` for `cgi-fcgi`, `redis`, `memcached`, `aspell-en`, a test MariaDB user, a disposable PostgreSQL instance, disposable application workers, a test CWP account) is installed by the **harness after** the baseline capture and is listed in the evidence, so it is never mistaken for a builder side effect.
- PostgreSQL tests (AC-38) use a disposable instance started by the harness: the distribution `postgresql-server` package installed after the baseline capture, a cluster in a throw-away directory listening on a Unix socket only, a throw-away role and database. It is stopped and removed after the run. No production database or credentials are used. The builder itself never installs a server or initializes a cluster (AC-39).
- Redis tests (AC-12) start a disposable backend selected from the OS profile (`OS_TEST_BACKENDS`: `redis-server` on EL9; `valkey-server` on future EL10 profiles). The harness never assumes the executable name, uses a throw-away directory, a Unix socket and a loopback TCP port, and a throw-away password; a production Redis or Valkey is never contacted, installed, replaced, enabled, restarted or reconfigured.
- The CWP panel is observed, never managed (architecture §15): the harness discovers its FPM services at run time, records `MainPID`, `/proc/<pid>/exe` and `/proc/<pid>/maps` before and after, runs as root because `cwp-hidepid` may hide processes from other users, and reports any restart by CWP's own recovery (`Restart=always`, AI-Robot). The `cwp-rspamd-redis` instance is never used.
- Application coordination tests (AC-44, AC-45) use disposable workers created by the harness: a supervisor program, a systemd service and timer, a cron entry through the configured wrapper, and a minimal Laravel-style queue worker. They run under a test account and are removed afterwards.
- One diagnostic step at a time. The harness is a set of small scripts, each with one purpose, not one large diagnostic script.

## 2. Resources

| Resource | VPS | Consequence |
| --- | --- | --- |
| CPU | 4 vCPU | `-j4` default; PHP 8.5 full build expected in the tens of minutes [A]; measure on the first run |
| RAM | 8 GB | Job formula in the architecture §6; OOM evidence from a past 8.3 build (F-17) means the harness records `dmesg` OOM lines |
| Disk | 50 GB | Source + build tree ≈ 2–3 GB [A], one previous installation kept, cache; preflight requires ≥ 5 GB free |
| Network | Public IPv4, firewall | Downloads only from php.net, PECL, GitHub and the OS mirrors; no inbound test traffic needed except the operator's SSH and browser for the CWP UI |

## 3. Snapshots and scenarios

```mermaid
flowchart TD
    S3[(03-cwppro-clean-firewall)] --> R1[restore] --> T1[T1 clean install]
    T1 --> T2[T2 repeat run no-op]
    T2 --> T5[T5 reboot]
    T5 --> T6[T6 builder-to-builder upgrade + rollback]
    S3 --> R2[restore] --> L0[create legacy state: CWP selector builds php-fpm85] --> T3[T3 takeover upgrade from CWP build]
    S3 --> R3[restore] --> T4[T4 failure injection matrix]
    S3 --> R4[restore, discard after] --> T7[T7 incident regression AC-37]
    S2[(02-clean-cwp)] -. optional .-> T8[T8 install without CSF, Monit absent paths]
    S1[(01-clean-el9)] -. not used for acceptance .-> T9[T9 builder refuses: CWP not present]
```

| Scenario | Start | Steps | Criteria |
| --- | --- | --- | --- |
| T0 Baseline capture | fresh 03 | Run the baseline scripts only (§4). Shared with the assistant to fix profile assumptions. Answered in V1: O-01, O-03, O-04, O-06, O-07, O-12, O-18, O-19, O-20, O-10, O-15, O-21, O-22, O-23, O-24 (O-05, O-25, O-26 from a production host). Outstanding: none | input to P03 |
| T1 Clean install | fresh 03 | baseline → `./build.sh check 8.5.14` → `./build.sh install 8.5.14` → after-capture → functional tests → CWP UI checklist | AC-01…AC-25, AC-27…AC-29, AC-35, AC-36 |
| T2 Repeat | after T1 | `./build.sh install 8.5.14` again → after-capture | AC-30 |
| T3 Takeover | fresh 03 + CWP selector build of php-fpm85 via the CWP UI (the old "step 1") | create a test account on 8.5, record pools, then run the builder | AC-26, AC-14 (shows what the legacy build changed vs. what the builder changes) |
| T4 Failure injection | fresh 03, or after T1 for post-activation faults | one run per fault (§5) | AC-31, AC-34 |
| T5 Reboot | after T2 | `reboot` → smoke | AC-32 |
| T6 Upgrade and rollback | after T5 | install a second pinned patch version (or the same version with `--force`), then `rollback 8.5` | AC-26 (builder→builder), AC-33 |
| T7 Incident regression | disposable restore of 03 | the CWP linker path is already in place (O-03): back up the CWP copy, plant a non-JIT PCRE2 in its place, run smoke and AC-08 | AC-37 |
| T8 Optional | 02-clean-cwp | install without CSF configured | integration branches of AC-29/AC-36 |
| T9 Optional | 01-clean-el9 | `check` must refuse with "CWP not detected" | preflight behaviour |
| T10 Build now, activate later | after T1 | `build` (record the build id, confirm the live tree is unchanged), change a user pool in the CWP UI, start the disposable workers, then `activate <build-id>` with the sampler running | AC-40…AC-45, AC-47, AC-49, AC-50 |
| T11 Interrupted activation | disposable restore after T1 | one run per interruption point (§5), then `recover` twice | AC-46, AC-48 |

The first VPS session (V1) is **T0 only**: it answers the P1 observations before any installation code runs on the VPS.

## 4. Harness design

Directory `tests/integration/` (built in roadmap P09), every script read-only unless its name says otherwise:

| Script | Purpose | Writes |
| --- | --- | --- |
| `capture-state.sh <label>` | `rpm -qa` sorted, `rpm -Va`, `/etc/ld.so.conf*`, `ldconfig -p`, hashes of watched paths (`/usr/local/{lib,lib64,include,bin}`, `/etc/csf`, `/etc/ssh`, `/etc/monit.d`, `/usr/lib/systemd/system/php-fpm*`, `/opt/alt`), `systemctl list-units --failed`, `ss -xlp` PHP sockets, panel PHP `ldd` | `results/<label>/` only |
| `diff-state.sh <a> <b>` | Diff two captures; classify each difference as allowed (architecture §6), harness-installed or **violation** | stdout |
| `sampler.sh start/stop` | Every 5 s: panel HTTPS status, FastCGI ping to `cwpsvc.sock`, test domain HTTP status | `results/<label>/sampler.log` |
| `install-test-tools.sh` (writes) | Installs `fcgi`, `redis`, `memcached`, `aspell-en` after the baseline; records versions | RPMs, `results/` |
| `php-functional.sh <php-binary>` | Runs `php/*.php` checks with the given binary; used for stage and live | stdout |
| `fpm-request.sh <socket> <script>` | One FastCGI request via `cgi-fcgi` | stdout |
| `cwp-checklist.md` | Manual UI steps for AC-21/22/36 with result fields | — |

Results stay on the operator's machine; only redacted summaries are shared or committed.

## 5. Failure-injection matrix (T4)

Injection uses switches that exist only for tests (`CPB_TEST_FAIL_AT=<phase>`) plus real faults where cheap.

| Fault | How | Expected exit | Expected state |
| --- | --- | --- | --- |
| Corrupt cached tarball | Flip one byte in `cache/<sha256>` | 3 | Entry deleted, nothing live changed |
| Wrong pinned checksum | Test profile with wrong sha256 | 3 | No extraction happened |
| Missing package | Test profile lists a non-existent RPM | 2 | Nothing installed beyond dnf's atomic transaction |
| Configure failure | `CPB_TEST_FAIL_AT=configure` | 3 | Live untouched |
| Compile OOM | `--jobs 64` with a memory limit via `systemd-run -p MemoryMax=1G` | 3 | Live untouched; log suggests lower `--jobs` |
| Required extension build failure | `CPB_TEST_FAIL_AT=ext:redis` | 3 | Live untouched |
| Extension load failure | Test profile with a bad `extension` ini line | 3 | Stage verify fails; live untouched |
| Candidate config error | Template with invalid directive | 3 | Candidate deleted; live untouched |
| Post-restart failure | `CPB_TEST_FAIL_AT=live_verify` | 4 | Previous tree restored, service active, version unchanged |
| Kill during activation | `kill -9` between the two renames (test hook pauses there) | n/a | Next run refuses with recovery instructions (exit 10, as in architecture §9 and §13; corrected in P04 from exit 2); documented manual recovery works |
| Concurrent run | Start a second run while the first holds the lock | 6 | No side effects |
| Drain timeout | Disposable worker that ignores its stop signal, short timeout | 4 | Aborted before the service stop; every suspended integration restored |
| Worker restart failure | Break the disposable supervisor program after the swap | 9 | New PHP verified and active; report lists the program and the command to restart it |
| SSH disconnect during activation | Close the session at a test pause point (run under `systemd-run` or `tmux`) | n/a | Journal intact; `recover` completes or rolls back |
| Reboot during activation | `reboot` at a test pause point after the first rename | n/a | Next run exits 10; `recover` restores a verified installation |
| Missing socket after start | Test template without one user pool's socket | 4 | Rolled back; failed candidate kept |
| FPM start failure | `CPB_TEST_FAIL_AT=start` | 4 | Rolled back; failed candidate kept |

### 5.1 Filesystem and storage scenarios (AC-52, P04)

Layouts differ between providers; O-18 describes the test server only. Each scenario is first an L3 fixture (fake `findmnt`, `df`, `stat`, quota and SELinux tools), then, where cheap, a disposable VPS or VM:

| Scenario | Setup | Expected |
| --- | --- | --- |
| Single-root XFS | the O-18 layout | passes; one filesystem, need counted once |
| ext4 | ext4 root | passes; no assumption about the type |
| Separate `/var` and `/opt` | two filesystems | needs computed per filesystem; candidate on the `/opt` filesystem |
| `noexec /tmp` | `/tmp` mounted `noexec` | passes; the workspace does not use `/tmp` |
| `noexec` workspace | workspace filesystem `noexec` | fails with a diagnostic naming the option to choose another workspace |
| Read-only mount | `/opt` or the workspace read-only | fails before any change |
| Insufficient storage | free space below the computed need | fails with the need and the shortfall per filesystem |
| Inode exhaustion | free inodes below the need | fails with the inode shortfall |
| Quota restrictions | root quota below the need | fails naming the quota |
| Separate activation mount | `/opt/alt/php-fpm85` on its own filesystem | candidate and previous trees created on that filesystem; activation by rename only |
| Configured alternative workspace | workspace on another filesystem | accepted after the same checks |

None of the scenarios remounts filesystems, changes quotas or SELinux, and none writes a probe file: write and execute capability is reported as `VERIFIED`, `DENIED` or `UNVERIFIED` from evidence (P04-D2). P04 covers every row in L3 (`tests/unit/check-fs.bats`), plus workspace path safety (group-writable or foreign-owned components, symbolic links a non-root user controls, a missing workspace below a world-writable directory, package-owned paths, overlap with the target or the state directory), immutable attributes, `fapolicyd`, SELinux Enforcing, unprivileged runs, a missing `findmnt` and malformed `df` output.

### 5.2 Panel discovery and environment drift (AC-53, AC-54)

L3 fixtures first; the VPS variants run on disposable restores only.

| Scenario | Setup | Expected |
| --- | --- | --- |
| Panel prefix renamed | fixture: `php71` becomes `php83` | panel found through systemd and `/proc`; no prefix assumed |
| Arbitrary new panel prefix | fixture: panel binary elsewhere | same |
| Panel PHP patch upgrade | fixture: the binary reports a newer patch | drift classified, panel protections revalidated |
| Changed PCRE2 library | fixture: different hash and inode of the CWP `libpcre2-8` between build and activate | candidate resolution re-checked; block if it cannot be revalidated |
| Updated OpenSSL runtime | fixture: newer `openssl-libs` | affected checks re-run |
| Changed systemd unit | fixture: drop-in added to a panel or the application unit | kill and recovery settings re-read; block on an incompatible application unit |
| CWP update during the build | disposable VPS: run the CWP updater while `build` runs | the build completes or fails cleanly; activation sees the drift |
| CWP update during activation | disposable VPS: start the CWP updater at a test pause point | activation stops before the swap with exit 10, or completes with the panel untouched; never restores stale panel files |
| PID change only | fixture: panel restarted, nothing else changed | harmless |

P04 implements the discovery part in L3 (`tests/unit/check-cwp.bats`, `tests/unit/check-fingerprint.bats`): panel services through systemd and `/proc` with renamed and arbitrary prefixes, two services sharing one executable, hidden `/proc` entries, unreadable links and untrusted binaries, deleted mappings, and the fingerprint elements of architecture §17 (PID changes are volatile and leave the fingerprint unchanged). The comparison and classification between build and activation are P11A.

### 5.3 Monit (AC-36, P11B and P11C)

L3 fixtures with fake `monit`, `systemctl` and configuration trees; the V1 baseline also runs on a disposable restore of snapshot 03. Monit is never installed by the harness.

| Scenario | Setup | Expected |
| --- | --- | --- |
| **V1 baseline** (O-12) | Monit installed and running; `monit summary` lists exactly one System entry; no application check | nothing registered, no Monit file changed, no reload; summary identical before and after |
| Monit absent | no package, no daemon | no Monit step; Monit still absent afterwards |
| Installed but stopped | package present, daemon inactive | daemon not started; no check registered; reported |
| Running, target unmonitored | a target check exists but is unmonitored | stays unmonitored; not touched |
| Target actively monitored | a monitored target check | only that check unmonitored, confirmed before the FPM stop; restored afterwards; other checks stay monitored |
| Suspension failure | `monit unmonitor` fails or `monit status` still reports monitored | activation aborts before the stop; everything resumed; exit 4 |
| Restoration failure | `monit monitor` fails after a successful swap | PHP stays verified; exit 9 with the exact command to run |
| Concurrent vendor template change | the CWP template or an active file changes between discovery and restore | change detected by hash; nothing overwritten; reported |
| Customized operator configuration | an operator-edited target check | byte-identical afterwards, also with `--enable-monit` (reported, not replaced) |
| Interrupted activation with monitoring suspended | crash after `unmonitor` | `recover` restores the recorded monitoring state from the journal |
| AI-Robot intervention during activation | a fake AI-Robot unit starts during the window | reported as an anomaly; not suppressed; activation verifies the final state |
| Stale recovery command | a check's start program points at a missing legacy panel prefix | diagnosed and reported; never rewritten |
| `--enable-monit` on a new installation | Monit running, no target check | one builder-owned check, `monit -t` passes before one reload; rollback removes it |

### 5.4 CSF process ignore list (AC-29, P11C)

| Scenario | Setup | Expected |
| --- | --- | --- |
| **V1 baseline** (O-21) | the panel php-fpm executable listed twice, no application entry | file byte-identical; duplicate reported, not removed; no CSF or LFD reload |
| Opt-in on a clean file | `--enable-csf-pignore` | the target's FPM executable added once; one reload |
| Opt-in repeated | second run with the entry present | no change, no reload |
| Rollback after opt-in | failure injected after the edit | only the builder's entry removed; operator entries and duplicates kept |

### 5.5 Target installation state and migration (AC-57, AC-58, AC-59)

Independent L3 fixture trees, one per state; VPS variants on disposable clones.

| Scenario | Setup | Expected |
| --- | --- | --- |
| **V1 fresh baseline** (O-22) | `/opt/alt` absent; a global PHP 8.3 in the `/usr/local` bin directory (`php`, `php-cgi`, `phpdbg`, `lsphp`, `phpize`, `php-config`) with `/usr/bin/php` linking to it; its configuration under `/usr/local/php` (`php.ini`, `php.d`, `php.d.prebuild`) without a `bin` directory; panel PHP and CWP configuration present | `FRESH_INSTALL` for the target; the global PHP is discovered as an unrelated installation and left untouched; extensions never use the global `phpize`; pre-existing files byte-identical |
| Configuration only | target configuration files without binaries or unit | `CONFIG_ONLY`; configuration preserved |
| Interrupted install | candidate present, live tree absent, journal open | `PARTIAL_INSTALL`; `recover` required |
| Inconsistent | unit present, binaries absent; or a manifest whose hashes do not match | `INCONSISTENT`; exit 10 |
| Failed first installation | failure injected at each activation step | original absence restored; pre-existing files untouched |
| Upgrade of a builder installation | valid manifest | `EXISTING_MANAGED_BUILD`; normal upgrade |
| Migration from a vendor-precompiled PHP | a CWP CDN-installed php-fpm85 (disposable VPS) | `EXISTING_CWP_BUILD`; pools and `php.ini` preserved; no inherited extension binary reused; module inventories match the plan |
| Migration from a locally compiled CWP PHP | a CWP selector build with Redis selected | same; the Redis server installed by CWP is left as is |
| Custom build without traces | neither CWP traces nor a manifest | `EXISTING_CUSTOM_BUILD`; ownership not claimed |
| Duplicate module loading | an inherited INI loads a built-in extension | rejected with the file named |
| Startup warning | an inherited INI references a missing `.so` | validation fails |

### 5.6 Linkage and protected vendor packages (AC-14, AC-60, AC-61)

| Scenario | Setup | Expected |
| --- | --- | --- |
| **V1 mixed OpenSSL structure** (O-23) | `tests/fixtures/elf/bad/cwp-global-php`: OpenSSL 1.1 through an RPATH into `/usr/local/opensslso`, OpenSSL 3 through `libcurl` and `libc-client`, legacy `libpcre` | the P06 checker rejects it with each reason |
| Accepted shape | `tests/fixtures/elf/good` | accepted |
| Inherited pkg-config path | caller exports `PKG_CONFIG_PATH` into the private OpenSSL tree | not passed to `configure`; the build links OpenSSL 3 |
| Unapproved RUNPATH | a fixture extension with a RUNPATH | rejected |
| Vendor binaries untouched | after an install on the test server | CWP global PHP, `lsphp` and the panel PHP binaries byte-identical; no RPATH or symlink changed |
| Pre-existing modified RPM-owned file | fake `rpm -V` reports a `cwp-php-libs` file as modified before the run | reported as pre-existing; the run passes if nothing else changed |
| Concurrent vendor RPM update during the build | fake `cwp-php-libs` version changes between `build` start and end | the artifact fingerprint records it; `activate` revalidates |
| Concurrent vendor RPM update before activation | version or file hashes differ from the build fingerprint | drift: linkage revalidated, or exit 10 |

### 5.7 Four-phase dependency provenance (AC-62, P04-P06, P11A)

| Scenario | Setup | Expected |
| --- | --- | --- |
| **Synthetic contaminated** (O-25) | `tests/fixtures/deps/contaminated`: pkg-config B, header A from `/usr/local/include`, link B from `/usr/lib64`, runtime C from the `/usr/local` library directory, one SONAME, build and run succeed | candidate violation naming each disagreeing phase |
| Clean control | `tests/fixtures/deps/clean`: all phases B from the distribution; a shadow copy exists only on the host | host warning only |
| Missing provenance | a phase cannot be recorded (no owner, unreadable `.pc`) | fail closed |
| Prefix trap | header under `/usr/local/include`, expected `/usr/include` | violation (exact canonical directory, not prefix) |
| Transitive system PCRE2 | `libselinux` pulls in the distribution `libpcre2-8` | reported with its provider; not a violation; PHP's PCRE2 still proven bundled |
| Contaminated disposable host | L5: a disposable VPS with a planted `/usr/local/include/pcre2.h` and a newer `/usr/local` `libpcre2-8` | the build either selects the approved inputs and passes every phase, or stops with the violation; host files untouched |
| Activation recheck | dependency evidence recorded at build time differs before activation | drift (AC-54): revalidate or exit 10 |

### 5.8 PCRE2 contamination and recovery matrix (AC-63, AC-64)

Permanent regression scenarios from F-20. Synthetic fixtures and isolated temporary build environments are used wherever possible; contamination is never reproduced by changing the host-wide library configuration of a production server. Every scenario must give its verdict even when the probe compiles, links and exits 0.

| | Scenario | Fixture or environment | Expected | First milestone |
| --- | --- | --- | --- | --- |
| A | Clean distribution environment | L4 AlmaLinux 9 container, no CWP | all phases agree; pass (positive control) | P05, P06 |
| B | Clean CWP with vendor PCRE2 exposed by the global linker configuration | V1 snapshot 03 (`rpm -V` clean) | candidate passes; the vendor copy reported as an unrelated vendor dependency | P04, P06 |
| C | Source-installed header shadowing the distribution header | synthetic tree in a temporary build root | the header phase disagrees; violation | P05 |
| D | Metadata B, header A, link B, runtime C | `tests/fixtures/deps/contaminated` | violation naming every phase | P04 (model), P05–P06 |
| E | One SONAME across several compatible builds | `contaminated`, `clean` | decided by canonical path and version, never by SONAME | P06 |
| F | Compilation succeeds with an unexpected header | synthetic | violation despite success | P05 |
| G | Linking succeeds with an unintended provider | synthetic link trace | violation despite success | P05 |
| H | Execution succeeds with an unexpected runtime library | synthetic loader trace | violation despite success | P06 |
| I | PCRE2 without the required JIT | `tests/fixtures/deps/no-jit` | violation | P06 |
| J | Pre-existing modified RPM-owned symlinks | `tests/fixtures/deps/rpm-verify` | reported as pre-existing; not attributed to the run; never repaired | P04, P11A |
| K | Vendor library update between build and activation | fixture fingerprints | drift; revalidate or exit 10 | P11A |
| L | Vendor library update during the build | fixture `rpm` that changes mid-run | build fingerprint inconsistent; the artifact is not accepted without revalidation | P05, P11A |
| M | Pre-existing broken PHP installation | fixture PHP that fails `-v` | classified (`INCONSISTENT` or broken `EXISTING_*`); never promoted to last known good | P04, P11A |
| N | Failed activation with a last known-good installation | L3 fake prefix | rollback to the last known-good build, verified | P11A |
| O | Failed activation without a last known-good installation | L3 fake prefix, first installation | original absence restored; explicit incomplete-recovery report, never a success claim | P11A |
| P | Legitimate transitive system PCRE2, PHP using bundled PCRE2 | `tests/fixtures/deps/transitive` | reported with its provider; pass | P06 |
| Q | Unrelated Apache or FPM configuration failure | `tests/fixtures/deps/misclassification` | not classified as a PCRE2 failure | P06, P11A |

P12 runs the complete matrix, verifies that a clean host is preserved, and checks that each failure diagnostic is reproducible.

### 5.9 Build input integrity, AVIF (AC-66)

Permanent synthetic scenarios from F-21; they reuse the four-phase model of §5.7.

| Scenario | Fixture | Expected | First milestone |
| --- | --- | --- | --- |
| Installed RPM version B, headers and metadata version A | `tests/fixtures/deps/avif/libavif.evidence` | violation; input rejected or an isolated alternative used | P04 (detect), P05 (enforce) |
| Modified RPM-owned metadata | `tests/fixtures/deps/avif/rpm-verify.before` | reported as pre-existing; identical after the run | P04 |
| Development symlink redirected to an older ABI | `libavif.evidence` (`link.devsymlink.abi`) | violation | P05 |
| Original runtime library intact | `libavif.evidence` (`runtime.rpm.verify=clean`) | the intact runtime does not excuse the contaminated development inputs | P05, P06 |
| Several binaries with one SONAME | `tests/fixtures/deps/avif/providers.evidence` | told apart by owner and digest; an unowned copy is never a candidate input | P05, P06 |

### 5.10 SELinux enabled (AC-49, AC-67), future sessions

The test server runs with SELinux disabled (O-15). Before Enforcing compatibility is claimed, disposable sessions run the full install, activation and rollback with SELinux **permissive** (all AVC denials collected and reviewed) and then **enforcing**: the target's contexts match the policy after each step, the FPM sockets are reachable by the web server, no policy, boolean or mode is changed by the builder, and `check` reports the mode correctly in each case.

## 6. Order of first VPS sessions

| Session | Restore | Purpose | Prerequisite prompt |
| --- | --- | --- | --- |
| V1 | 03 | T0 baseline answers (done: O-01, O-03, O-04, O-06, O-07, O-12, O-18, O-19, O-20, O-10, O-15, O-21, O-22, O-23, O-24; none outstanding) | none |
| V2 | 03 | `plan` and `check` only (read-only phases) | P04 |
| V3 | 03 | `build` only: staging + stage tests, no activation | P08 |
| V4 | 03 | T1 full install | P11A |
| V5 | 03 | T2, T5, T6 | P11A |
| V6 | 03 + legacy | T3 | P11C |
| V6a | 03 after T1 | T10 build now, activate later, with disposable workers | P11B |
| V6b | disposable 03 after T1 | T11 interrupted activation and recovery | P11A |
| V7 | 03 | T4 matrix | P12 |
| V8 | disposable 03 | T7 | P12 |

## 7. Exit criteria for milestone 1

All required criteria in [acceptance-criteria.md](acceptance-criteria.md) pass in sessions V4–V8, V6a and V6b with stored evidence, every `diff-state.sh` run reports zero violations, and Q-01 (memcache) has a recorded outcome. This does not by itself establish production readiness; the production rollout plan is a later milestone.

## 8. Local native validation evidence

Native validation runs on a clean AlmaLinux 9.9 VM under unprivileged accounts. It validates the local gates and read-only commands; it is not a VPS session, does not replace V2 and proves nothing about compilation, runtime linkage or production activation.

### 8.1 P03 (profiles and plan)

Run by the operator in two separate accounts, each from its own clean clone with the pinned tools:

| Account | Gates | Tests | Skipped | Time |
| --- | --- | --- | --- | --- |
| Claude builder account | 5 of 5 passed | 363 passed | 1 (root-only) | 56.610 s |
| Codex account | 5 of 5 passed | 363 passed | 1 (root-only) | 53.599 s |

- Test 338 needed the `hu_HU.utf8` locale; it passed in both environments after the operator installed `glibc-langpack-hu`.
- The root-only test 21 (`--profile-dir` is refused at effective UID 0 even with `CPB_TEST_ALLOW_PROFILE_DIR=1`) passed separately under `unshare --user --map-root-user`. Together, the normal runs and the namespace run cover all 364 distinct cases; this was not a single run of 364 tests, and the namespace run does not prove anything about privileged operations.
- `./build.sh plan 8.5.14` was byte-identical under `LC_ALL=C` and `hu_HU.utf8` in both accounts: SHA-256 `1941d93036b042fffb5d3940fb68ea63c3970cb9ed22263afe7c6ed953a8f225`. Neither working tree was modified.
- The concern about Bash 5.1 is closed for the P03 scope. PHP compilation, runtime linkage and production activation remain unverified.
- Tooling observations: one transient DNS failure for github.com during `fetch-tools.sh`, then success; Git printed `warning: refs/tags/<tag> <object> is not a commit!` for the three Bats repositories. The warning is cosmetic: the three tags are annotated, `git clone --branch <tag>` names the tag object, and the checked-out `HEAD` is the peeled commit that `tools.lock` pins and `fetch-tools.sh` verifies. A later change may fetch by commit to silence it.

### 8.2 Supplementary user-namespace stage (proposed)

Tests that need an effective UID of 0 (refusal of `--profile-dir` and `--test-root` for root) are skipped in the normal unprivileged run. They can be run unprivileged in a user namespace, where they assert refusals only:

```bash
unshare --user --map-root-user .tools/bin/bats -f 'refused for root' \
    tests/unit/cli.bats tests/unit/check-cli.bats tests/unit/host.bats
```

The rest of the suite must not run there: fixture tests need a real non-root user, because `--test-root` and `--profile-dir` are refused for UID 0, also inside a namespace. A user namespace is never evidence of host root: `check` reports root inside a user namespace as such, and no production operation accepts it. A future optional stage of `tests/run.sh` may run these cases automatically when user namespaces are available.

### 8.3 P04 (`check`), unprivileged, on the clean VM

AlmaLinux 9.9 x86_64 without CWP, SELinux Enforcing, run as an unprivileged user (no `sudo`). Host-specific identifiers are left out.

| Command | Expected | Observed |
| --- | --- | --- |
| `./build.sh check 8.5.14` | exit 2 after full discovery; nothing created | exit 2 in about 1 s; stderr empty; `/var/lib/cwp-php-builder`, `/opt/alt` and any workspace still absent |
| `./build.sh --workspace /srv/cpb-work check 8.5.14` | exit 2; workspace inspected at its nearest existing parent, not created | exit 2; `/srv` inspected (XFS, SELinux type `var_t` expected and present); `/srv/cpb-work` not created |
| `./build.sh --workspace relative check 8.5.14` | usage error | exit 1 |
| `./build.sh check 8.5.99` | not resolvable | exit 7 |
| `./build.sh check 8.5` | malformed version | exit 1 |

Findings of the first command, as expected for this host:

- lock `UNVERIFIED` (state directory absent; exclusive execution not established); privileges `FAIL [unprivileged]`;
- OS, architecture and memory `PASS`; SELinux mode read from the host (Enforcing, no compatibility claimed);
- the seven plan blockers of the real profiles (`package:uw-imap-devel`, D-1, and six missing extension source pins) `FAIL`;
- repositories: BaseOS and AppStream enabled; CRB configured but disabled and EPEL not configured, `FAIL` with the operator command (the builder never enables repositories);
- packages: only `pkgconf-pkg-config`, `tar` and `xz` installed and verified clean; the other selected packages `UNVERIFIED` because availability needs root and the dnf cache; `uw-imap-devel` `FAIL` (no approved source);
- integrity `PENDING` for packages not yet installed; dependency discovery: no C compiler installed (compiler phase `UNVERIFIED`), linker search order read from binutils `ld`, no directory added by the global linker configuration;
- filesystems: one XFS root filesystem for every location, capacity `PASS`, write and execute `UNVERIFIED (unprivileged)`;
- CWP: no panel FPM service (`WARN`), `cwpsvc` unknown to NSS (`FAIL`), Monit, CSF and a global PHP absent (`INFO`); target `FRESH_INSTALL`.

Changes after the P04-A corrections (same VM, unprivileged, exit 2): the absent lock is `FAIL lock.operation [absent]` (a successful preflight needs the held lock); every missing package is `UNVERIFIED [insufficient]`, "availability unverified" (never confirmed unavailable), as required evidence because `check` never runs dnf (operator decision P04-A; on a clean installation `check` cannot pass until Q-15 is decided or the packages are installed); the summary counts `34 unverified (29 required)`.

Still to be observed by the operator (read-only, as root): `./build.sh check 8.5.14` on this VM and in session V2 on a restore of snapshot 03, where the CWP panel services, `cwpsvc`, CSF and the vendor packages exist. `check` runs no dnf, no PHP and no other discovered program, and `rpm -V` only with `--noscript` (architecture §2.1, P04-D5). Whether reading the RPM database as root leaves every database file untouched is still to be confirmed natively.

