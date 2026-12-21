# Profiles and version manifest: contract

Status: **implemented in P03** (`lib/profile.sh`, `lib/matrix.sh`, `lib/version.sh`, `lib/configure.sh`, `lib/resolve.sh`). This document is the contract; the tests in `tests/unit/profile-parser.bats`, `versions.bats`, `resolve.bats` and `profiles-el9.bats` enforce it.

## 1. Files

| File | Kind | Owns |
| --- | --- | --- |
| `profiles/support-matrix` | line table | which `<os-id> <php-minor>` pairs may be resolved |
| `profiles/os/<os-id>.sh` | profile | OS identity, repositories, packages, runtime library strategy, V1 observations, OS open items |
| `profiles/php/<minor>.sh` | profile | supported OS ids, CWP layout, configure arguments, unsupported options, extensions, bundled libraries, PHP open items |
| `profiles/php/<minor>.versions` | line table | exact releases of one minor version: version, sha256, HTTPS URL |
| `profiles/requirements/<os-id>-<minor>.sh` | contract | the operator's requirements for one supported target: capabilities with their extensions, configure arguments, build packages and runtime libraries (§5.3) |

Each fact has exactly one owner. The requirements contract is owned by the operator; the OS and PHP profiles are the implementation that must satisfy it. There is no layering, inheritance, override or precedence between files: a key is defined in one file, once. Where two files must agree (support matrix and `PHP_SUPPORTED_OS`, profile name and `OS_ID`/`PHP_MINOR`, manifest URLs and `PHP_SOURCE_URL_PREFIX`), a disagreement is an error (`conflicting declarations`). Nothing is merged.

## 2. Trust boundary

