# Standalone builder: proposed architecture

Status: **proposal** for review. Nothing here is implemented yet. Evidence tags and finding IDs (F-xx) are defined in [repository-audit.md](repository-audit.md); contracts in [cwp-compatibility.md](cwp-compatibility.md); dependencies in [dependency-map.md](dependency-map.md).

## 1. Goals and non-goals

Goals:

1. One command installs or upgrades PHP-FPM `8.5.x` on a fresh CWP Pro EL9 server, with **no** prior PHP-FPM Selector run and **no** files under `/usr/local/cwp/.conf/php-fpm_conf/` (F-03, F-04).
2. Every input is pinned and verified: PHP tarball, extension sources, package list, configure options.
3. Nothing is installed into global library locations; nothing global is changed except RPM installation and the documented CWP integration points.
4. A failed run never damages the working installation. A bad activation rolls back automatically.
5. Re-running with the same inputs is a verified no-op.
6. EL10 and PHP 8.6 are added by adding profile files, not by changing core logic.

Non-goals: managing Redis/Memcached servers, installing Monit, changing CWP application code, supporting OS/PHP combinations that have no tested profile, replacing the CWP panel PHP.

## 2. Command-line interface

```text
./build.sh [options] <command> <version>

Commands
  plan      <8.5.14>   Resolve profile, print every action, change nothing
  check     <8.5.14>   Read-only preflight: OS, arch, root, lock, repos, packages, disk, RAM, CWP contracts
  fetch     <8.5.14>   Download and verify sources into the cache
  build     <8.5.14>   check + fetch + compile PHP and extensions into a staging tree + stage tests
  install   <8.5.14>   build + activate + verify + integrate (default command)
  verify    <8.5>      Run the post-install test suite against the live installation
  rollback  <8.5>      Swap back to the previous installation and verify
  status    <8.5>      Print manifest of the live and previous installations

Options
  --jobs N           Override parallel compile jobs
  --force            Rebuild even if the live manifest matches
  --keep-work        Keep the workspace after success
  --profile-dir DIR  Use alternative profiles (tests only)
  --debug            Enable xtrace into the log file only

./build.sh 8.5.14   ≡   ./build.sh install 8.5.14
```

Exit codes: `0` success / no-op, `1` usage, `2` preflight failed (nothing changed), `3` build failed (nothing live changed), `4` activation failed and rolled back, `5` rollback failed (operator action needed), `6` lock busy.

## 3. Repository layout

```text
build.sh                         entry point: argument parsing and phase dispatch only
lib/
  log.sh                         run id, log file, levels, phase banners
  util.sh                        die, run (command wrapper used for mocking), require_root
  lock.sh                        flock on the state directory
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

Profiles are Bash files containing only variable assignments. They are owned by the repository, ShellCheck-linted, and validated after loading (required keys, value formats, no unknown keys). Hooks from CWP are never sourced.

## 4. Server-side layout

```text
/var/lib/cwp-php-builder/                     0700 root
  lock                                         flock target
  cache/<sha256>                               verified downloads, content-addressed
  work/<run-id>/{src,build,stage,ext}          isolated workspace, deleted on success
  manifests/php-fpm85/{live,previous}          key=value manifest of each installation
  backups/php-fpm85/<run-id>/                  copies of shared config files before change
  logs/<run-id>.log                            full log; xtrace only with --debug
/opt/alt/php-fpm85/usr                         live installation (CWP contract path)
/opt/alt/php-fpm85/usr.new-<run-id>            candidate, same filesystem
/opt/alt/php-fpm85/usr.prev-<run-id>           previous installation, kept for rollback (N=1, configurable)
```

The workspace lives under `/var/lib`, not `/tmp`, to avoid `noexec` mounts and tmpfs size limits (O-18).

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
    render --> candidate_test
    candidate_test --> activate
    activate --> live_verify
    live_verify --> integrate
    integrate --> cleanup
    cleanup --> [*]
    live_verify --> rollback: any failure
    activate --> rollback: any failure
    rollback --> [*]
    preflight --> [*]: fail, nothing changed
    stage_verify --> [*]: fail, live untouched
```

