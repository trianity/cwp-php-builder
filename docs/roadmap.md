# Roadmap: standalone CWP-compatible PHP-FPM builder

Each step is one development prompt: small, independently testable, and started test-first (write the failing tests, then the code). The roadmap is dependency-ordered; a prompt may start only when its prerequisites are merged.

Background: [repository-audit.md](architecture/repository-audit.md) · [dependency-map.md](architecture/dependency-map.md) · [cwp-compatibility.md](architecture/cwp-compatibility.md) · [standalone-builder.md](architecture/standalone-builder.md) · [acceptance-criteria.md](testing/acceptance-criteria.md) · [el9-integration.md](testing/el9-integration.md)

```mermaid
flowchart LR
    P01[P01 Audit and design] --> P02[P02 Test tooling and policy checks]
    P02 --> P03[P03 Profiles and plan]
    P03 --> P04[P04 Preflight, lock, logging]
    P04 --> P05[P05 Fetch, configure, compile]
    P05 --> P06[P06 Stage install and stage tests]
    P06 --> P07[P07 Extension framework + APCu]
    P07 --> P08[P08 Required extensions]
    P04 --> P09[P09 Integration harness]
    P08 --> P10[P10 Render, candidate, artifact]
    P10 --> P11A[P11A Journal, activate, rollback, recover]
    P09 --> P11A
    P11A --> P11B[P11B Application process coordination]
    P11A --> P11C[P11C Integrations and VPS activation sessions]
    P11B --> P11C
    P11C --> P12[P12 Failure injection, regression, release]
    V1([V1 baseline observations]) -.-> P03
```

