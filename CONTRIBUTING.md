# Contributing

This repository is developed test-first. Every change starts with a failing test that describes the observable behaviour, then the smallest implementation that makes it pass. Read [docs/roadmap.md](docs/roadmap.md) for the order of work and [docs/testing/acceptance-criteria.md](docs/testing/acceptance-criteria.md) for the test levels.

## Quick start

```bash
tests/tools/fetch-tools.sh   # once: pinned ShellCheck, shfmt, Bats into .tools/
tests/run.sh                 # all local gates: syntax shellcheck shfmt policy unit
tests/run.sh policy unit     # selected stages
```

Neither command needs root or touches anything outside the repository. `fetch-tools.sh` downloads only the pinned versions over HTTPS and verifies them; `.tools/` is ignored by Git.

## Local gates (`tests/run.sh`)

| Stage | Tool | Passes when |
| --- | --- | --- |
| `syntax` | `bash -n` | every project shell file parses |
| `shellcheck` | pinned ShellCheck, `--severity=style -x` | zero findings |
| `shfmt` | pinned shfmt, `--diff --indent 4` (`.bats` files in bats dialect) | no formatting diff |
| `policy` | `tests/policy/check-policy.sh` | no policy violation |
| `unit` | pinned Bats on `tests/unit/` | all tests pass |

Exit codes: `0` passed, `1` a stage failed, `2` usage error, `3` a pinned tool is missing.

Gated files are all project files except `builders/`, `hooks/`, `docs/`, `.tools/` and `tests/reports/`. Untracked new files are included, so a check runs before `git add`.

## Legacy material

`builders/` and `hooks/` are unchanged reference material from CWP servers. They are never executed, sourced or modified by new code, and they are not gated. `tests/run.sh --legacy-report` regenerates the informational baseline in `tests/reports/legacy-baseline.txt` (ShellCheck and policy findings for those files).

## Policy rules

| Rule | Forbids | Why (audit finding) |
| --- | --- | --- |
| CPB000 | invalid or misplaced allow annotations | keeps exceptions reviewable |
| CPB001 | references to `/usr/local/cwp/.conf` | no generated CWP build configuration (F-03) |
| CPB002 | references to the live CWP hook tree or `/scripts/*` | CWP updates change those files (F-01) |
| CPB003 | use of `builders/build-php-fpm*` or `hooks/elN/` | legacy material is evidence, not code |
| CPB010 | `ldconfig` | no global linker cache changes (F-11) |
| CPB011 | `/usr/local/lib`, `/usr/local/lib64`, `/etc/ld.so.conf*`, `/etc/ld.so.preload` | no global library locations (F-01, F-11) |
| CPB012 | `LD_LIBRARY_PATH`, `LD_PRELOAD` | runtime linkage must not depend on the environment |
| CPB013 | `--with-external-pcre` | PHP uses its bundled PCRE2 with JIT (F-01) |
| CPB020 | `http://` | HTTPS only (F-10) |
| CPB021 | `curl -k`, `--insecure`, `--no-check-certificate`, `GIT_SSL_NO_VERIFY`, `sslverify=0` | certificate verification stays on |
| CPB022 | `wget`/`curl` of a URL without a scheme | implicit HTTP (F-10) |
| CPB023 | `pecl.php.net/get/<name>` without a version | every source is pinned (F-10) |
| CPB030 | `eval` | no dynamic code execution |
| CPB031 | download piped into a shell | downloads are verified before use |
| CPB040 | GitHub workflow triggers other than `workflow_dispatch` | workflows are manual-dispatch only |
| CPB041 | GitHub workflow without `workflow_dispatch` | same |

Full-line comments are not checked, so documentation comments may name forbidden things.

Exceptions must be explicit and carry a reason:

```bash
ldconfig -p | grep pcre2   # policy-allow: CPB010 read-only listing in a diagnostic
```

A file under `tests/` that must contain samples may declare, within its first 10 lines:

```bash
# policy-file-allow: CPB010,CPB020 samples for the policy tests
```

`ALL` is accepted instead of a list. File-level allows outside `tests/` are themselves a violation.

The checker classifies the canonical path, not the spelling it was given. Each path, explicit or discovered, is resolved with `realpath`: relative paths are taken from the repository root, and dot segments and symlinks are resolved. Rules, the `tests/` exception and the `.github/workflows/` checks apply to the resolved repository-relative path, and that path is the one reported. So `tests/../c.sh`, or a symlink under `tests/` that points to `c.sh`, is treated exactly like `c.sh`. A path that resolves outside the repository root is a usage error (exit `2`). Equivalent paths are checked only once.

## Writing tests

- Unit and fixture tests live in `tests/unit/*.bats` and start with `load test_helper`, which loads `bats-support` and `bats-assert` from `.tools/` and provides `make_sandbox` and `write_file`.
- Generate violation samples inside `$BATS_TEST_TMPDIR`; do not commit files that contain real violations.
- No test may need root, network access (except `fetch-tools.sh` itself), a CWP server or production data. VPS tests belong to [docs/testing/el9-integration.md](docs/testing/el9-integration.md) and are run by the operator.
- Never put real host names, addresses, tokens or credentials in fixtures; use `example.org` and `example.invalid`.

## Profiles and the build plan

`./build.sh plan 8.5.14` resolves the profiles in `profiles/` and prints the build plan. It needs no root and no network and writes nothing. Exit codes: `0` success, `1` usage, `7` version or target not resolvable, `8` invalid profile data.

