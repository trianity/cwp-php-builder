# CWP PHP Builder

An independent project to build and upgrade PHP-FPM for websites and applications hosted on **Control Web Panel (CWP)** servers. The first target is **PHP 8.5 on AlmaLinux 9 (x86_64)**.

> [!WARNING]
> **Under development.** There is no production-ready installer yet. The scripts in `builders/` and `hooks/` are historical reference material. Do not run them on a live server.

## Why this project exists

A PHP build can succeed even when the compiler, linker and running process each use a different version of the same library.

On one CWP host, a small test program compiled against PCRE2 **10.39** headers, linked against the distribution’s **10.40** library and loaded **10.45** at runtime. It ran successfully even with that mismatch. Clearing the build environment did not change the result.

This matters because application PHP, command-line workers and the control panel can share libraries. Replacing a library while building PHP for one website can affect other services the next time they start.

## What the builder is designed to do

- Verify which headers and libraries a build actually uses, including those loaded at runtime.
- Use PHP’s bundled PCRE2 with JIT and the distribution’s OpenSSL 3 libraries.
- Build and test a candidate separately while the existing PHP-FPM service continues to run.
- Preserve CWP user pools, socket paths and local configuration without replacing the panel’s own PHP installation.
- Let operators schedule activation, verify FastCGI responses and roll back to a previously validated build if necessary.

These are design goals. The [roadmap](docs/roadmap.md) and [acceptance criteria](docs/testing/acceptance-criteria.md) describe how each will be tested.

## Who should use it

The project is intended for Linux administrators, hosting operators and developers who maintain CWP servers. At this stage, use a disposable virtual machine to evaluate the project. Other operating systems, architectures and PHP versions remain unverified.

This project is independent of the CWP vendor. Compatibility with a particular CWP release or server configuration is not guaranteed.

## Run the development checks

From the repository root on Linux x86_64, run the following as an unprivileged user. The first command downloads pinned development tools into `.tools/`.

```bash
tests/tools/fetch-tools.sh
tests/run.sh
```

These checks exercise the repository’s tooling and tests. They do not install PHP or certify a server for deployment.

See the [contributing guide](CONTRIBUTING.md), [CWP compatibility notes](docs/architecture/cwp-compatibility.md) and [EL9 integration test plan](docs/testing/el9-integration.md). Remove credentials, customer data and production configuration details before sharing logs or examples.

## Use at your own risk

This software is provided as is, without warranty. You are responsible for reviewing the code, testing it in your environment and maintaining a recovery plan. Changes to PHP or shared libraries can interrupt websites, background jobs and control panel access. Before testing changes on a server, verify that you can restore its backup and access its console independently of CWP.