Profiles are written in Bash syntax so that `bash -n`, ShellCheck and shfmt check them, but they are **data and are never executed**: no `source`, no `.`, no `eval`. This is stricter than the original proposal ([standalone-builder.md §3](standalone-builder.md#3-repository-layout)), which sourced them. A profile therefore cannot run code even if it is edited carelessly.

- The parser (`cpb_profile_read`) accepts only blank lines, comments, `KEY=WORD` and `KEY=(WORD ...)`. A WORD is `"text"` without `$`, backtick, backslash or `"`; `'text'`; or an unquoted word from `A-Z a-z 0-9 . _ / : @ % + , = -`. Everything else is rejected with the file and line: expansions, command substitution, globs, escapes, concatenated words, commands, `declare`/`export`, unclosed arrays, carriage returns.
- Only the keys listed for the file kind are accepted (`unknown key`). Scalar and array keys are not interchangeable.
- Every data file must be a regular file, not a symbolic link, owned by root or by the invoking user, and not writable by other users. The profile directory and its `os/` and `php/` subdirectories are checked the same way.
- Paths are never built from unvalidated input. The OS id and minor version are validated against strict ASCII patterns before they are used to name `os/<os-id>.sh` or `php/<minor>.sh`.
- All validation patterns use explicit ASCII character lists, and `build.sh` exports `LC_ALL=C`. Bash ranges such as `[0-9]` or `[a-z]` match non-ASCII characters in some UTF-8 locales.
- No profile value may point into `/usr/local/cwp` (CWP-managed trees). `/usr/local` is rejected in configure values.

The repository's `profiles/` tree is the only production source. `--profile-dir <dir>` replaces the whole tree and exists for tests only: it requires `CPB_TEST_ALLOW_PROFILE_DIR=1` and is refused for root. The plan states the profile source (`repository` or `test override (--profile-dir)`) and prints the alternative root only as `<profile-dir>`, so no host path reaches the output.

## 3. Support matrix

```text
# comment
el9 8.5
```

One pair per line: an OS id (`[a-z][a-z0-9]*`) and a minor version (`N.N`). Rejected: other field counts, malformed values, duplicate pairs, an empty matrix. A pair is added only after its profiles exist and an integration run has passed; the legacy `hooks/el10` and `hooks/el9/8.6` material is not evidence of support.

Without `--os`, the OS is the only one the matrix lists for the requested minor; if several are listed, `--os` is required.

## 4. OS profile keys

| Key | Type | Required | Rule |
| --- | --- | --- | --- |
| `OS_ID` | scalar | yes | equals the file name |
| `OS_NAME` | scalar | yes | printable text |
| `OS_ARCH` | scalar | yes | lower-case token, for example `x86_64` |
| `OS_LIBDIR` | scalar | yes | `lib` or `lib64` |
| `OS_REPOSITORIES` | records | yes, non-empty | `id\|policy\|description`; policy `distribution` or `approved`; unique ids |
| `OS_PACKAGES` | records | yes, non-empty | `name\|class\|repo\|repo-basis\|need-basis\|for` (§4.1) |
| `OS_RUNTIME_LIBRARIES` | records | no | `name\|strategy\|repo\|provided-by\|note` (§4.2) |
| `OS_OBSERVATION_SOURCE` | scalar | if observations are listed | free text naming the observation |
| `OS_OBSERVED_PRESENT`, `OS_OBSERVED_ABSENT` | arrays | no | package names; a name may not be in both. A name counts as needed when it is a selected package or the runtime library of one. Declarations stay complete whatever the baseline has installed |
| `OS_TEST_BACKENDS` | records | no | `capability\|package\|executable\|note`: the disposable backend the integration harness starts for a contract capability (for example `redis\|redis\|redis-server`; Valkey on EL10). Never installed or started by the builder. One per capability; the capability must exist in the contract |
| `OS_PROTECTED_PACKAGES` | records | no | `package\|vendor\|note`: vendor packages the builder never installs, replaces, removes or links against (for example `cwp-php-libs`, O-24). P04 records their versions, `rpm -V` output and file hashes; P11A compares them after the run and treats an update between build and activation as drift. A protected package must not also be declared in `OS_PACKAGES` or `OS_RUNTIME_LIBRARIES` (exit 8) |
| `OS_OPEN_ITEMS` | records | no | `id\|status\|text` (§6) |

Records are array elements whose fields are separated by `|`. The field count is exact; empty fields are kept.

### 4.1 Packages

- `class`: `build-tool`, `devel-header`, `ext-dependency` or `private-decision`.
- `repo`: a declared repository id. Only `private-decision` packages use `-`, and they must use it: they have no approved source and always block the plan.
- `repo-basis`: `observed` or `assumed`. Every assignment is `assumed` until O-04 is answered.
- `need-basis`: `upstream` (required by the verified PHP release for a selected option or extension), `builder` (needed by the builder's own phases) or `dep-map` (documented in the dependency map, not re-verified) or `assumed` (no source yet).
- `for`: comma-separated tokens that say why the package is needed: `build`, `fetch`, `core`, `phpize`, `opt:--option` (selected only if that configure option is in the PHP profile), `ext:name` (selected only if that extension is required or conditional).

A package whose tokens are all unmet is not selected and appears under "Declared but not needed" with the reason. Selected packages are printed sorted by class, then by name (C collation).

### 4.2 Runtime libraries

`strategy` states, in order of preference: `distribution-rpm` (repository must have policy `distribution`), `approved-repo-rpm` (policy `approved`), `local-rpm` and `private` (no repository; `-`), or `pending` (open decision). `provided-by` must be a declared package; a runtime library is listed only when that package is selected. See [dependency-strategy.md](dependency-strategy.md).

## 5. PHP profile keys

| Key | Type | Required | Rule |
| --- | --- | --- | --- |
| `PHP_MINOR` | scalar | yes | equals the file name |
| `PHP_SUPPORTED_OS` | array | yes, non-empty | OS ids, unique; must include the matrix OS |
| `PHP_THREAD_SAFETY` | scalar | yes | `nts` only |
| `PHP_SOURCE_URL_PREFIX` | scalar | yes | `https://…/`; every manifest URL must start with it |
| `PHP_PREFIX` | scalar | yes | `/opt/alt/php-fpm<MAJOR><MINOR>/usr` (CWP contract) |
| `PHP_INI_DIR`, `PHP_INI_SCAN_DIR`, `PHP_FPM_CONF`, `PHP_FPM_POOL_DIR`, `PHP_FPM_USERS_DIR`, `PHP_SOCKET_DIR` | scalar | yes | normalized absolute paths inside `PHP_PREFIX` |
| `PHP_SERVICE` | scalar | yes | `php-fpm<MAJOR><MINOR>` |
| `PHP_UNIT_FILE` | scalar | yes | `/usr/lib/systemd/system/<service>.service` |
| `PHP_CONFIGURE_ARGS` | array | yes, non-empty | §5.1 |
| `PHP_UNSUPPORTED_OPTIONS` | records | no | `option\|reason`; unique |
| `PHP_EXTENSIONS` | records | yes, non-empty | §5.2 |
| `PHP_BUNDLED_LIBRARIES` | records | no | `name\|note` |
| `PHP_OPEN_ITEMS` | records | no | `id\|status\|text` (§6) |

### 5.1 Configure arguments

One argument per array element, kept in profile order. Each must be `--name` or `--name=value` with no whitespace. The validator rejects:

- prohibited options, whatever the profile says: external PCRE2, `--without-pcre-jit`, ZTS options under `nts`, any value under `/usr/local`, the legacy `opensslso` tree;
- options in `PHP_UNSUPPORTED_OPTIONS` (autoconf only warns about unknown options, so the builder must refuse them);
- conflicts: two arguments for the same feature, such as `--enable-x` and `--disable-x`, or the same `--with-x` twice;
- a missing or different required value: `--prefix`, `--with-config-file-path` and `--with-config-file-scan-dir` must equal the CWP paths, and `--enable-fpm` must be present.

Compiler and linker variables (`CFLAGS`, `LDFLAGS`, `LD_*`) are not configure arguments and are not accepted from profiles; the build environment is fixed by the builder.

### 5.2 Extensions

`name|build|requirement|version|source|pin|open`

- `build`: `builtin` (always compiled, takes no version, source or pin), `bundled` (php-src; `source` is the configure option that enables it, which must be in `PHP_CONFIGURE_ARGS`), `pecl` (`source` is `https://pecl.php.net/get/<name>-<version>.tgz`) or `git` (`source` is an HTTPS archive URL of a 40-hex commit).
- `requirement`: `required`, `conditional` (must reference an open item that states the condition) or `optional` (not selected).
- `pin`: `pending` or `sha256:<64 hex>`. A pending pin of a selected extension is a blocking item, so the plan is not complete until P07–P08 add the digests.
- `open`: comma-separated ids of declared open items, or `-`.

Memcache and Memcached are different extensions and are listed separately. Memcache stays `required` while Q-01 is open.

### 5.3 Requirements contract

`profiles/requirements/<os-id>-<minor>.sh` is required for every pair in the support matrix (a missing file is exit `8`). It is maintained by the operator, independently of the implementation profiles, so that an edit of the OS or PHP profile alone cannot drop a required capability.

| Key | Type | Required | Rule |
| --- | --- | --- | --- |
| `REQ_OS` | scalar | yes | equals the target OS id |
| `REQ_PHP_MINOR` | scalar | yes | equals the target minor version |
| `REQ_CAPABILITIES` | records | yes, non-empty | `capability\|requirement\|extensions\|configure\|packages\|runtime\|basis` |

- `capability`: unique lower-case name, for example `postgresql`. `requirement`: `required` or `conditional`. `basis`: non-empty, naming the acceptance criteria and operator decisions.
- `extensions`, `configure`, `packages`, `runtime`: comma-separated lists, `-` for none; at least one is not `-`. Configure arguments are exact array elements (`--with-pdo-mysql=mysqlnd`).

The resolver checks, generically and without knowing any extension or package name, that the profiles satisfy every capability:

| Contract entry | Must hold in the profiles |
| --- | --- |
| extension | declared in `PHP_EXTENSIONS`; `required` for a required capability, `required` or `conditional` for a conditional one |
| configure argument | listed in `PHP_CONFIGURE_ARGS` (repeats are already conflicts, §5.1) |
| build package | declared in `OS_PACKAGES` and selected |
| runtime library | declared in `OS_RUNTIME_LIBRARIES` and selected (its providing package is selected) |

So removing `pdo_pgsql` completely from the PHP profile, removing `libpq-devel` and `libpq`, or only `libpq`, from the OS profile is rejected with exit `8`. Removing or weakening a capability requires a change of the contract itself, which is an operator decision to be recorded in its basis and in the pull request. The plan prints the contract with each capability; "declared by the profiles" never means verified on a host.

## 6. Open items

`id|status|text`, with ids such as `Q-01`, `D-1` or `O-04` (one to three capitals, dash, one to three digits), unique across both profiles. `status` is `blocking` (the plan is not complete), `pending` (a documented default applies, or the item is not yet resolved but does not block on its own), `observation` (operator observation outstanding) or `confirmed` (operator observation recorded as evidence, with its limits stated in the text). The plan prints them in separate sections; it never reports a pending item as resolved.

## 7. Version manifest

```text
# comment, including provenance
8.5.14 <sha256> https://www.php.net/distributions/php-8.5.14.tar.xz
```

Exactly three fields: version, sha256, URL. Rejected:

- a malformed version, or one that does not belong to the file's minor;
- a duplicate version;
- a sha256 that is not 64 lower-case hex digits, a placeholder (one character repeated, such as all zeros), or a digest already used by another version;
- a URL that is not plain `https://` (host, optional port and path only: no user information, query, fragment, percent escapes, dot segments or empty segments), whose archive name does not match the version, that is already used by another version, or that is not below `PHP_SOURCE_URL_PREFIX`;
- an empty manifest.

A version resolves only when listed exactly. The plan never contacts upstream and never chooses a newer release. Each entry must record its provenance in a comment: where the digest was published, the date, and how the archive was checked. A digest is never invented: if it cannot be obtained from the publisher, the version is not added.

## 8. Error behaviour and exit codes

All diagnostics go to standard error as `build.sh: <file>:<line>: <message>` (or without a line for whole-file rules); the plan goes to standard output only on success. The first error stops resolution, before anything is printed.

| Exit | Meaning |
| --- | --- |
| `0` | success |
| `1` | usage error, or a command that is not available yet |
| `7` | not resolvable: unknown or malformed version, unsupported OS/PHP pair, ambiguous OS |
| `8` | invalid profile data: parser, ownership, field, validation or consistency error |

Codes 7 and 8 extend the 0–6 table of [standalone-builder.md §2](standalone-builder.md#2-command-line-interface).

## 9. Compatibility and change rules

- Adding a key requires a parser key-list change in `lib/resolve.sh`, a test, and an update of this document. Unknown keys are never ignored.
- Adding a PHP minor or OS means adding its profile files, a matrix line, tests, and an integration run before release (architecture §7). No core logic should depend on a specific OS or minor version beyond the CWP naming patterns above.
- Changing the reviewed plan output requires regenerating `tests/fixtures/plan/el9-8.5.14.txt` and reviewing the diff (see CONTRIBUTING).
- Profiles must stay compatible with Bash 5.1 (AlmaLinux 9), even though they are only parsed.
