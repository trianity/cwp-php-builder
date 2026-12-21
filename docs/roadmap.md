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
    P08 --> P10[P10 Render and candidate]
    P09 --> P11
    P10 --> P11[P11 Activate, rollback, integrate]
    P11 --> P12[P12 Failure injection, regression, release]
    V1([V1 baseline observations]) -.-> P03
```

| Prompt | Scope | Tests written first | Done when | VPS session |
| --- | --- | --- | --- | --- |
| **P01** | Audit, dependency map, CWP contract, architecture, acceptance criteria (this PR) | — | Docs reviewed and merged | V1 can start (read-only commands, cwp-compatibility §6) |
| **P02** | `tests/run.sh`; pinned ShellCheck, shfmt, Bats-core with helpers; L1 policy checks (forbidden patterns, no reference to CWP conf/hook trees, no `ldconfig`, HTTPS only); optional `workflow_dispatch`-only GitHub workflow running L1–L2; contributor notes | Policy tests that fail on a planted bad sample file | `tests/run.sh` green locally; ShellCheck baseline report for the legacy scripts stored as information only (legacy scripts are excluded from the gate) | — |
| **P03** | Profile format and loader; `support-matrix` with `el9 8.5` only; `profiles/os/el9.sh` (package list updated with V1 results); `profiles/php/8.5.sh` (reviewed configure options, dependency-map §3); `8.5.versions` with the 8.5.14 sha256; `build.sh plan` | Bats: valid/invalid profiles, unsupported pair rejected, unknown version rejected, deterministic plan output (golden file) | `./build.sh plan 8.5.14` prints the full plan unprivileged | — |
| **P04** | `check`: OS/arch/root detection, repos enabled, packages present/missing, disk/RAM, `cwpsvc`, leftover candidate detection; flock; log format; exit codes | L3 fixtures: fake `os-release`, `rpm`, `dnf repolist`, `getent`, `findmnt`; lock contention; log line format | `check` returns the documented codes for every fixture | V2: `plan` + `check` on fresh 03 |
| **P05** | `fetch` with content-addressed cache and sha256; safe extraction; clean-env `configure` + `make` with job formula; `configure --help` validation of every option for 8.5.14; decide `--with-fpm-systemd` | Bats: checksum mismatch, path-traversal archive rejected, job formula table, configure line assembly; L4 container build | PHP compiles in an AlmaLinux 9 container from the profile with no manual steps | — |
| **P06** | `make install INSTALL_ROOT=`; stage tests: version, NTS, CLI clean start, PCRE JIT, no `NEEDED libpcre2`, OpenSSL 3 runtime, `ldd` ownership, built-in OPcache; PCRE2 symbol-export inspection (D-4) | Functional PHP scripts for AC-04/05/07/08/19 run against the staged binary in L4 | Stage tests pass in the container | — |
| **P07** | Relocated `phpize`/`php-config` toolchain; generic extension build with pinned source, sha256, load test before install; first extension: APCu | Bats with fixture `phpize`/`php-config`; L4: APCu builds and AC-17 CLI part passes | APCu built against the staged PHP in the container | — |
| **P08** | Extension profiles: imap (pinned fork + sha256), redis 6.3.0, imagick, memcache (Q-01 decided by the build result), pspell; sodium/argon2 and OPcache config; functional tests for AC-10…AC-13, AC-16, AC-18, AC-24, AC-25, AC-27, AC-28 | Functional scripts first, each failing on a PHP without the extension | All required extensions pass stage tests in L4 | V3: `build` only on fresh 03 (no activation) |
| **P09** | Integration harness: `capture-state.sh`, `diff-state.sh` with allowed-change list, `sampler.sh`, `install-test-tools.sh`, `php-functional.sh`, `fpm-request.sh`, CWP checklist | Bats for the diff classifier with fixture captures (allowed, harness, violation) | Harness runs read-only on a fixture tree; reviewed by the operator | — |
| **P10** | `render.sh`: templates (php-fpm.conf, users.conf, CWP-gen `cwpsvc.conf`, unit + drop-in, Monit), managed-file headers, `php.ini` and `php.d` merge policy; candidate assembly with preserved state; `candidate_test` | L3: merge policy matrix on sample configs, template golden files, preserved `users/` | Candidate tree assembled and validated in L3 and L4 | — |
| **P11** | `activate.sh`: backup, directory swap, restart, live verify, automatic rollback, `rollback` command; manifest and idempotent no-op; `integrate.sh` (csf.pignore only if changed, Monit only if installed, `monit -t`) | L3: swap/rollback on a fake prefix with fake `systemctl`; manifest equality; integration edits idempotent | L3 green; then VPS sessions | V4 (T1), V5 (T2, T5, T6), V6 (T3 takeover) |
| **P12** | Test-only fault switches; failure-injection matrix; incident regression AC-37; operator runbook; release tag | L7 matrix scripted; AC-37 script | All required acceptance criteria pass with evidence; milestone report | V7 (T4), V8 (T7) |

## Later milestones (not scheduled)

- Production rollout procedure for the 16 servers (canary order, takeover of CWP-built installations, communication with CWP updates).
- PHP 8.4 profile on EL9 (only if needed); PHP 8.6 and EL10 profiles, each gated by its own integration run.
- Optional extension profiles (class F) on request.

## Recommended scope of Prompt 02

P02 only: test tooling and policy checks. It needs no server, establishes the TDD loop every later prompt depends on, and turns the most important audit findings (F-01, F-03, F-10, F-11) into automated guards before any builder code exists. In parallel, the operator can run the V1 observations one at a time, starting with O-03.
