# Standalone builder: proposed architecture

Status: **proposal** for review. Implemented so far: resolve and `plan` (P03; profile contract in [profiles.md](profiles.md), dependency decisions in [dependency-strategy.md](dependency-strategy.md)). Sections 11–14 (production upgrade lifecycle, application process coordination, crash recovery, independent build and activation) were approved by the operator in Prompt 03A and are design only. Evidence tags and finding IDs (F-xx) are defined in [repository-audit.md](repository-audit.md); contracts in [cwp-compatibility.md](cwp-compatibility.md); dependencies in [dependency-map.md](dependency-map.md).

## 1. Goals and non-goals

Goals:

1. One command installs or upgrades PHP-FPM `8.5.x` on a fresh CWP Pro EL9 server, with **no** prior PHP-FPM Selector run and **no** files under `/usr/local/cwp/.conf/php-fpm_conf/` (F-03, F-04).
2. Every input is pinned and verified: PHP tarball, extension sources, package list, configure options.
3. Nothing is installed into global library locations; nothing global is changed except RPM installation and the documented CWP integration points.
4. A failed run never damages the working installation. A bad activation rolls back automatically.
5. Re-running with the same inputs is a verified no-op.
6. EL10 and PHP 8.6 are added by adding profile files, not by changing core logic.

Non-goals: installing, configuring or managing Redis, Valkey or Memcached servers (the PHP extensions are built, the servers are independent; section 22), installing, enabling or starting Monit, registering monitoring or firewall exclusions without an explicit opt-in (sections 19 and 20), consuming CWP's precompiled PHP artifacts, changing CWP application code, supporting OS/PHP combinations that have no tested profile, replacing the CWP panel PHP.

## 2. Command-line interface

```text
./build.sh [options] <command> [<argument>]

Commands
  plan      <8.5.14>     Resolve profiles, print every action, change nothing      (P03, implemented)
  check     <8.5.14>     Read-only preflight and environment discovery; creates nothing     (P04, implemented)
  fetch     <8.5.14>     Download and verify sources into the cache
  build     <8.5.14>     check + fetch + compile + stage + extensions + stage tests + candidate preparation
                         and candidate tests; records a build artifact and prints its build id.
                         The live installation is not touched.
  activate  <build-id>   Activate one validated build in a maintenance window (section 11)
  install   <8.5.14>     build, then activate that build (convenience for a first install)
  verify    <8.5>        Run the post-install test suite against the live installation
  rollback  <8.5>        Return to the previous installation, verify it, restore applications
  status    <8.5>        Live, previous and prepared builds; pending journal state
  recover                Resume or roll back an interrupted operation from its journal (section 13)

Options
  --os ID            Target OS profile (default: the only one the support matrix lists)   (P03)
  --profile-dir DIR  Use another profile tree; tests only, needs CPB_TEST_ALLOW_PROFILE_DIR=1, refused for root (P03)
  --workspace DIR    check: an alternative absolute workspace to validate; moves nothing else (P04)
  --test-root DIR    check: read a fixture host tree and its fake tools; tests only, needs
                     CPB_TEST_ALLOW_TEST_ROOT=1, refused for root (P04)
  --jobs N           Override parallel compile jobs
  --force            Rebuild even if the live manifest matches
  --keep-work        Keep the workspace after success
  --debug            Enable xtrace into the log file only
  --enable-monit     activate: register Monit monitoring for the target service (proposed, P11C; section 19)
  --enable-csf-pignore
                     activate: add the target's exact executables to csf.pignore (proposed, P11C; section 20)

./build.sh 8.5.14   ≡   ./build.sh install 8.5.14
```

A version string alone does not identify a build: two builds of 8.5.14 can differ in profile, extension pins or builder commit. `activate` therefore takes the build id that `build` printed (section 14).

Exit codes:

| Code | Meaning | Since |
| --- | --- | --- |
| `0` | success, or verified no-op | P01 design |
| `1` | usage error, or a command that is not available yet | P01 design, P03 |
| `2` | preflight failed; nothing changed (`check`: a blocking finding, or required evidence missing) | P01 design, P04 |
| `3` | build failed; nothing live changed | P01 design |
| `4` | activation did not complete; the previous installation is active and verified, applications restored (rolled back, or aborted before the service stop) | P01 design, refined by P03A |
| `5` | rollback failed; operator action needed | P01 design |
| `6` | lock busy; nothing inspected or changed | P01 design |
| `7` | version or target not resolvable | P03 |
| `8` | invalid profile data | P03 |
| `9` | application recovery failed: PHP is in a verified state, but a suspended worker, timer, scheduled job or monitor could not be restored | proposed, P03A |
| `10` | manual intervention required: an unfinished journal or an unknown state was found; nothing was changed by this run | proposed, P03A; used by `check` since P04 |