Each phase is a black box with a contract. "Live untouched" means `/opt/alt/php-fpm85/usr`, the unit, CSF and Monit files and all services are unchanged.

| Phase | Inputs | Preconditions | Outputs / postconditions | Fails when | Side effects | Recovery |
| --- | --- | --- | --- | --- | --- | --- |
| resolve | version argument, profiles | support matrix lists `(os, minor)` | Resolved plan: tarball url+sha256, options, extensions, packages | unknown version, unsupported pair, invalid profile | none | fix input |
| preflight | plan | root; EL9 x86_64; lock acquired; repos enabled; free disk ≥ threshold; `cwpsvc` exists; no `usr.new-*` leftovers of a crashed run | report | any check fails | lock file | none needed |
| packages | package list | preflight passed | every listed RPM installed (`rpm -q` passes) | dnf error, missing repo | RPMs installed (additive, recorded in manifest) | rerun; never removes RPMs |
| fetch | urls, sha256 | network | `cache/<sha256>` present and verified | HTTP error, hash mismatch | cache files | rerun; corrupt cache entry deleted |
| configure | source, options, clean env | packages present | `Makefile`; options logged | configure error | workspace only | rerun |
| compile | build tree, jobs | configure passed | `sapi/cli/php`, `sapi/fpm/php-fpm` | compiler error, OOM | workspace only | rerun with fewer jobs |
| stage_install | build tree | compile passed | `work/stage/opt/alt/php-fpm85/usr/**` via `make install INSTALL_ROOT=` | install error | workspace only | rerun |
| extensions | staged PHP, ext profiles | stage_install passed | `.so` in staged extension dir; each loads with `php -n -d extension=` | build or load failure of a **required** extension | workspace only | rerun |
| stage_verify | staged tree | extensions passed | stage test report (AC subset) | any stage test fails | none | fix and rerun |
| render | templates, live config, manifests | stage_verify passed | candidate `usr.new-<id>` = staged tree + preserved live state + rendered config | merge conflict that needs a human | candidate directory | delete candidate |
| candidate_test | candidate | render passed | `php-fpm -t -y <candidate conf>` and `php -c <candidate ini> -m` pass | config test fails | none | delete candidate |
| activate | candidate, live | candidate_test passed | `usr` = candidate, `usr.prev-<id>` = old; unit updated; daemon-reload; `php-fpm85` restarted | rename/restart error | **live changed** | automatic rollback |
| live_verify | live | activate passed | live test report (sockets answer, CLI ok, panel PHP ok) | any check fails | none | automatic rollback |
| integrate | live | live_verify passed | `csf.pignore` entries; Monit file if Monit present | config validation fails | CSF reload only if file changed; `monit -t` before reload | revert the single file from backup |
| cleanup | run | success | workspace removed (unless `--keep-work`), old `usr.prev-*` beyond retention removed, manifest written | — | — | — |

### 5.1 Compilation isolation

- `configure`, `make` and extension builds run under `env -i` with an explicit allow-list (`PATH=/usr/bin:/usr/sbin`, `HOME`, `LANG=C.UTF-8`, `TMPDIR=<work>/tmp`) and explicit `CFLAGS="-O2 -g0"`, `LDFLAGS` empty unless a profile sets it (fixes F-06).
- No `--with-external-pcre`; PCRE2 JIT on (F-01, F-16).
- No pre-run or post-run CWP hooks are executed; their useful logic is re-expressed as extension profiles (F-02, F-09).
- No write outside `work/`, `cache/`, the candidate directory and the listed integration files. This is enforced by tests (AC-14, AC-15).

### 5.2 Extensions against the staged PHP