- The profile contract is [docs/architecture/profiles.md](docs/architecture/profiles.md). Profiles are data: the parser rejects anything but literal assignments, so do not add logic to them.
- `profiles/requirements/<os>-<minor>.sh` is the operator's requirements contract for a supported target. The OS and PHP profiles must satisfy it. Do not remove or weaken a capability there without a recorded operator decision, and do not edit it to make a profile change pass.
- Record operator observations as evidence (`OS_OBSERVED_*`, `repo-basis` `observed`, items with status `confirmed`), never as versions, releases, PIDs or numeric IDs in the profiles.
- Dependency decisions and their evidence are in [docs/architecture/dependency-strategy.md](docs/architecture/dependency-strategy.md). Mark each package's repository and need basis honestly (`observed` only for an operator observation; `upstream` only for something verified in the release archive).
- A new release goes into `profiles/php/<minor>.versions` only with the digest published by php.net, checked against the downloaded archive, with its provenance written as a comment. Never invent or guess a digest.
- Tests for the generic rules use the fixture tree `tests/fixtures/profiles/basic` (`resolve.bats`, `plan.bats`). Tests for the real profiles are in `profiles-el9.bats`.
- `--profile-dir` is for tests only. It needs `CPB_TEST_ALLOW_PROFILE_DIR=1` and is refused for root.

The reviewed plan is the golden file `tests/fixtures/plan/el9-8.5.14.txt`. After an intended change of the profiles or of the plan layout, regenerate it and review every changed line before committing it:

```bash
./build.sh plan 8.5.14 > tests/fixtures/plan/el9-8.5.14.txt
git diff tests/fixtures/plan/el9-8.5.14.txt
```

Never regenerate it to make a failing test pass without understanding the difference. The golden test is backed by targeted assertions, so a regenerated file alone does not hide a regression.

## The check command and its fixtures

`./build.sh check 8.5.14` is a read-only preflight (architecture [§2.1](docs/architecture/standalone-builder.md#21-check-p04)). It creates nothing, writes its report to stdout and diagnostics to stderr, and exits `0` (passed), `2` (preflight failed), `6` (lock busy, nothing inspected) or `10` (manual intervention required), besides the plan's `1`, `7` and `8`. Run unprivileged, it collects what it can and exits `2`.

- Discovery is passive (architecture §2.1, P04-D5). It reads host files only through `cpb_host_path` and `cpb_read_file`, and runs only fixed system tools, through `cpb_capture` (trusted directories, clean environment, timeout). It never executes a discovered program (PHP, panel, Monit) and never runs dnf; `cpb_trusted_exec` refuses while `check` runs. Every `rpm -V` carries `--noscript`. Never call a host tool directly from discovery code.
- Every text that leaves the process goes through `cpb_sanitize` (`lib/util.sh`): use `cpb_find`, `cpb_state`, `cpb_err`, `cpb_hint`, `cpb_log` and `cpb_log_run`, which apply it, and add a pattern there (with a synthetic `EXAMPLE_ONLY` test) rather than filtering at a call site.
- A finding identifier's requirement level (required, optional, deferred) comes from `CPB_REQUIREMENTS` in `lib/report.sh`; a new identifier is required unless the matrix says otherwise.
- Report every finding with `cpb_find STATUS id evidence message` and every state with `cpb_state key value [volatile]`. Keep absence, denial, a missing tool and malformed output apart; never report missing evidence as absence or success.
- L3 tests use `tests/unit/check_helper.bash`: `check_host` builds a healthy fixture host in `$ROOT` (simulated root, AlmaLinux 9, one XFS root, provisioned lock, installed packages, CWP panel services), then a test changes one aspect and calls `run_check`. The fake tools in `tests/fixtures/check/bin` read their answers from `$ROOT/data`; `data/fail/<tool>` makes a tool fail with the given message (`.rc` sets the status), `data/hang/<tool>` makes it hang, `data/empty/<tool>` and `data/garbage/<tool>` make it print nothing or the given text, `remove_tool` simulates a missing tool, `set_identity` simulates the effective UID. The fake tools leave side-effect sentinels (an `rpm -V` without `--noscript`, a PHP run, a dnf or monit call), and `fake_php` installs the build's `php-config` beside it (`php_config` sets another version or `ini_dir`).
- Test-only environment switches, honoured only together with `--test-root`: `CPB_TEST_TOOL_TIMEOUT` (1–600 seconds instead of the fixed 60) and `CPB_TEST_INTERNAL_FAULT=unbound` (an internal error, to test the exit guard). The entry point drops every other inherited variable.
- `--test-root` is for tests only: it needs `CPB_TEST_ALLOW_TEST_ROOT=1` and a real non-root user. Tests that need root are skipped in the normal run; see [el9-integration.md §8.2](docs/testing/el9-integration.md#82-supplementary-user-namespace-stage-proposed).
- Fixture data uses `example.org`, generic device names and made-up identities; never copy real host details into fixtures.

## Updating a pinned tool

1. Edit the line in `tests/tools/tools.lock`: version, URL and pin. For release assets use the sha256 digest published on the GitHub release; for Git tools use the commit the tag resolves to.
2. Run `tests/tools/fetch-tools.sh` and `tests/run.sh`.
3. Commit the lock change together with any fixes it requires.

Only Linux x86_64 is pinned at present.

## Continuous integration

`.github/workflows/checks.yml` runs the same commands and is triggered only by manual dispatch. Do not add `push`, `pull_request`, `schedule` or other triggers; the policy stage rejects them.

## Commits and pull requests

Work on a branch, keep each roadmap prompt in its own pull request, and open it as a draft until the operator reviews it. Write documentation and commit messages in English.