Departures from the first proposal, made in P03: profiles are parsed, never sourced ([profiles.md §2](profiles.md#2-trust-boundary)); `--os` added; exit codes 7 and 8 added. Made in P03A: `activate`, `recover` and build ids added; exit codes 9 and 10 proposed. Made in P04: `--workspace` and `--test-root` added for `check`.

### 2.1 `check` (P04)

`check` resolves the plan exactly like `plan`, then discovers the host and prints a report to stdout; diagnostics go to stderr. Each finding is one line: status (`PASS`, `FAIL`, `WARN`, `INFO`, `UNVERIFIED`, `PENDING`, `MANUAL`), an identifier, the evidence class in brackets and a message. Evidence classes keep apart what was observed (`ok`, `present`, `absent`), what could not be observed (`denied`, `tool-missing`, `unprivileged`, `untrusted`, `failed` for a program that exited with an error, `timeout` for one stopped by the timeout), what was observed but not understood (`malformed`, `insufficient`), what contradicts the plan (`incompatible`) and what only a later phase can establish (`pending`). A `[state]` section lists the discovered state records, then `fingerprint sha256:` over the sorted stable records (volatile records such as PIDs and free space are marked and excluded). The summary counts the statuses; the last line is the result.

Decisions approved by the operator for P04 (stable identifiers):

- **P04-D1 Read-only check, lock and log.** `check` creates nothing: no state directory, lock file, persistent log, probe file or installation directory (AC-57 takes precedence). Every operation uses the same lock identity, the dedicated file `/var/lib/cwp-php-builder/lock`; the nearest existing parent is never used as a fallback lock. `check` opens an existing lock read-only and takes it non-blocking for the duration of the run. *Operator clarification (P04-A, CR-P04-013): a successful preflight requires confirmed exclusive acquisition.* A busy lock (only flock's conflict status counts as busy) ends the run with exit 6 before any discovery. An unprovisioned, inaccessible or unsafe lock, and a lock operation that fails for any other reason, let read-only discovery continue and fail the result (`FAIL lock.operation`, exit 2 unless manual work gives 10); such a failure is never reported as a competing operation, and there is no unlocked pass. Safe means: the state directory is a directory and the lock a regular file, neither a symbolic link, both owned by root and not writable by group or others; every component of the path above them is a real directory (never a symbolic link, whoever owns it and wherever it points, and never a non-directory), owned by root and not writable by others (a sticky world-writable directory only above a root-owned component); and after the flock the held descriptor is the file at the lock path (device and inode), so there is one stable identity. *P04-A2 (CR-P04-013):* the lexical path is the effective path because no component may be a symbolic link; after the flock the whole chain is validated again and the state directory must still be the same directory (device and inode), otherwise the lock is released and the result is unsafe. An absent component means the lock is not provisioned; ownership that cannot be established is an error, never absence or contention. *Compatibility consequence:* a host whose `/var` or `/var/lib` is a symbolic link (for example to a separate volume) is refused with the exact component named; such a host must provide the path as real directories, for example with a bind mount. This is accepted in exchange for not trusting a link destination that another owner could change. An unsafe object is never used, changed or replaced. The descriptor stays open until the process ends; the kernel then releases the lock, also after `SIGKILL`. Discovery programs never inherit it: the capture subshells close it first. The lock is provisioned (directory `0700`, file `0600`, owned by root, no symbolic link, no parent created, existing objects validated and never changed, a concurrently created directory accepted only after validation) by the first authorized mutating operation (`install` or `build`), which never proceeds without holding it. Persistent logs (`logs/<run-id>.log`, section 6) belong to authorized mutating operations; `check` keeps its report on stdout. Package discovery is passive (P04-D5): `check` never runs dnf.
- **P04-D2 No probe files.** Write and execute capability per location is `VERIFIED`, `DENIED` or `UNVERIFIED`, derived from mount options, the effective identity, file attributes (`lsattr`), SELinux mode, `fapolicyd` and quotas; never from mode bits alone (root bypasses them and ACLs). `DENIED`: read-only or `noexec` mount, immutable attribute. `VERIFIED`: root, every inspected restriction absent, SELinux not Enforcing and, for execution, `fapolicyd` not active. Everything else is `UNVERIFIED`, including every unprivileged run. The build phase performs the active write and execution probes in the workspace and on the candidate filesystem before compiling (section 11, boundary).
- **P04-D3 Unprivileged discovery.** An unprivileged `check` collects all safely accessible evidence and then fails with exit 2; it never stops at the first finding, never uses `sudo` and never escalates. Root inside a user namespace is reported as such and is never evidence of host root (`/proc/self/uid_map`). Exit codes follow a fixed precedence: usage (1), profile (8) and resolution (7) errors stop before discovery; a busy lock (6) stops before discovery; otherwise manual intervention (10) wins over a preflight failure (2), which wins over success (0). An unexpected internal error is reported as such on stderr with exit 1 and never as a preflight result.
- **P04-D5 Passive discovery (P04-A, CR-P04-001).** `check` executes no existing PHP, panel or other program found on the host and leaves the host unchanged. It runs only the fixed system tools of `lib/host.sh` from the trusted directories (`rpm -q`, `rpm -V --noscript` so that no package verify script runs, `systemctl show`, `stat`, `readlink`, `sha256sum`, `getent`, `findmnt`, `df`, `quota`, `lsattr`, `getenforce`, `matchpathcon`, `uname`, `nproc`, and the compiler and linker queries of the deferred dependency discovery), with an empty environment, no standard input and a timeout. Everything else is read as data: systemd properties, `/proc` (`exe`, `cmdline`, `maps`), file metadata and digests, configuration files, manifests, journals, and the `php-config` script (`version`, `ini_dir`) or `php_version.h` that every PHP build installs. What only an execution could show is `PENDING` or required evidence missing, never assumed:
  - built-in modules of the global PHP are pending for the build phase's isolated probe;
  - an existing target installation without a matching builder manifest counts as runnable only when its unit's master process runs exactly that binary (`/proc/<MainPID>/exe`); otherwise its state is provisional and required evidence is missing;
  - a target runtime without passive version evidence leaves `target.state` unverified (required), unless a confirmed contradiction already makes it `INCONSISTENT` (section 21);
  - the usability of a target runtime is inspected without executing it (section 21); check reports it as *passively consistent*, never as functionally validated.

  dnf is never run, as root or not. EL9 dnf 4 opens its log files (`dnf.log`, `dnf.librepo.log`, `dnf.rpm.log`) and takes its log lock and its cache metadata lock even with `--cacheonly`, so no dnf mode is free of side effects. This was established by reading the EL9 dnf sources; the real dnf was not run for this purpose. Enabled repositories are therefore read from `/etc/yum.repos.d`; a `reposdir` setting in `dnf.conf` leaves them unverified. *P04-A2 (CR-P04A-004):* the `.repo` files are parsed by an explicit grammar (`lib/packages.sh`): full-line `#` and `;` comments; `[ID]` headers with optional blanks around the brackets but never inside (ID characters `A-Z a-z 0-9 _ . : -`); `key = value` options with continuation lines; `enabled` as `1/true/yes/on` or `0/false/no/off`. Internal whitespace is never removed, so `[ep el]` is a malformed ID and never `epel`. A malformed ID or header, a line that is not understood, an option before any section and an unreadable or non-regular file are reported (`UNVERIFIED repositories.config`), and a required repository they could concern is unverified, never configured and never absent; a duplicate ID, contradictory `enabled` values and an `enabled` value that is not understood make that repository unverified. The availability, source repository and requirements of a missing package are repository metadata. A missing package has three availability states, always kept apart: *confirmed available*, *confirmed unavailable* and *unverified*. Both confirmed states need repository metadata, so `check` currently reports every missing package as *availability unverified* (`UNVERIFIED [insufficient]`, required evidence, exit 2) and never as unavailable. A `private-decision` package without an approved source is the one exception: it is a plan blocker by policy, and its message names that basis, not repository metadata.

*Operator decision (P04-A):* this conservative limitation is accepted, and `check` does not invoke dnf while its filesystem side effects cannot be excluded.

Operational impact:
- on a clean AlmaLinux installation, where the build inputs are not installed yet, `check` cannot return 0;
- it reports which packages are missing and from which repository they are expected;
- until Q-15 (section 10) is decided, the operator either installs the packages or relies on the build phase, which resolves them with dnf under the lock.

No new dependency was added, and the package management architecture is unchanged. The execution interface (`cpb_trusted_exec`) refuses while discovery runs. It remains for the isolated active probes of P04-D, which also need write isolation: ownership and mode checks of a program do not constrain what it writes.
- **P04-D4 Workspace.** `--workspace DIR` takes an absolute path without `.`, `..`, `//` or `/` alone. The path is validated at its nearest existing parent (ownership and modes of every component, symbolic links a non-root user can change, a missing path below a world-writable directory, package ownership, overlap with the target, candidates, state, journal, logs or lock), then its filesystem identity, mount options, capacity, inodes and quota. It is never created by `check`. Changing it never moves the installation target, candidates, journal, lock or protected vendor paths, and `plan` refuses it, so the plan stays host-independent and deterministic.

**Required, optional and deferred evidence (P04-A, CR-P04-003).** `UNVERIFIED` has no universal meaning: every finding identifier has a requirement level, from one compact matrix in `lib/report.sh` (first matching pattern wins; an identifier without a pattern is required):

| Level | Identifiers | Effect of `UNVERIFIED` |
| --- | --- | --- |
| optional | `platform.cpus`, `cwp.php:*` (global PHP inventory), `cwp.csf`, `cwp.monit*` | a diagnostic; does not decide the result |
| deferred | `deps.*` (four-phase dependency proof, P05 and P06); a write or execute capability without passive proof (`fs.<role>` under SELinux Enforcing or unknown, `fapolicyd`, unknown attributes; P04-D2) | established by a later phase; does not decide the result |
| required | everything else: `lock.*`, `plan.*`, `privileges.*`, `platform.*`, `repositories.*`, `packages.*`, `integrity.*`, `fs.*` identity, safety and capacity, `cwp.*` panel, service account and NSS, `recovery.*`, `target.*`, `fingerprint.*` | no successful preflight: exit 2, or 10 with manual work |

The line of an `UNVERIFIED` finding says its level, and the summary counts `N unverified (M required)`.

**Journal validation (CR-P04-003).** `check` reads every entry of the journal directory, hidden ones included, and never modifies one (section 13.1). *P04-A2:* a journal must match this grammar exactly; every record is accounted for and none is skipped:

```
journal   = header state-log
header    = "operation=" OPERATION LF [ "build=" BUILD LF ]
state-log = "state=locked" LF { "state=" STATE LF }
OPERATION = "activate" | "rollback" | "recover"      (the whole value)
BUILD     = 12 to 64 lowercase hexadecimal digits
STATE     = a state of section 13.1
```

Every state after the first follows a transition of section 13.1. After a terminal state (`completed`, `rolled_back`, `aborted`, `rollback_failed`, `app_recovery_failed`) no record of any kind may follow, so a valid terminal state never hides later evidence. P06 and P11A write journals in this grammar and extend it explicitly if they need more records. A readable journal needs the operator (`MANUAL`, exit 10) when it is unfinished, or when it is:
- empty, larger than 1 MiB or containing a NUL byte;
- torn (the last record has no line end);
- malformed (a record that is not `key=value`, an unknown key, or a record in the wrong place: anything before the operation record, a second operation record, a build record outside the header);
- missing its operation, or with an operation value that is not exactly one approved word, or a build value that is not lowercase hexadecimal;
- not starting at `locked`, or containing an unknown state;
- containing a transition that section 13.1 does not permit (a repeated state included);
- containing any record after a terminal state (also a `build=` or `operation=` record).

Exit codes: unfinished or inconsistent evidence, 10; missing mandatory evidence (an unreadable journal), 2; a valid, complete history is eligible for success. The terminal failure states `rollback_failed` and `app_recovery_failed` are valid histories that still need the operator.

A non-regular entry, a symbolic link, a journal directory that is not a plain directory, and an entry name that cannot be shown safely also need the operator. An unreadable journal or journal directory is missing required evidence (exit 2, unless something else needs the operator). The recovery executor is not part of `check`.

**Errors and timeouts (CR-P04-005).** Every program `check` runs is one observation: `ok`, `absent`, `denied`, `tool-missing`, `failed` (with its status and first diagnostic line), `timeout`, `malformed` or `insufficient`. An ordinary failure is a finding, never a Bash error, and discovery continues (a failing systemd bus does not hide a journal). Output is validated (keys, field counts) before it is used. *P04-A2 (CR-P04-005):* every number read from the host (`df`, `/proc/meminfo`, `nproc`, `quota`) is length-bounded and evaluated as decimal (`10#`), so a leading zero is never octal and an overlong value is malformed evidence, never an overflow. A host value becomes part of a finding identifier, a state key or an array key only after validation (unit names, mapped library names, resolved paths, recovery tree names, fingerprinted paths); otherwise it is reported under a fixed identifier (for example `WARN cwp.services [malformed]`), so a strange name is never an internal error and never hides other evidence such as a journal. An internal error (an unexpected Bash failure) is reported on stderr with exit 1 and is never printed as a preflight result. The precedence of exit codes is unchanged (P04-D3).

**Redaction (CR-P04-017).** Every text that leaves the process passes one sanitizer (`cpb_sanitize`, `lib/util.sh`) before it is written:
- log lines, error, hint and fatal messages;
- report findings and state lines;
- both output streams of a command run under the log, filtered before persistence, and their replay on failure.

Control characters are escaped, and private key blocks are dropped. Key words (`password`, `passwd`, `passphrase`, `secret`, `token`, `api_key`, `access_key`, `private_key`, `credential`, `authorization`, `cookie` and their spellings) are matched case-insensitively inside any key word. The sanitizer redacts these forms (P04-A2):
- `key=value`, `key: value`, `key := value`, `key => value`, `"key": "value"` and `--key value`, with any blanks (spaces, tabs, line ends) around the separator; an option value may start with `-`;
- a quoted value (`"…"` with `\"` escapes, or `'…'`) up to its own closing quote, across lines; an unterminated quote to the end of the text;
- an unquoted value from its first character to the end of its line, so a value of several words, or a command line logged without its quotes, is never partly shown;
- a key with its separator at the end of a line: the next line;
- `Bearer` and `Basic` tokens; URL user information.

The stream filter of the log keeps a quoted value or a pending value open across lines (up to 256 lines or 64 KiB, after which the rest of the stream is withheld behind a marker) and writes no raw temporary file; the exit status of the command is preserved.

Limits (no universal detection is claimed):
- a secret without a recognizable key word, scheme or PEM header is not found;
- everything after an unquoted secret value on its line is withheld (over-redaction is chosen over exposure);
- words that contain a key word are redacted too.

Not collecting secrets comes first: discovery reads no credential or authentication file and runs every program with an empty environment.

**Bootstrap trust (CR-P04-004).** `build.sh` starts as `#!/bin/bash -p`. Privileged mode imports no exported functions and ignores `BASH_ENV`, `SHELLOPTS`, `BASHOPTS`, `CDPATH` and `GLOBIGNORE`. Unless its own environment (`/proc/$$/environ`) contains `PATH=/usr/sbin:/usr/bin:/sbin:/bin` and `LC_ALL=C` exactly once each and otherwise only the documented test switches, it re-executes itself through `/usr/bin/env -i` and `/bin/bash -p` with only those entries. An empty or incomplete environment is restarted too (P04-A2, CR-P04A-005). The restart is bounded: it carries `CPB_BOOT_REEXEC=1`, which is never passed on to programs, and an environment that is still not clean after it (or a `/proc` or privileged mode that is not available) ends the run with an internal error, exit 1, instead of another restart. It then:
- un-exports what Bash adds itself (`PWD`, `OLDPWD`, `SHLVL`; `_` cannot be withheld);
- sets `umask 077` and `set -Eeuo pipefail`;
- resolves its own path with `/usr/bin/realpath -e`, and sources its libraries only from that directory;
- verifies the trusted `PATH` again.

Discovery programs run with `timeout --kill-after=2 60`. The 60-second production value is a constant, and no environment variable changes it. In test mode only, `CPB_TEST_TOOL_TIMEOUT` (1–600 seconds) shortens it.

Trust assumptions, which are not checked:
- the operator starts `build.sh` from a root-owned checkout;
- `/bin/bash`, `/usr/bin/env`, `/usr/bin/realpath`, `/usr/bin/timeout` and the system tools in the trusted directories are the distribution's own.

**Test mode.** `--test-root DIR` maps every host path into `DIR` and runs discovery tools only from `DIR/bin`. It is honoured only with `CPB_TEST_ALLOW_TEST_ROOT=1` and a real effective UID other than 0, and only for `check`; an inherited variable alone changes nothing. An explicit `--test-root` never selects the host (CR-P04-019): an empty, relative, non-normalized, missing, non-directory or non-canonical path, `/`, a root or `bin` directory not owned by the caller or writable by group or others, a missing switch or a privileged caller ends the run with exit 1 before version resolution and discovery. The same rule applies to an empty `--profile-dir`. A simulated identity (`DIR/identity`) is printed as simulated. In production, discovery tools come only from `/usr/sbin:/usr/bin:/sbin:/bin`, run with a clean environment, a timeout and no standard input, and as root only if they are root-owned and not writable by group or others. A discovered program is never executed by `check` (P04-D5).

## 3. Repository layout

```text
build.sh                         entry point: argument parsing and phase dispatch only
lib/
  log.sh                         run id, log file, levels, phase banners
  util.sh                        die, run (command wrapper used for mocking), require_root
  lock.sh                        flock on the dedicated lock file; provisioning by mutating operations (P04)
  host.sh                        host paths, trusted discovery tools, trusted execution; test root (P04)
  report.sh                      check findings, state records, fingerprint, exit-code precedence (P04)
  check.sh                       the check command: sections in a fixed order (P04)
  storage.sh                     filesystems and storage per write location (P04)
  integrity.sh                   rpm -V of build inputs, protected vendor state (P04)
  deps.sh                        four-phase dependency discovery and evidence classifier (P04)
  cwp.sh                         panel FPM services, cwpsvc, Monit, CSF, inherited PHP inventory (P04)
  target.sh                      target installation state, journals, candidates, last known good (P04)
  fingerprint.sh                 environment fingerprint elements (P04)
  platform.sh                    /etc/os-release, arch, resources, job calculation
  profile.sh                     load and validate OS, PHP and extension profiles; support matrix
  packages.sh                    repo checks, rpm -q, dnf install of the exact list
  fetch.sh                       cached download, sha256 verify, safe extraction
  php.sh                         configure argument assembly, clean env, compile, staged install
  ext.sh                         relocated phpize toolchain, generic phpize build, load test
  render.sh                      php.ini merge, php.d, pools, unit file, Monit template
  activate.sh                    candidate assembly, backup, directory swap, restart, rollback
  verify.sh                      stage and live test runner
  integrate.sh                   csf.pignore, Monit (if present)
profiles/
  support-matrix                 allowed os/php pairs, e.g. "el9 8.5"
  os/el9.sh                      required repos, package list, libdir
  php/8.5.sh                     prefix pattern, configure options, extension set, supported OS
  php/8.5.versions               "8.5.14 <sha256> <url>" lines
  ext/<name>.sh                  version, url, sha256, configure args, packages, functional test
templates/
  php-fpm.conf.tpl  users.conf.tpl  cwpsvc.conf.tpl  php-fpm.service.d/override.conf.tpl
  monit-php-fpm.tpl  php.d/*.ini.tpl
tests/
  unit/*.bats                    pure-function tests
  fixtures/                      fake os-release, fake phpize/php-config, sample ini/pools
  integration/                   VPS test scripts and the functional PHP test files
builders/, hooks/                unchanged historical reference material; never executed
docs/
```

Profiles are Bash-syntax files containing only literal assignments. They are owned by the repository, ShellCheck-linted, and **parsed, never sourced** (P03 departure from this proposal): a strict parser accepts only literal values and rejects unknown keys, duplicates, expansions and commands. Contract: [profiles.md](profiles.md). Hooks from CWP are never sourced.

## 4. Server-side layout

```text
/var/lib/cwp-php-builder/                     0700 root
  lock                                         flock target
  cache/<sha256>                               verified downloads, content-addressed
  work/<run-id>/{src,build,stage,ext}          isolated workspace, deleted on success
  builds/<build-id>/                           artifact manifest of a validated build (section 14)
  journal/<operation-id>                       durable operation journal (section 13)
  manifests/php-fpm85/{live,previous}          key=value manifest of each installation
  backups/php-fpm85/<run-id>/                  copies of shared config files before change
  logs/<run-id>.log                            full log; xtrace only with --debug
/opt/alt/php-fpm85/usr                         live installation (CWP contract path)
/opt/alt/php-fpm85/usr.new-<build-id>          prepared candidate, same filesystem
/opt/alt/php-fpm85/usr.prev-<operation-id>     previous installation, kept for rollback (N=1, configurable)
/opt/alt/php-fpm85/usr.failed-<operation-id>   failed candidate, kept for diagnosis
```

The workspace lives under `/var/lib`, not `/tmp`, to avoid `noexec` mounts and tmpfs size limits. An explicitly configured alternative workspace is supported; `check` validates any workspace dynamically, since layouts differ between providers (O-18 describes the test server only). The workspace may be on another filesystem than `/opt/alt`; the candidate, previous and failed trees are always on the filesystem of the live prefix, and activation is a rename, never a copy ([dependency-strategy.md §11](dependency-strategy.md#11-filesystems-and-storage-o-18-for-p04)). The alternative `/usr/local/src/cwp-php-builder` was evaluated in P03 and not adopted ([dependency-strategy.md §7](dependency-strategy.md#7-workspace-location-q-09), Q-09).

## 5. Execution phases

```mermaid
stateDiagram-v2
    [*] --> resolve
    resolve --> preflight
    preflight --> packages
    packages --> fetch
    fetch --> configure
    configure --> compile
    compile --> stage_install
    stage_install --> extensions
    extensions --> stage_verify
    stage_verify --> render
    render --> candidate
    candidate --> candidate_test
    candidate_test --> artifact
    artifact --> cleanup
    cleanup --> [*]: build id printed
    preflight --> [*]: fail, nothing changed
    stage_verify --> [*]: fail, live untouched
    candidate_test --> [*]: fail, live untouched
```

These are the phases of `build`. Since P03A the build ends with a validated, identified candidate; activation is a separate operation with its own lifecycle (section 11). Each phase is a black box with a contract. "Live untouched" means `/opt/alt/php-fpm85/usr`, the unit, CSF and Monit files and all services are unchanged.

| Phase | Inputs | Preconditions | Outputs / postconditions | Fails when | Side effects | Recovery |
| --- | --- | --- | --- | --- | --- | --- |
| resolve | version argument, profiles | support matrix lists `(os, minor)` | Resolved plan: tarball url+sha256, options, extensions, packages | unknown version, unsupported pair, invalid profile | none | fix input |
| preflight | plan | root; EL9 x86_64; lock acquired; repos enabled; package state per selected package (installed and compatible, installed but incompatible, missing but available, missing and unavailable, conflicting) without assuming a prior CWP selector run; per-filesystem storage, inodes, `noexec`, read-only, quotas and SELinux for every write location; `cwpsvc` exists; no unfinished journal or `usr.new-*` leftovers | report | any check fails, with an actionable diagnostic | lock file, provisioned by the first authorized mutating operation (`check` alone creates nothing, §2.1) | none needed |
| packages | package list | preflight passed | every missing listed RPM installed with signature checks; compatible installed RPMs left alone (idempotent) | dnf error, missing repo | RPMs installed (additive, recorded in manifest) | rerun; never removes RPMs |
| fetch | urls, sha256 | network | `cache/<sha256>` present and verified | HTTP error, hash mismatch | cache files | rerun; corrupt cache entry deleted |
| configure | source, options, clean env | packages present | `Makefile`; options logged | configure error | workspace only | rerun |
| compile | build tree, jobs | configure passed | `sapi/cli/php`, `sapi/fpm/php-fpm` | compiler error, OOM | workspace only | rerun with fewer jobs |
| stage_install | build tree | compile passed | `work/stage/opt/alt/php-fpm85/usr/**` via `make install INSTALL_ROOT=` | install error | workspace only | rerun |
| extensions | staged PHP, ext profiles | stage_install passed | `.so` in staged extension dir; each loads with `php -n -d extension=` | build or load failure of a **required** extension | workspace only | rerun |
| stage_verify | staged tree | extensions passed | stage test report (AC subset) | any stage test fails | none | fix and rerun |
| render | templates, live config, manifests | stage_verify passed | candidate `usr.new-<id>` = staged tree + preserved live state + rendered config | merge conflict that needs a human | candidate directory | delete candidate |
| candidate_test | candidate | render passed | `php-fpm -t -y <candidate conf>` and `php -c <candidate ini> -m` pass; an isolated temporary FPM instance on a private socket answers real FastCGI requests (section 11, step 9) | config test or FastCGI check fails | temporary process, stopped afterwards | keep candidate as failed for diagnosis |
| artifact | candidate | candidate_test passed | `builds/<build-id>/manifest` with artifact and configuration identity (section 14) | write error | manifest | rerun |
| cleanup | run | artifact written | workspace removed (unless `--keep-work`); candidate and artifact kept | — | — | — |

Activation, live verification, integration and retention are steps of the activation lifecycle (section 11).

### 5.1 Compilation isolation

- `configure`, `make` and extension builds run under `env -i` with an explicit allow-list (`PATH=/usr/bin:/usr/sbin`, `HOME`, `LANG=C.UTF-8`, `TMPDIR=<work>/tmp`) and explicit `CFLAGS="-O2 -g0"`, `LDFLAGS` empty unless a profile sets it (fixes F-06).
- No `--with-external-pcre`; PCRE2 JIT on (F-01, F-16).
- `env -i` is necessary but not sufficient (O-25): GCC and the linker keep built-in search paths (`/usr/local/include` before `/usr/include`, plus the linker configuration), so a header, a link input and a runtime library can come from three different builds with one SONAME while the build and the binary still succeed. Dependency selection is therefore **verified**, not assumed (section 5.5).
- No pre-run or post-run CWP hooks are executed; their useful logic is re-expressed as extension profiles (F-02, F-09).
- No write outside `work/`, `cache/`, the candidate directory and the listed integration files. This is enforced by tests (AC-14, AC-15).

### 5.2 Extensions against the staged PHP

The staged `phpize` and `php-config` contain the final prefix. `ext.sh` creates a relocated copy of both in `work/<id>/toolchain/` with `prefix`, `includedir` and `extension_dir` rewritten to the staging root, builds with `phpize && ./configure --with-php-config=<relocated> && make`, then runs the **staged** CLI with `-n -d extension_dir=<staged> -d extension=<name>` and the profile's functional test before `make install INSTALL_ROOT=<stage>`. This is the only non-obvious technique in the design; it gets its own unit tests with a fixture `phpize` and an integration test (roadmap P07).

`phpize` and `php-config` are always invoked by absolute path from the staged target. A fresh CWP has a global `phpize` and `php-config` for its 8.3 PHP in the `/usr/local` bin directory, on the default `PATH` (O-22); an unqualified `phpize` would build an extension against the wrong PHP API. Each extension is then subject to the same four-phase dependency checks as PHP itself (section 5.5; P07–P08).

### 5.3 Activation by directory swap

1. Assemble `usr.new-<id>` from the staged tree on the same filesystem as `usr`.
2. Copy preserved state from live into the candidate: `etc/php-fpm.d/users/`, `php/php.ini` (per merge policy), non-builder files in `php/php.d/`, any unknown files in `etc/php-fpm.d/`. Directories `var/sockets`, `var/log`, `var/run` are created empty with the live owner and mode.
3. `candidate_test`.
4. Under the lock and the journal (section 13): re-copy `etc/php-fpm.d/users/` if its tree changed since step 2 (CWP may write concurrently), stop `php-fpm85` gracefully, then `mv usr usr.prev-<id> && mv usr.new-<id> usr`, `systemctl daemon-reload` if the unit changed, start `php-fpm85`.
5. `live_verify`. On failure: `mv usr usr.failed-<id> && mv usr.prev-<id> usr`, restore backed-up shared files, start, verify again, exit 4.

The FastCGI interruption is the time from the graceful stop to the first successful FastCGI response of the new service. It is measured separately from build time and worker drain time and must stay within 10 seconds (AC-26, AC-41). Running FPM workers keep their open sockets until the restart [A]; the brief window in which socket paths point into the renamed tree is covered by the immediate restart and measured in the upgrade test (AC-26).

### 5.4 Configuration merge policy

| File | First takeover of a CWP-built installation | Later upgrades |
| --- | --- | --- |
| `php/php.ini` | Keep live file unchanged; write upstream `php.ini-production` + CWP edits as `php.ini.builder-default` for comparison | Keep live file; refresh `.builder-default` |
| `php/php.d/*.ini` written by the builder | Files carry a `; managed-by: cwp-php-builder <sha256-of-template>` header. Overwritten only if the live content still matches the previous rendered hash; otherwise kept and reported | same |
| `php/php.d/*.ini` not written by the builder | Kept. If it loads an extension that is no longer present, renamed to `*.ini.disabled-<id>` and reported | same |
| `etc/php-fpm.conf`, `php-fpm.d/users.conf` | Rendered; content is fixed by contract | same |
| `etc/php-fpm.d/cwpsvc.conf` | Rendered from the CWP-gen variant (cwp-compatibility §3); live copy backed up | Overwritten only if unchanged since last render |
| `etc/php-fpm.d/users/*` | Never written | Never written |
| Unit file | Generated from the PHP source template, then a drop-in under `php-fpm85.service.d/` for builder-specific settings | same |

The open question of whether CWP's UI edits `php.ini` (O-13) can change the first row to a three-way merge later.

### 5.5 Four-phase dependency provenance

For each relevant native dependency (OpenSSL, libcurl, libxml2, ICU, libzip, libsodium, libargon2, oniguruma, libpq, c-client, the image libraries, and PCRE2 where a system library pulls it in), the profiles and the requirements contract establish the expected provider package, installation root (include and library directories), and accepted version or compatibility range. The builder records and compares four phases:

| Phase | Evidence | Milestone |
| --- | --- | --- |
| 1 Metadata | `pkg-config --modversion`, `--cflags`, `--libs`, the `.pc` file path and its owning package; never trusted alone | P04 discovery, P05 enforcement |
| 2 Compiler header | the header the compiler actually used (`gcc -H` or the dependency files of the build) and its version macros; the compiler's built-in include search order (`gcc -E -Wp,-v`) | P04 discovery, P05 enforcement |
| 3 Link input | the library the linker actually used (`-Wl,--trace` or the link map), its canonical path, version and owning package; the linker's built-in search paths | P05 |
| 4 Runtime library | the library the loader resolves for the staged binary and each extension (`LD_DEBUG=libs`, `ldd`), and `/proc/<pid>/maps` of the running candidate; canonical path, version, owning package, and a functional check of the capability | P06 stage, P11A before and after activation |

- Comparisons use canonical paths (`realpath`) and exact directories, never file names, SONAMEs or path prefixes alone: `/usr/local/include` is under `/usr`.
- A mismatch between phases is a candidate violation even when compilation and execution succeed. When provenance or compatibility cannot be established, the run fails closed.
- Host contamination that the candidate does not use (a shadowing copy in `/usr/local`) is a **host warning**, reported separately from candidate violations.
- Controlled isolation is evaluated in P05: explicit, validated compiler and linker search paths for the approved dependency inputs, or an isolated build root (container or chroot with only approved packages). `-I/usr/include` is never added blindly, because it does not override GCC's built-in order for system directories.
- The builder never changes host-wide compiler or linker configuration and never deletes, renames or replaces host headers, libraries or symbolic links.
- PCRE2: PHP's own implementation is proven bundled (`PCRE_VERSION` equals the bundled version, no `NEEDED libpcre2-8` in `php` and `php-fpm`, JIT works). A `libpcre2` or legacy `libpcre` pulled in by a system library (for example `libselinux`) is reported with its provider and is not a violation by itself.
- Synthetic fixtures in `tests/fixtures/deps` define the expected verdicts for the checker: contaminated (versions A, B, B, C across the phases with one SONAME), a clean control with a host-only shadow copy, missing JIT, pre-existing modified RPM symlinks, a transitive system PCRE2, and an FPM configuration error that is not a PCRE2 failure.

**Approved decisions** (operator, consolidated finding F-20):

| ID | Decision |
| --- | --- |
| D-PCRE-01 | Bundled PCRE2. Every new PHP 8.5 target uses PHP's bundled PCRE2 with JIT; external PCRE2 selection for the PCRE extension is rejected; the build configuration and the runtime characteristics prove it. A `libpcre2` in an unrelated dependency is classified separately and never read as PHP using an external PCRE2. |
| D-PCRE-02 | Protected host state. The builder never modifies vendor or system PCRE2 installations, the global linker configuration, vendor library symlinks, unrelated development headers, vendor RPM-owned shared libraries or the CWP panel PHP, never repairs pre-existing vendor dependency conflicts, and never executes CWP repair or build hooks. |
| D-PCRE-03 | Isolation. Environment sanitization is mandatory but not sufficient. A reproducible isolation strategy controls header search paths including built-in include directories, pkg-config providers, link-time search paths, configure feature detection and runtime resolution. Candidates evaluated in P05: controlled build roots, isolated dependency environments, verified compiler search paths, an isolated EL9 build environment, explicit provider allowlists. A mandatory container dependency needs its own architecture decision (D-11). An isolated EL9 build root, for example one built with Mock from approved repositories, is a further alternative for evaluation; no isolation technology is mandatory yet. |
| D-PCRE-04 | Four-phase verification of every relevant native dependency (table above), with dependency-specific compatibility rules: compatible provenance and capabilities, not universal patch-version equality. |
| D-PCRE-05 | Candidate-specific enforcement. A contaminated host does not by itself block an otherwise isolated build. Findings are classified as host inconsistency, unrelated vendor dependency, unexpected candidate dependency, unverified required dependency, or confirmed candidate incompatibility. Host findings are reported; a candidate is blocked when its required isolation, provenance or compatibility cannot be established. |

The same assurance applies to every native dependency, each with rules that fit its interface:

| Dependency | Specific checks beyond the four phases |
| --- | --- |
| OpenSSL (`libssl`, `libcrypto`) | one major (3) in the closure; header and library majors equal; no `/usr/local/opensslso` (AC-60) |
| libcurl | distribution provider; its SSL backend is OpenSSL 3 |
| libzip, libavif, libsodium, libargon2, oniguruma, libtidy | distribution or approved-repository provider, never the vendor `/usr/local` copies (for example the vendor `libavif.so.15`); extension feature check |
| libpq | client library only; `pg_config` and pkg-config agree (D-9) |
| ICU | header and library versions equal (ICU symbols are versioned) |
| ImageMagick | `Imagick::getVersion()` major equals the installed library |
| IMAP c-client and Kerberos | `libc-client` matching `uw-imap-devel` (D-1); OpenSSL 3 and GSSAPI from the distribution; IMAP over TLS |

`pkg-config` output, a successful compilation and a successful startup are each insufficient on their own.

**Build input integrity (F-21).** Package presence, RPM ownership and an approved path do not prove that a build input is what the package installed. For every selected build input package (`OS_PACKAGES` selected by the plan) `check` (P04) and the build (P05) run `rpm -V` and inspect the files the four phases use: headers, pkg-config files, CMake metadata, development symlinks and their targets, and the library files themselves (canonical path, ABI from the SONAME, digest, owner).

- A difference that existed before the run is recorded in the pre-operation state as pre-existing contamination, kept apart from any change made by the run (which must be none).
- A selected input with an integrity difference that the four phases would use is rejected, or replaced by an independently verified isolated alternative (D-11); it is never used silently.
- A development symlink that points at another ABI than the RPM's runtime library is a violation even when that runtime library is intact.
- Several binaries with one SONAME are distinguished by owner and digest, never by SONAME or file name.
- Production RPMs are never repaired, reinstalled or re-linked automatically; the report names the affected files and the operator decides.
- This reuses the four phases; PCRE2-specific rules are not repeated here.

## 6. Cross-cutting concerns

| Concern | Design |
| --- | --- |
| Locking | `flock -n` on `/var/lib/cwp-php-builder/lock`, one run per host (CPU and RAM are shared). Busy lock → exit 6 without side effects. One lock identity for every operation; never a parent directory as fallback; provisioned by the first authorized mutating operation; `check` takes it only if it exists and is safe, and passes only while holding it (P04-D1, §2.1) |
| Parallel compilation | `jobs = max(1, min(nproc, floor(MemAvailable_MiB / 1200)))`, overridable. For the 4 vCPU / 8 GB VPS this gives 4 unless services consume memory. An OOM kill (F-17) is detected in the log and reported with the suggested `--jobs` |
| Logging | Mutating operations: every line `ISO-time level phase message` (UTC, control characters escaped, secrets redacted) to stdout and `logs/<run-id>.log`; external command output (both streams) goes through the same redaction to the log only, with the last 40 filtered lines echoed on failure (§2.1, Redaction). `check` writes no persistent log: its report goes to stdout and diagnostics to stderr (P04-D1) |
| Idempotency | The manifest stores: PHP version, tarball sha256, profile file hashes, extension pins, OS release, configure line hash, builder git commit. Same manifest + passing `verify` → no-op, exit 0 |
| Upgrade | Same path as install. Patch upgrades keep the extension API directory; the candidate is complete, so no stale `.so` files remain |
| Rollback | Previous tree kept as `usr.prev-<id>`; `rollback` swaps it back and runs `verify`. Shared config files restored from `backups/` |
| Security | HTTPS only, sha256 for every artefact, no `curl -k`, safe extraction (`tar --no-same-owner`, reject absolute paths and `..`), no `eval`, no sourcing of downloaded content |
| Privileges | Root is required for packages and activation. `plan` and unit tests run unprivileged. `check` runs unprivileged as discovery, reports what it could not verify and exits 2 (P04-D3) |
| Linker | The global linker configuration is preserved: CWP's `/usr/local` library path (O-03) and CWP-provided libraries are never changed or removed; the builder adds no linker path and runs no `ldconfig`. Actual resolution is verified per binary (AC-14) |
| Global state | Writes limited to: RPM installs, `/var/lib/cwp-php-builder`, `/opt/alt/php-fpm85/*`, the unit file and drop-in, `/etc/csf/csf.pignore`, `/etc/monit.d/php-fpm85`, `/usr/local/apache/conf.d/php-fpm.conf` (only if absent). Everything else is a test failure |

## 7. Extending to EL10 and PHP 8.6

- Add `profiles/os/el10.sh`, `profiles/php/8.6.sh` and a requirements contract `profiles/requirements/el10-<minor>.sh`; add the pair to `support-matrix` only after its integration test passes.
- Redis support is the phpredis extension (`redis`, `redis.so`, class `Redis`); the server is not a builder dependency. On EL10 the disposable test backend is Valkey: the EL10 profile names `valkey` and `valkey-server` in `OS_TEST_BACKENDS`, and no code changes. EL10 is not enabled in P03.
- Extension profiles declare `SUPPORTED_PHP="8.4 8.5"` style ranges; resolve fails for unsupported combinations instead of building and hoping.
- Core `lib/` code never branches on version numbers; differences live in profiles. If a real behaviour difference appears (for example OPcache built-in since 8.5), it becomes a named capability flag in the PHP profile (`OPCACHE_BUILTIN=1`).
- Existing `hooks/el10/*` and `hooks/el9/8.6/*` are not support evidence; the matrix starts with `el9 8.5` only.

## 8. Why plain Bash

The operations are package installation, downloads, `configure`/`make`, file moves and `systemctl` calls; the target servers have Bash and nothing else is guaranteed. A small set of Bash libraries with pure functions for decision logic (profile validation, job calculation, configure line assembly, ini merge decisions, manifest comparison) is testable with Bats, and the imperative parts are thin wrappers that tests replace through `run` mocking. No templating engine: templates use `@KEY@` placeholders replaced by a single, tested function.

## 9. Failure recovery summary

```mermaid
flowchart LR
    A[Failure before activate] --> A1[Live untouched. Delete candidate. Keep workspace for diagnosis. Exit 2 or 3]
    B[Failure during activate or live_verify] --> B1[Automatic swap back + restore shared files + restart + verify. Exit 4]
    B1 -->|swap back fails| C[Exit 5. Log exact manual commands. Lock released]
    D[Crash or power loss mid-run] --> D1[Next run finds an unfinished journal, refuses with exit 10, recover decides from the journal]
```

The complete recovery model is in section 13.

## 10. Open decisions

These need an operator decision; each has a recommended default.

| ID | Decision | Recommended default |
| --- | --- | --- |
| Q-01 | Memcache is required by the acceptance criteria, but the EL9/8.5 hook declares it incompatible (F-12) | Keep it required; let the P08 integration build decide; if it fails, record a documented exception rather than a silent skip |
| Q-02 | IMAP source: `SirLouen/pecl-mail-imap` fork 1.1.2 (current) or official PECL `imap` 1.0.3 | Keep the fork pin but record the reason; add sha256 |
| Q-03 | May the builder enable CRB and EPEL itself, or only verify them? | Verify only; `check` prints the exact enable commands |
| Q-04 | Source of `uw-imap-devel` (O-04) | Decide after O-04 |
| Q-05 | Number of previous installations kept | 1 |
| Q-06 | Where the builder lives on servers | Git checkout at a tagged commit, e.g. `/opt/cwp-php-builder`, never under `/usr/local/src` |
| Q-07 | Is PSpell part of the milestone profile? | Yes, as in the current 8.5 selection |
| Q-08 | Keep `exe:…/usr/bin/php` in `csf.pignore` in addition to CWP's `php-fpm` entry? | Yes (current operator practice) |
| Q-09 | Workspace location | `/var/lib/cwp-php-builder/work` by default, or an explicitly configured alternative validated by `check` ([dependency-strategy.md §7](dependency-strategy.md#7-workspace-location-q-09), §11) |
| Q-10 | Which RPM-owned and builder-owned files does the CWP Security Audit report? | Measure on the test server after a build; never hide alerts ([dependency-strategy.md §5](dependency-strategy.md#5-cwp-security-audit)) |
| Q-11 | Activation policy for unknown processes that use the target PHP (section 12) | `abort`: report them and do not activate |
| Q-12 | Default drain timeout per integration | 120 s for queue workers, 300 s for Horizon; every value configurable and bounded |
| Q-13 | Number of prepared builds and failed candidates kept | 2 prepared, all failed candidates until the operator removes them |
| Q-14 | Exit codes 9 and 10 (section 2) | Adopt as proposed |
| Q-15 | Side-effect-free repository metadata discovery for `check` (P04-D5). A required future capability: without it, `check` cannot confirm availability on a clean AlmaLinux installation and exits 2 whenever a selected package is missing | Evaluate in P04-C, without implementing it earlier and without a new mandatory dependency or a change to the package management architecture unless approved. Criteria: use of existing local repository metadata; metadata freshness and provenance; exact package identity, architecture and EVR; dependency and provider resolution; no persistent filesystem side effects; compatibility with EL9 and future EL10 |

## 11. Production upgrade lifecycle

Approved by the operator in Prompt 03A. Design only; implemented in P10 (build side) and P11A–P11C (activation side). Build and activation are independent operations: steps 4–10 run in `build`, possibly during the day; steps 1–3 and 11–25 run in `activate <build-id>` during a maintenance window. Every step of `activate` is written to the operation journal before and after it runs (section 13).

| # | Step | Operation | On failure | Recovery path |
| --- | --- | --- | --- | --- |
| 1 | Acquire exclusive operation lock | build, activate | lock busy | exit 6, nothing changed |
| 2 | Inventory the existing PHP installation and service state | build, activate | unreadable or unexpected state | exit 2 or 10, nothing changed |
| 3 | Record configuration hashes, permissions and ownership | build, activate | write error | exit 2, nothing changed |
| 4 | Build independently of the running installation | build | compile or extension error | exit 3; workspace kept for diagnosis |
| 5 | Install into an isolated staging directory | build | install error | exit 3 |
| 6 | Prepare the activation candidate on the target filesystem | build | copy or space error | exit 3; partial candidate marked failed |
| 7 | Preserve existing configuration and user pools in the candidate | build | merge conflict needing a human | exit 3; report the file |
| 8 | Validate CLI, extensions and dynamic library resolution | build | any check fails | exit 3; candidate kept as failed |
| 9 | Start an isolated temporary FPM instance (private socket, no CWP pools, stopped afterwards) | build | does not start | exit 3 |
| 10 | Execute real FastCGI functional checks against it | build | any check fails | exit 3; artifact not written |
| 11 | Recheck live configuration and the environment fingerprint (section 17) for concurrent changes since step 3 | activate | user pools or shared files changed | refresh preserved files into the candidate and re-run steps 8–10, or abort with exit 4 (nothing stopped yet) |
| 12 | Suspend affected scheduled job launches | activate | integration cannot suspend | resume what was suspended; exit 4 (aborted before stop) |
| 13 | Gracefully drain affected application workers, bounded timeout | activate | timeout or failure | resume everything; exit 4 (aborted before stop) |
| 14 | Coordinate affected process supervisors and monitoring | activate | cannot pause monitoring | resume everything; exit 4 |
| 15 | Gracefully stop the target FPM service (section 16: `SIGQUIT`, never assumed from the unit) | activate | stop fails or times out | start it again if needed, resume everything; exit 4 |
| 16 | Activate the prepared installation by directory swap | activate | rename fails | journal says which rename completed; restore the previous tree; start; exit 4 |
| 17 | Restore required permissions and SELinux contexts | activate | error | roll back (steps R1–R5 below) |
| 18 | Start the new FPM service | activate | start fails | roll back |
| 19 | Verify all expected pools, sockets and FastCGI responses | activate | any pool, socket or response missing | roll back |
| 20 | Verify CLI functionality and panel PHP independence | activate | failure | roll back |
| 21 | Restore previously active workers and scheduled jobs | activate | a worker or timer does not return | PHP stays; exit 9 with the exact list and commands |
| 22 | Restore monitoring | activate | monitor reload fails | exit 9 |
| 23 | Perform final health checks | activate | failure | roll back if PHP-related, otherwise exit 9 |
| 24 | Retain the previous installation for rollback | activate | — | never deleted automatically |
| 25 | Produce a complete operation report | build, activate | write error | report printed to the log and stdout |

**Boundary of active probes (P04-D2).** `check` and step 2 inspect without writing. The first step that may write is step 4: the build creates its workspace under the provisioned state directory (or the validated `--workspace`) and performs active write and execution probes there and in the candidate's parent directory before any compiler runs; a failed probe ends the build with exit 2 before compilation, with the location and the evidence `check` had reported.

Rollback after step 15 (R1–R5): stop the new service if running; rename `usr` to `usr.failed-<operation-id>` and `usr.prev-<operation-id>` back to `usr`; restore backed-up shared files and permissions; start the service and verify pools, sockets, FastCGI and CLI; restore the applications and monitoring that were active before. Success gives exit 4; a failure in R1–R4 gives exit 5; a failure in R5 alone gives exit 9.

A **first installation** (section 21) has no previous tree, service, socket or rollback directory, and needs none. Its journal records every resource the activation creates (directories, the candidate rename, the unit file, the service enablement, monitoring or firewall entries made on opt-in). Its rollback removes exactly those resources in reverse order, restores the original absence of the target, and preserves every file that existed before the run.

## 12. Application process coordination

Long-running PHP workers keep the old binary and its extensions loaded, and scheduled jobs can start during the swap. Coordination is limited to the processes that use the **target** PHP installation, and only to integrations the operator has configured.

### 12.1 Integrations

| Integration | Detects affected processes by | Suspend | Drain | Restore |
| --- | --- | --- | --- | --- |
| Supervisor programs | configured program names | `supervisorctl stop` of the named programs, after recording their state | the stop waits for `stopwaitsecs` | `supervisorctl start` of the programs that were running |
| systemd worker services | configured unit names | record `ActiveState`; prevent restarts during activation | `systemctl stop` with the unit's own timeout | start only units that were active |
| systemd timers | configured timer names | `systemctl stop <timer>` (the timer, not the service it starts) | wait for a running service instance to finish, bounded | start the timers that were active |
| Laravel queue workers | supervisor or systemd entries above, plus `php artisan queue:restart` where configured | as above | workers finish the current job | as above |
| Laravel Horizon | configured supervisor or systemd entry | `php artisan horizon:pause` then `horizon:terminate` | Horizon waits for running jobs | start the entry; `horizon:continue` if it was paused before by the builder only |
| Laravel scheduler | configured cron line or systemd timer | suspend the launcher (timer, or a builder-managed guard file read by the configured wrapper) | wait for running `schedule:run` instances of the target PHP | resume the launcher |
| Symfony Messenger | supervisor or systemd entries | as above, with `messenger:stop-workers` where configured | as above | as above |
| Mautic consumers | supervisor, systemd or cron entries | as above | as above | as above |
| Cron-launched PHP processes | configured cron entries that call the target PHP | per-entry guard file checked by a configured wrapper; the cron daemon is never stopped | wait for running instances, bounded | remove the guard |
| Monit | the check whose process matches the target's FPM configuration path, found in the active Monit configuration (section 19); only if Monit is installed, running and monitoring it | `monit unmonitor <check>` for that check only, confirmed with `monit status` before the stop | — | the recorded state: `monit monitor <check>` only for a check that was monitored |

### 12.2 Rules

- Every integration is explicitly configured per server; nothing is assumed from another server. The configuration names programs, units, timers, cron entries and accounts symbolically; no production path or account name is part of the repository.
- Only processes of the target PHP installation are touched. Other PHP versions, the CWP panel PHP, the global cron daemon and unrelated services (web server, database, mail, firewall) are never stopped or restarted.
- The original running or stopped state is recorded in the journal before anything is suspended and is the only basis for restoring it.
- Replacement workers must not start during activation: supervisors are stopped, not merely signalled, and systemd restarts are blocked for the window.
- Drains are graceful and bounded by a configured timeout per integration (Q-12). If a drain does not finish in time, activation aborts before the service stop, everything suspended is restored, and the run exits 4.
- Scheduled jobs are suspended at the launcher and resumed after activation, so that no run is duplicated; missed runs are reported, not replayed automatically.
- No PHP process is killed indiscriminately (no `pkill php`).
- After the integrations are suspended, the builder lists processes still running from the target prefix. Unknown processes are reported and handled by an explicit activation policy (Q-11): `abort` (default), `wait` (bounded), or `proceed` (only when the operator passes an explicit option for that run).
- A failure before the service stop restores every suspended process. A failure after it follows the rollback path of section 11 and then restores them.

## 13. Operation journal and crash recovery

Every `activate`, `rollback` and `recover` writes a journal under `/var/lib/cwp-php-builder/journal/<operation-id>`: one append-only record per state change, written and `fsync`ed before the action it announces, then confirmed after it. It records the build id, the previous tree, the recorded hashes, the suspended integrations with their original state, and every completed rename.

### 13.1 Durable activation states

```mermaid
stateDiagram-v2
    [*] --> locked
    locked --> inventoried
    inventoried --> suspended: integrations suspended
    suspended --> drained
    drained --> stopped: FPM stopped
    stopped --> swapped_old: usr renamed to usr.prev
    swapped_old --> swapped_new: usr.new renamed to usr
    swapped_new --> started
    started --> verified
    verified --> resumed: applications restored
    resumed --> completed
    suspended --> resuming_abort: failure before stop
    drained --> resuming_abort
    resuming_abort --> aborted
    stopped --> rolling_back: failure
    swapped_old --> rolling_back
    swapped_new --> rolling_back
    started --> rolling_back
    rolling_back --> rolled_back
    rolling_back --> rollback_failed
    resumed --> app_recovery_failed: restore incomplete
```

### 13.2 Recovery decisions

`recover` reads the last confirmed state and the filesystem, and acts only when both agree; otherwise it stops with exit 10 and prints what it found.

| Interruption | Last confirmed state | Filesystem | Recovery decision |
| --- | --- | --- | --- |
| SSH disconnection, builder killed | any | consistent with the state | continue from the next step if the run was before `stopped`, by aborting (resume applications); after `stopped`, roll back unless the state is `verified` or later |
| Interrupted activation between renames | `stopped` or `swapped_old` | `usr` missing, `usr.prev-*` and `usr.new-*` present | rename `usr.prev-*` back to `usr`, start, verify, resume applications |
| Server reboot | any | FPM may have been started by systemd | treat as an interrupted activation: verify which tree is `usr`; roll back unless `verified` was confirmed |
| FPM startup failure | `swapped_new` | new tree in place | roll back |
| Missing sockets | `started` | sockets absent | roll back |
| Failed FastCGI verification | `started` | — | roll back |
| Worker restart failure | `verified` | PHP verified | keep PHP; retry restoring the integrations once; exit 9 with the remaining list |

Each recovery operation is idempotent: a rename is attempted only if its source exists and its target does not, a start only if the service is inactive, a resume only for integrations recorded as suspended and not yet resumed. Running `recover` twice gives the same result.

### 13.3 Retention and outcomes

- The last known-good installation is never deleted automatically; older previous trees beyond the retention count are listed for the operator.
- Failed candidates are kept as `usr.failed-<operation-id>` for diagnosis.
- A rollback verifies the restored installation (pools, sockets, FastCGI, CLI) and restores the application services that were active before.
- Outcomes are distinct in the exit code and the report: build failure (3), activation failure with successful rollback or abort (4), rollback failure (5), application recovery failure (9), manual intervention required (10).

### 13.4 Pre-operation state and last known good

Two independent states are recorded (F-20: restoring the pre-operation state can restore a broken environment):

- **PRE_OPERATION_STATE**: what the environment looked like immediately before an operation, including pre-existing integrity differences (`rpm -V`), protected vendor package versions and hashes, and the dependency evidence of the live installation. It is evidence, not a quality claim.
- **LAST_KNOWN_GOOD**: a build id that was validated and successfully activated, with its retained verification evidence.

Rules:

- A pre-operation state is never promoted to last known good automatically, also not when it is the only installation present.
- Validated artifacts are identified by immutable build ids, and their verification evidence is retained with the last known-good installation.
- Changes made during build and activation are detected against the pre-operation state; unattended vendor updates are detected as drift (section 17), and dependency identity is revalidated before activation.
- Stale vendor state is never restored.
- A rollback is verified. Restoring a previous installation that was already broken is reported as restoration of the pre-operation state, not as successful service recovery; an activation without a last known-good installation that fails ends with an explicit incomplete-recovery report (exit 5 or 10), never a success claim.
- Failed candidates are preserved for diagnosis.

## 14. Independent build and activation

- `build` ends with an **artifact**: the candidate tree `usr.new-<build-id>` plus `builds/<build-id>/manifest`. The manifest records the PHP version and archive sha256, the resolved plan hash, the profile file hashes, extension pins, configure arguments, builder commit, OS release, the hash of every file in the candidate, and the **configuration identity**: the hashes of the live configuration files and user pools the candidate preserved.
- The build id is derived from the manifest content (for example the first 12 hex digits of its sha256), so the same inputs give the same id and a different profile gives a different id.
- `activate <build-id>` refuses an unknown id, a build whose stage or candidate tests did not pass, a candidate whose file hashes no longer match its manifest, or a build for another prefix. If the live configuration changed since the build (step 11), the preserved files are refreshed and steps 8–10 re-run against the candidate without recompiling.
- Compilation can therefore run during the day and activation later in a maintenance window, without recompiling.
- The report states three durations separately: build time, drain time, and FastCGI interruption (stop to first successful FastCGI response). Only the interruption counts towards the 10-second limit of AC-26.

## 15. CWP panel PHP: protection and runtime discovery

Evidence (V1, confirmed, O-07 and O-20): the CWP panel runs two systemd services, `cwp-phpfpm.service` and `cwpsrv-phpfpm.service`, from one php-fpm executable under the CWP tree (prefix `php71` on the test server) with two configurations, `--nodaemonize` and `-R`, `Restart=always`, `KillSignal=SIGTERM`, reload by `SIGUSR2`. `cwp-phpfpm` has `OnFailure=cwp-ai-robot@cwp-phpfpm.service`. The binary reports PHP 8.3 with an external PCRE2 10.45 (JIT on) and OpenSSL 3 (headers 3.5.9, runtime 3.5.10). `/proc/<pid>/maps` of both masters shows `libssl` and `libcrypto` from `/usr/lib64` and `libpcre2-8` from the `/usr/local` library directory. Other CWP units were seen: `cwpsrv`, `cwp-hidepid`, `cwp-rspamd-redis`, `cwp-ai-robot@…`. These are observations, not contracts: a CWP update may rename the prefix (for example to `php83`), upgrade the panel PHP or change the units at any time.

Rules:

- **Discovery, not hard-coding.** The builder never hard-codes the panel prefix, version, PIDs or library versions in executable logic and never infers a PHP version from a directory name. It discovers the panel at run time from systemd metadata (unit names are discovery inputs, not proof), `MainPID`, `/proc/<pid>/exe`, the `ExecStart` arguments and the resolved configuration paths, the panel build's `php-config` (version; `check` never executes the panel binary, P04-D5), the loaded configuration, `/proc/<pid>/maps`, and the recovery properties (`Restart`, `OnFailure`). A service is identified by unit identity, executable and configuration path together, so two services sharing one executable are told apart.
- **Hands off.** Panel FPM services are never managed as application workers, never stopped, restarted or reloaded during an application PHP upgrade, and their unit files, drop-ins and configurations are never modified. The panel PHP installation, the global PCRE2 libraries and their symlink targets, and the dynamic linker configuration are preserved.
- **Before and after.** `check` and the activation record the panel executables' identities and hashes, the paths, hashes and inode identities of the libraries they map, the linker configuration and the units; afterwards, the same services must run with unchanged `MainPID` and `ActiveEnterTimestamp`, and with no mapped library deleted or replaced (`(deleted)` entries in `maps`, or a changed inode). The panel is verified functionally and independently (AC-20).
- **External recovery.** `Restart=always` and the AI-Robot `OnFailure` unit can restart a panel service on their own; a restart seen during the operation is reported as an anomaly, not caused or suppressed by the builder.
- **Process discovery under hidepid.** `cwp-hidepid` may restrict `/proc` for non-root users; discovery runs as root and reports explicitly when process information is not visible instead of concluding that no process exists.
- **Rspamd's Redis is off limits.** The `cwp-rspamd-redis` instance is never used for tests or coordination; integration tests start their own disposable backend (AC-12).

## 16. Graceful shutdown of the application FPM service

PHP-FPM treats `SIGTERM` and `SIGINT` as an immediate stop and `SIGQUIT` as a graceful stop (workers finish their current request); `SIGUSR2` is a graceful reload. The panel units use `KillSignal=SIGTERM`, so `systemctl stop` on a unit like that does **not** drain requests. For the managed application service (`php-fpm85`), activation therefore:

- discovers the unit's effective `KillSignal`, `KillMode`, `TimeoutStopSec`, `Restart`, `ExecReload` and `OnFailure`, including drop-ins, and never assumes them;
- stops gracefully: `SIGQUIT` to the master (or a builder drop-in that sets `KillSignal=SIGQUIT`, rendered in P10 and recorded in the manifest), bounded by `process_control_timeout` and `TimeoutStopSec`, then confirms that the master and every worker have exited;
- prevents an automatic restart from racing the swap: a `Restart=` policy or an `OnFailure=` unit of the application service is accounted for, so that the old tree cannot be started again between stop and rename;
- records stop and start times for the interruption measurement (AC-41).

## 17. Environment fingerprint and drift

Build and activation may be hours or days apart, and an unattended CWP update can run in between. The build records an **environment fingerprint** in its artifact manifest; `activate` repeats discovery and compares:

| Element | Example of drift | Impact |
| --- | --- | --- |
| Panel executable identity and version | `php71` renamed to `php83`, a panel patch upgrade | revalidate panel protections; never restore the old panel files |
| Installation prefixes | an arbitrary new panel prefix | rediscover; block if the panel cannot be identified |
| Relevant shared libraries | a changed PCRE2, an updated OpenSSL runtime | re-run the candidate's library resolution checks (AC-14); block if the candidate now resolves differently and cannot be revalidated |
| Global linker configuration | a new or removed `ld.so.conf.d` entry | re-run resolution checks; block on an unexplained change |
| Service definitions and drop-ins | a changed panel or application unit | re-read recovery and kill settings (§16); block if the application unit changed incompatibly |
| Application FPM configuration | user pools changed in the CWP UI | refresh preserved files and re-run the candidate checks (section 11, step 11) |
| Target filesystem and mount identity | `/opt` remounted or moved | block: the rename guarantee may no longer hold |
| Relevant package versions | `libc-client`, `libpq` or `openssl-libs` updated | re-run the affected checks |
| Protected vendor packages (`OS_PROTECTED_PACKAGES`) | `cwp-php-libs` updated, or an RPM-owned file of it changed, between build and activation | compare version, `rpm -V` and file hashes with the build fingerprint; revalidate linkage (AC-60); block if the candidate now resolves anything differently |

Changes are classified as harmless (for example new PIDs after an unrelated restart), revalidatable or blocking. Activation proceeds only when every assumption the build relied on is revalidated; otherwise it stops with exit 10 and a report of the differences. The builder never restores a stale panel configuration or library after an independent CWP update. Discovery is implemented in P04; the comparison and revalidation in P11A.

## 18. Service account

`cwpsvc` (O-06, confirmed on the test server) and any other required account or group are resolved through NSS (`getent`) at run time. Numeric UIDs and GIDs are never hard-coded, and the UID is never assumed to equal the GID. Ownership is validated against the resolved identities. The builder never creates or modifies CWP-managed accounts and preserves their properties; if a required account is missing or incompatible, `check` fails with a diagnostic.

## 19. Monit

Evidence (V1, confirmed, O-12): Monit is optional; on the test server the operator installed and started it with no application check configured (`monit summary` lists only the System entry). This is a supported deployment state. CWP ships a php-fpm85 template in its panel resources: it matches the master process by the FPM configuration path, starts and stops through `systemctl`, checks the `cwpsvc` socket, has a CPU threshold, runs AI-Robot after one restart within two cycles and times out after four restarts within forty cycles. Its marker comment `# cwp-monit-fast-v1:` says that a nightly CWP cron updates existing `/etc/monit.d` files lacking the marker; that behaviour is operator-reported and not yet verified.

**States.** The builder distinguishes *installed* (the package), *active* (the daemon runs), *configured* (an active configuration file contains a check for the target) and *monitored* (`monit status` reports that check as monitored). None is inferred from another: package presence or a running daemon says nothing about monitoring, and a vendor template is not active configuration.

**Default: preserve.** Without an opt-in, activation:

- never installs, enables, starts, reloads or reconfigures Monit, and never registers PHP-FPM monitoring;
- leaves an intentionally unmonitored service unmonitored;
- for a target check that is monitored: records the state in the journal, runs `monit unmonitor` for that check only, confirms with `monit status` that it is no longer monitored before the FPM stop, and afterwards restores exactly the recorded state; every other check stays operational;
- reloads Monit only when a configuration file actually changed, and only after `monit -t` passed.

**Ownership.** Existing active configuration is operator-owned unless a builder manifest records the file with its hash. Vendor templates are references, never copied verbatim and never treated as active. The builder never overwrites an operator-customized file, never writes or fabricates a CWP migration marker, and detects concurrent changes by hash between discovery and restore (a change aborts the Monit step with a report, exit 9 after PHP is verified).

**Opt-in registration (proposal, P11C).** `activate <build-id> --enable-monit` registers a builder-owned check for a new installation: rendered from the builder's own template, matched by configuration path, with no hard-coded panel prefix, validated with `monit -t` before the single reload, recorded in the manifest, removed by rollback. An existing check for the target is never replaced; the run reports it and leaves it.

**AI-Robot and stale commands.** Monit or systemd `OnFailure` may start recovery actions during activation. The activation checks for running AI-Robot units before the stop and after the start, and reports an intervention during the window as an anomaly; it does not suppress it. Recovery commands in an existing check that point at a missing executable (for example a removed legacy panel prefix) are diagnosed and reported, never rewritten.

**Interruption.** The suspended-monitoring state is in the journal, so `recover` restores it after a crash (section 13).

## 20. CSF process ignore list

Evidence (V1, confirmed, O-21): `csf.pignore` on the test server lists the panel php-fpm executable twice (two `exe:` lines for the same CWP panel path) and no application PHP-FPM entry.

- Existing entries are operator-managed and preserved, including duplicates. Duplicates are detected and reported; pre-existing duplicates are never deleted automatically, and the builder never adds one.
- The panel prefix is discovered (section 15), never hard-coded.
- By default the builder adds nothing: a new exclusion weakens process monitoring and needs explicit operator approval (`--enable-csf-pignore`, proposed for P11C). It then adds only the target's exact FPM executable, never a generic PHP CLI binary or a pattern.
- An entry the builder adds is recorded in the manifest and journal and removed by rollback; operator entries are never touched.
- CSF and LFD are reloaded only when the file actually changed. P03 makes no change to a live CSF configuration.

## 21. Target installation state and first installation

Evidence (V1, confirmed, O-22, corrected): on a fresh CWP installation before any PHP selector run, `/opt/alt` does not exist. A global PHP (8.3 series) is present: `/usr/local/bin/php`, with `/usr/bin/php` a symbolic link to it, and `php-cgi`, `phpdbg`, `lsphp`, `phpize` and `php-config` in the same directory. Its configuration (`php.ini`, `php.d`, `php.d.prebuild`) lives under `/usr/local/php`, a different prefix, which has no `bin` directory. The panel PHP tree and the CWP configuration directory exist. Executable and configuration prefixes are independent, so neither the existence nor the absence of a directory establishes installation state; installations are discovered from executables, their build metadata (`php-config`, `php_version.h`) and their configuration paths; `check` reads these passively and never runs `-v` or `-i` (P04-D5), which only the build phase's isolated probe may do.

`check` (P04) classifies the target from evidence: the binaries, the version in the build's `php-config` (or `php_version.h`), the master process of the unit (`/proc/<MainPID>/exe`) as proof that the binary runs, the service unit and its state, sockets, the builder manifest, and package ownership:

| State | Evidence |
| --- | --- |
| `FRESH_INSTALL` | no target tree, no unit, no builder manifest |
| `CONFIG_ONLY` | configuration files exist without a runnable runtime or unit |
| `EXISTING_CWP_BUILD` | a runnable installation with the CWP selector's build traces and no builder manifest |
| `EXISTING_CUSTOM_BUILD` | a runnable installation with neither CWP traces nor a builder manifest |
| `EXISTING_MANAGED_BUILD` | an installation whose files match a valid builder manifest and whose runtime is passively consistent |
| `PARTIAL_INSTALL` | a journal or traces of an interrupted installation (for example a candidate without a live tree) |
| `INCONSISTENT` | contradictory evidence: a manifest that does not match or is malformed, a runtime that is confirmed unusable, a unit without binaries, a binary of another version |

- Ownership is never inferred from a path. Builder ownership needs a valid manifest whose hashes match.
- `PARTIAL_INSTALL` leads to `recover`; `INCONSISTENT` stops with exit 10 and a report.
- A missing target path is evaluated at its nearest existing parent: filesystem identity, ownership, permissions, symlink safety (no symlink component that a non-root user can change), and SELinux requirements.
- Plan generation and `check` create nothing. Directories are created only by an authorized installation phase, recorded in the journal.
- A first installation needs no previous runtime, service, socket or rollback directory; its rollback is described in section 11.
- Unrelated configuration and the panel installation are preserved in every state.

P04 implementation notes. The builder manifest of the live installation is read from `manifests/<service>/live` (one `sha256  path` line per file, the format of `sha256sum`), and the last known good from `manifests/<service>/last-known-good` (one build id, whose evidence is `builds/<build-id>/manifest`). A journal is `journal/<operation-id>`: append-only `key=value` records whose last `state=` line is the last confirmed state of section 13.1; `completed`, `rolled_back` and `aborted` are finished, any other state, or a journal without a state, makes `check` report `MANUAL` (exit 10). P05, P06 and P11A write these files and may extend the formats. CWP selector traces are `users.conf` or `cwpsvc.conf` in the pool directory. A binary owned by an RPM package, a binary whose passive version evidence names another minor version, a unit without binaries and a manifest without a tree are `INCONSISTENT`. `check` never executes the target binary (P04-D5); what only an execution could show is left to the build phase's isolated probe.

Classification order (P04-A2, CR-P04A-001 and CR-P04A-002). For an existing runtime, confirmed contradictions are decided before the version: package ownership; a manifest mismatch; a malformed manifest; a runtime confirmed unusable. Only then does missing version evidence leave the state `UNKNOWN` (required evidence), so a missing `php-config` never hides a contradiction. In the manifest, a missing or differing file is a confirmed mismatch, while a file that exists but cannot be read leaves the manifest unverified (provisional, exit 2).

Passive usability of the runtime, without executing it. *Confirmed unusable* (`INCONSISTENT`, exit 10): not a regular file; no execute permission; not owned by root or writable by group or others; a directory above it that is not a directory, not owned by root, or writable by group or others without the sticky bit; a `noexec` mount. *Unverified usability* (provisional, required evidence, exit 2): metadata or mount options that cannot be read, or a symbolic-link component in its path. *Passively consistent* otherwise: the report says so and never claims that the runtime was *functionally validated*, which needs an execution and belongs to the build phase. The manifest format is unchanged; its redesign is P04-B.

## 22. Inherited configuration and vendor builds

Operator-reported vendor behaviour (from a CWP newsletter, not verified): CWP installs PHP either from precompiled builds on its CDN or by local compilation when extra features such as Redis are selected, and selecting Redis may also install and configure a Redis server. Verified (O-22): the global PHP is a runnable 8.3 installation in the `/usr/local` bin directory whose configuration lives under `/usr/local/php` (section 21); `php.d.prebuild` holds `imagick.ini`, `mbstring.ini` and `sodium.ini`; the global `php.d` holds `imagick.ini` and `sodium.ini` but no `mbstring.ini`.

- The builder supports existing vendor-precompiled and locally compiled installations, and requires neither. It never downloads or consumes CWP's precompiled artifacts.
- Installation origin is never inferred from INI files. Prebuild configuration directories are never copied blindly.
- Extensions are classified as built-in or dynamically loaded from the binary's own module list, obtained by the build phase's isolated probe (`check` executes no PHP and reports the built-in modules as pending, P04-D5; duplicate extension directives it finds from the files). An INI that loads a built-in extension, or loads one extension twice, is a duplicate-loading defect; an inherited extension binary built for another PHP API, thread-safety mode or ABI is rejected.
- Operator-owned configuration is preserved (section 5.4).
- CLI and FPM module inventories are verified independently, and any PHP startup warning (for example "Module already loaded" or "Unable to load dynamic library") fails validation.
- **Redis.** The phpredis extension is mandatory (requirements contract). A Redis or Valkey server is independent of the PHP build: it is never installed or configured as a side effect of compiling PHP; local and remote backends are supported; existing Redis and Valkey installations and CWP Rspamd's dedicated Redis instance are preserved and never used by tests.

## 23. Dynamic linkage of new artifacts

Evidence (V1, confirmed, O-23 and O-24): the CWP-supplied global PHP CLI and LiteSpeed `lsphp` link a private OpenSSL 1.1 through an RPATH into `/usr/local/opensslso` while the system `libcurl` and `libc-client` they load need OpenSSL 3, so both majors share one process; that tree belongs to the protected RPM `cwp-php-libs` (dependency strategy §10.2).

For every artifact this builder produces, now the 8.5 CLI, FPM and shared extensions and later the CGI and LSAPI binaries of section 24, the stage tests (P06) and the live verification (P11A) inspect `DT_NEEDED`, `DT_RPATH` and `DT_RUNPATH` and the transitive closure, and reject OpenSSL 1.1, mixed OpenSSL majors, references to `/usr/local/opensslso` and unapproved RPATH or RUNPATH entries (AC-60). The build environment clears `PKG_CONFIG_PATH`, `PKG_CONFIG_LIBDIR` and every inherited compiler and linker variable (section 5.1). These rules apply to new artifacts only: unrelated vendor installations are preserved as they are, and the builder never patches an RPATH, creates a SONAME symlink or replaces a CWP-provided library.

## 24. Future build profiles (not scheduled)

The current implementation target remains the versioned application PHP-FPM 8.5 on EL9. The architecture keeps three independent build profiles possible, each with its own install prefix, configure arguments, verification and activation:

| Profile | Artifact | Activation target |
| --- | --- | --- |
| Versioned application PHP-FPM | `/opt/alt/php-fpmXY/usr` (today) | the CWP PHP-FPM service of that version |
| Global PHP CLI/CGI | a CLI and CGI build replacing CWP's global PHP only if the operator opts in | the global PHP paths, with the vendor installation preserved for rollback |
| LiteSpeed PHP (LSAPI) | an `lsphp` build | the LiteSpeed handler configuration |

They share the requirements contract, dependency resolution, source verification, compiler environment isolation and ELF verification. Each needs its own profile, acceptance criteria and integration run before it is supported; none changes the vendor binaries it would replace.

## 25. SELinux

Evidence (V1, confirmed, O-15): SELinux is disabled on the disposable EL9 CWP test server. This is not generalized to other installations.

- `check` (P04) detects the mode at run time: Disabled, Permissive or Enforcing (`getenforce`, `sestatus`), and records it in the pre-operation state.
- The builder never disables SELinux, never switches it to permissive and never weakens policy (no new policy modules, no booleans changed).
- Staging, activation and rollback preserve applicable security contexts: the candidate tree receives the contexts the policy assigns to the live prefix, the swap keeps them, and rollback restores them (AC-49).
- Compatibility with Enforcing is not claimed until the integration tests of el9-integration §5.10 pass.

## 26. Storage capacity (requirement for P04-C)

This section records the requirement; P04 implements only the provisional capacity check of §2.1 (P04-D4, AC-52), and P04-C implements the model below. The current per-location estimates stay provisional until P05 measures real builds.

**Write locations and topology.** Every location the builder writes is listed with its role and resolved to its filesystem (mount identity: device, mount point, filesystem type, options), whatever the path names suggest: several roles can share one filesystem, and one role can span several (for example a separate `/tmp`).

**Consumers.** Source downloads and the download cache; extraction; compilation (object files, generated sources, linker output); extension builds; `TMPDIR` and compiler temporary files; package manager caches and package installation; the staging tree; the candidate (`usr.new-<id>`); the installation under `/opt`; the preserved previous runtime (`usr.prev-<id>`) and the rollback copies of shared configuration; runtime files (sockets, PID files, session and upload directories where the builder manages them); FPM logs; builder logs; manifests; journals; the pre-operation state.

**Four distinct quantities, never merged.**
- *Actual capacity*: free blocks and free inodes available to the writing identity, from the filesystem.
- *Enforced quotas*: user, group and project quotas that apply to the identity and the location, block and inode limits. A filesystem that does not enforce a limit against an identity is not a quota for it (see the CR-P04A-003 disposition below).
- *Estimated peak*: the largest simultaneous allocation the operation needs.
- *Operational reserve*: space that must remain free for the host and the services after the operation, configurable and separate from the *safety margin* applied to the estimate. No production value is invented here; defaults are set when P05 has measured builds and the operator has approved them.

**Peak per filesystem.** The need of each filesystem is the maximum, over the steps of the operation, of the allocations alive at the same time on that filesystem; allocations of different filesystems are never added, and space already occupied (for example an existing installation that is kept) is never counted again. Temporary files are counted for their lifetime only: the extraction tree until it is removed, the staging tree until it is promoted, the previous runtime as long as it is retained (Q-05).

**Identity and space are separate questions.** Mount identity and rename compatibility (the candidate and the live tree on the same filesystem, §5.3) are validated on their own and never inferred from capacity, and capacity is never inferred from identity.

**Revalidation checkpoints.** Capacity is checked again, against the remaining need, at: the initial preflight; before download and extraction; before compilation; before staging; immediately before services are stopped; after activation (for the retained previous runtime and the logs). Insufficient capacity at any checkpoint before the services are stopped ends the operation without any service interruption.

**Calibration.** P05 measures the real per-step peaks and calibrates the estimates; until then every estimate is reported as provisional.

**Disposition of CR-P04A-003 (P04-A2): rejected as a false positive for the XFS root user and group quota scenario.** XFS does not enforce user or group quota limits against UID 0, GID 0 or project 0, so a root user or group quota on XFS cannot block an operation run as root, and P04 does not implement root inode quota enforcement on XFS. This decision is narrow. It does not exempt real block or inode exhaustion, project quotas other than project 0, quotas of non-root owners (for example files created for `cwpsvc`), or any other filesystem; it is not generalized beyond XFS. Real capacity checks are unchanged. The broader quota and capacity model (CR-P04-009) remains in P04-C under this section.