The staged `phpize` and `php-config` contain the final prefix. `ext.sh` creates a relocated copy of both in `work/<id>/toolchain/` with `prefix`, `includedir` and `extension_dir` rewritten to the staging root, builds with `phpize && ./configure --with-php-config=<relocated> && make`, then runs the **staged** CLI with `-n -d extension_dir=<staged> -d extension=<name>` and the profile's functional test before `make install INSTALL_ROOT=<stage>`. This is the only non-obvious technique in the design; it gets its own unit tests with a fixture `phpize` and an integration test (roadmap P07).

### 5.3 Activation by directory swap

1. Assemble `usr.new-<id>` from the staged tree on the same filesystem as `usr`.
2. Copy preserved state from live into the candidate: `etc/php-fpm.d/users/`, `php/php.ini` (per merge policy), non-builder files in `php/php.d/`, any unknown files in `etc/php-fpm.d/`. Directories `var/sockets`, `var/log`, `var/run` are created empty with the live owner and mode.
3. `candidate_test`.
4. Under the lock: re-copy `etc/php-fpm.d/users/` if its tree changed since step 2 (CWP may write concurrently), then `mv usr usr.prev-<id> && mv usr.new-<id> usr`, `systemctl daemon-reload` if the unit changed, `systemctl restart php-fpm85`.
5. `live_verify`. On failure: `mv usr usr.failed-<id> && mv usr.prev-<id> usr`, restore backed-up shared files, restart, verify again, exit 4.

The service interruption equals one FPM restart, the same as today. Running FPM workers keep their open sockets until the restart [A]; the brief window in which socket paths point into the renamed tree is covered by the immediate restart and measured in the upgrade test (AC-26).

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

## 6. Cross-cutting concerns

| Concern | Design |
| --- | --- |
| Locking | `flock -n` on `/var/lib/cwp-php-builder/lock`, one run per host (CPU and RAM are shared). Busy lock → exit 6 without side effects |
| Parallel compilation | `jobs = max(1, min(nproc, floor(MemAvailable_MiB / 1200)))`, overridable. For the 4 vCPU / 8 GB VPS this gives 4 unless services consume memory. An OOM kill (F-17) is detected in the log and reported with the suggested `--jobs` |
| Logging | Every line `ISO-time level phase message` to stdout and `logs/<run-id>.log`; external command output goes to the log only, with the last 40 lines echoed on failure |
| Idempotency | The manifest stores: PHP version, tarball sha256, profile file hashes, extension pins, OS release, configure line hash, builder git commit. Same manifest + passing `verify` → no-op, exit 0 |
| Upgrade | Same path as install. Patch upgrades keep the extension API directory; the candidate is complete, so no stale `.so` files remain |
| Rollback | Previous tree kept as `usr.prev-<id>`; `rollback` swaps it back and runs `verify`. Shared config files restored from `backups/` |
| Security | HTTPS only, sha256 for every artefact, no `curl -k`, safe extraction (`tar --no-same-owner`, reject absolute paths and `..`), no `eval`, no sourcing of downloaded content |
| Privileges | Root is required for packages and activation. `plan` and unit tests run unprivileged |
| Global state | Writes limited to: RPM installs, `/var/lib/cwp-php-builder`, `/opt/alt/php-fpm85/*`, the unit file and drop-in, `/etc/csf/csf.pignore`, `/etc/monit.d/php-fpm85`, `/usr/local/apache/conf.d/php-fpm.conf` (only if absent). Everything else is a test failure |

## 7. Extending to EL10 and PHP 8.6

- Add `profiles/os/el10.sh` (package names, repos: e.g. Valkey instead of Redis is not our concern) and `profiles/php/8.6.sh`; add the pair to `support-matrix` only after its integration test passes.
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
    D[Crash or power loss mid-run] --> D1[Next run preflight finds usr.new-* or missing usr and refuses with recovery instructions]
```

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