| Prompt | Scope | Tests written first | Done when | VPS session |
| --- | --- | --- | --- | --- |
| **P01** | Audit, dependency map, CWP contract, architecture, acceptance criteria (this PR) | — | Docs reviewed and merged | V1 can start (read-only commands, cwp-compatibility §6) |
| **P02** | `tests/run.sh`; pinned ShellCheck, shfmt, Bats-core with helpers; L1 policy checks (forbidden patterns, no reference to CWP conf/hook trees, no `ldconfig`, HTTPS only); optional `workflow_dispatch`-only GitHub workflow running L1–L2; contributor notes | Policy tests that fail on a planted bad sample file | `tests/run.sh` green locally; ShellCheck baseline report for the legacy scripts stored as information only (legacy scripts are excluded from the gate) | — |
| **P03** | Profile format and loader; `support-matrix` with `el9 8.5` only; `profiles/os/el9.sh` (package list updated with V1 results); `profiles/php/8.5.sh` (reviewed configure options, dependency-map §3); `8.5.versions` with the 8.5.14 sha256; `build.sh plan` | Bats: valid/invalid profiles, unsupported pair rejected, unknown version rejected, deterministic plan output (golden file) | `./build.sh plan 8.5.14` prints the full plan unprivileged | — |
| **P04** | `check`: SELinux mode detection (AC-67), `rpm -V` of selected build inputs with pre-existing differences recorded (AC-66), capture of the pre-operation state (AC-64) and protected vendor state (rpm -V, hashes), host contamination discovery and classification (F-20, D-PCRE-05), available dependency providers, four-phase dependency discovery and diagnostics (compiler and linker built-in search paths, shadowing copies as host warnings; AC-62), target installation state from evidence (seven classes, architecture §21; missing paths inspected at the nearest existing parent; AC-57), Monit and CSF state discovery without changes (§19, §20), inherited INI and module inventory inspection (§22), OS/arch/root detection, repos enabled, package state per selected package (installed and compatible, installed but incompatible, missing but available, missing and unavailable, conflicting; idempotent, no reinstall), filesystem inspection per write location (mount identity, type, space, inodes, read-only, `noexec`, effective write/exec, quotas, SELinux) with provisional peak storage per filesystem and a configurable workspace (the full capacity model, architecture §26 and AC-69, is P04-C), RAM, `cwpsvc`, leftover candidate and unfinished journal detection; runtime discovery of the CWP panel FPM services (systemd, `/proc`, version from the build's `php-config`, maps; passive, P04-A) and the environment fingerprint; `cwpsvc` resolved through NSS; flock; log format; exit codes | L3 fixtures: fake `os-release`, `rpm`, `/etc/yum.repos.d` configuration, `getent`, `findmnt`, `df`, `stat`, `systemctl show`, `/proc` trees, quota and SELinux tools (dnf fixtures only as side-effect sentinels: `check` never runs dnf, P04-D5); every package state reachable without repository metadata (the confirmed availability states wait for Q-15) and every scenario of el9-integration §5.1 and §5.2 (discovery part); lock contention; log line format | `check` returns the documented codes for every fixture; AC-51, AC-52, AC-53, AC-55 in L3 | V2: `plan` + `check` on fresh 03 |
| **P05** | `fetch` with content-addressed cache and sha256; safe extraction; clean-env `configure` + `make` (isolation mechanism decided, D-11 and D-PCRE-03, with an isolated EL9 build root such as Mock among the candidates; contaminated build inputs rejected or replaced by verified isolated alternatives, AC-66; configure decisions verified; dependency evidence recorded in the build manifest; enforced header and link-input selection with explicit validated search paths or an isolated build root, evaluated here; no inherited `PKG_CONFIG_PATH`, `PKG_CONFIG_LIBDIR` or compiler and linker flags; AC-60) with job formula; `configure --help` validation of every option for 8.5.14; decide `--with-fpm-systemd` | Bats: checksum mismatch, path-traversal archive rejected, job formula table, configure line assembly; L4 container build | PHP compiles in an AlmaLinux 9 container from the profile with no manual steps | — |
| **P06** | `make install INSTALL_ROOT=`; stage tests: version, NTS, CLI clean start, PCRE JIT, no `NEEDED libpcre2`, OpenSSL 3 runtime, `ldd` ownership, PCRE2 proven bundled with JIT used (AC-08, D-PCRE-01), candidates with inconsistent dependencies rejected, matrix scenarios of el9-integration §5.8 assigned to P06; runtime phase of AC-62 and the provenance checker tested against `tests/fixtures/deps`, ELF linkage checker (`DT_NEEDED`, RPATH, RUNPATH, transitive closure, OpenSSL 3 only, cURL SSL backend; AC-60) tested against `tests/fixtures/elf`, protected vendor package inventory (AC-61), built-in OPcache, PostgreSQL extensions and libpq linkage (D-9); PCRE2 symbol-export inspection (D-4) | Functional PHP scripts for AC-04/05/07/08/19/38/39 run against the staged binary in L4, AC-38 with a disposable PostgreSQL in the container | Stage tests pass in the container | — |
| **P07** | Relocated `phpize`/`php-config` toolchain, always the staged target's by absolute path (O-22, AC-59); four-phase dependency checks for each extension (AC-62, AC-65); generic extension build with pinned source, sha256, load test before install; first extension: APCu | Bats with fixture `phpize`/`php-config`; L4: APCu builds and AC-17 CLI part passes | APCu built against the staged PHP in the container | — |
| **P08** | Extension profiles: imap (pinned fork + sha256), redis 6.3.0, imagick, memcache (Q-01 decided by the build result), pspell; sodium/argon2 and OPcache config; functional tests for AC-10…AC-13, AC-16, AC-18, AC-24, AC-25, AC-27, AC-28, AC-38 (live part) | Functional scripts first, each failing on a PHP without the extension | All required extensions pass stage tests in L4 | V3: `build` only on fresh 03 (no activation) |
| **P09** | Integration harness: `capture-state.sh`, `diff-state.sh` with allowed-change list, `sampler.sh`, `install-test-tools.sh`, `php-functional.sh`, `fpm-request.sh`, CWP checklist | Bats for the diff classifier with fixture captures (allowed, harness, violation) | Harness runs read-only on a fixture tree; reviewed by the operator | — |
| **P10** | `render.sh`: templates (php-fpm.conf, users.conf, CWP-gen `cwpsvc.conf`, unit + drop-in, Monit), managed-file headers, `php.ini` and `php.d` merge policy; candidate assembly on the target filesystem with preserved state; isolated temporary FPM instance with FastCGI checks; build artifact manifest and build id (architecture §14) | L3: merge policy matrix on sample configs, template golden files, preserved `users/`, manifest and build-id determinism | `build` ends with a validated candidate and a build id; AC-40 (build side), AC-42 in L3 and L4 | — |
| **P11A** | `activate <build-id>`: LAST_KNOWN_GOOD semantics distinct from the pre-operation state (architecture §13.4, AC-64), live process mappings, vendor package integrity, critical linkage and provenance checks repeated before and after activation (AC-60, AC-62), first installation without a previous tree and its rollback to the original absence (AC-58), lock, journal, inventory and recheck (AC-43), stop, directory swap, permissions and SELinux contexts, start, live verify, automatic rollback, `rollback`, `recover`, `status`; retention; exit codes 4, 5, 9, 10; operation report; graceful application FPM stop (architecture §16); environment drift comparison and revalidation (architecture §17); panel protection checks (AC-20) | L3: journal state machine, every recovery decision of architecture §13.2 on a fake prefix with fake `systemctl`, idempotent `recover`, refusal of version strings and tampered builds | AC-40, AC-43, AC-46…AC-50, AC-54, AC-56 green in L3 | V4 (T1), V5 (T2, T5, T6), V6b (T11) |
| **P11B** | Application process coordination (architecture §12): configuration format, adapters for supervisor, systemd services and timers, Laravel queue, Horizon and scheduler, Symfony Messenger, Mautic consumers, cron wrapper, Monit (suspend only a monitored target check, confirm, restore the recorded state, journal it; AC-36); unknown-process policy | L3 per adapter with fake tools: state preserved, no replacement start, bounded drain, abort restores, no duplicate scheduled run, `crond` untouched | AC-44, AC-45 green in L3 | V6a (T10) |
| **P11C** | `integrate.sh`: preserve CSF and Monit by default; `--enable-csf-pignore` and `--enable-monit` opt-ins (architecture §19, §20; AC-29, AC-36) with `monit -t` before any reload; migration from vendor-precompiled and locally compiled CWP PHP (el9-integration §5.5); takeover of CWP-built installations | L3: integration edits idempotent | L3 green; VPS sessions pass | V6 (T3) |
| **P12** | Test-only fault switches; failure-injection matrix; the complete PCRE2 contamination and recovery matrix A–Q (AC-63) with clean-host preservation and reproducible diagnostics; incident regression AC-37; operator runbook; release tag | L7 matrix scripted; AC-37 script | All required acceptance criteria pass with evidence; milestone report | V7 (T4), V8 (T7) |

## Progress

| Prompt | State |
| --- | --- |
| P01 | Merged (PR #1) |
| P02 | Merged (PR #2) |
| P03 | Merged (PR #3): profile contract and strict parser, support matrix, 8.5.14 manifest with provenance, operator requirements contract, EL9 and PHP 8.5 profiles with V1 evidence (O-01, O-03, O-04, O-06, O-07, O-12, O-18, O-19, O-20, O-21, O-22, O-23, O-24, O-25, O-26, O-10, O-05, O-15, F-20 consolidated, F-21, D-1 provenance), PostgreSQL required and Redis/Valkey separation (Prompt 03A and operator decisions), `build.sh plan` with a reviewed golden file. Lifecycle, coordination, recovery, package-state and filesystem preflight documented only |. Native validation evidence: [el9-integration.md §8.1](testing/el9-integration.md#81-p03-profiles-and-plan) |
| P04 | Draft PR: read-only `check` with lock, log and exit-code precedence (P04-D1 to P04-D4, [standalone-builder.md §2.1](architecture/standalone-builder.md#21-check-p04)); platform, privileges, repositories, package states, build input integrity and protected vendor state, four-phase dependency discovery, filesystems and storage per write location, CWP panel services, `cwpsvc`, Monit, CSF and inherited PHP inventory, target installation state and recovery evidence, environment fingerprint elements; L3 fixtures only. Compilation, linkage and activation remain P05 onwards |

## Review of P11 (Prompt 03A)

The original P11 combined activation, rollback, integrations and three VPS sessions. With the approved lifecycle (journal, crash recovery, application coordination, build ids) it is too large to test independently, so it is split:

- **P11A** owns the state machine and everything that changes the live tree. It is fully testable in L3 on a fake prefix with fake `systemctl`.
- **P11B** owns application process coordination. Each integration is an adapter with its own L3 tests against fake tools, and none needs P11A's swap code to be tested.
- Any of these milestones is split further when that keeps its increments small and independently testable.
- **P11C** owns CSF and Monit integration (preservation by default, explicit opt-in registration) and the VPS sessions that need both.

## Later milestones (not scheduled)

- Production rollout procedure for the 16 servers (canary order, takeover of CWP-built installations, communication with CWP updates).
- PHP 8.4 profile on EL9 (only if needed); PHP 8.6 and EL10 profiles, each gated by its own integration run.
- Global PHP CLI/CGI and LiteSpeed LSAPI build profiles (architecture §24), sharing dependency resolution, source verification, compiler isolation and ELF verification with the PHP-FPM profile.
- Optional extension profiles (class F) on request.

## Recommended scope of Prompt 02

P02 only: test tooling and policy checks. It needs no server, establishes the TDD loop every later prompt depends on, and turns the most important audit findings (F-01, F-03, F-10, F-11) into automated guards before any builder code exists. In parallel, the operator can run the V1 observations one at a time, starting with O-03.
