# Claude handoff after PR #1 · 2026-12-21

Start from an updated main including this file. PR #1 merged as a920cee1ce4406d016efdfa084ce92c848dab846. It delivered the P01 static audit and design only. Read [the roadmap](roadmap.md) and its linked architecture and testing documents before making changes.

## Next development step

P02 is test tooling and policy checks. Begin with failing policy fixtures in a temporary directory, prove each violation is caught and a clean sample passes, then implement the checks. Follow the roadmap for pinned ShellCheck, shfmt, Bats and helpers, tests/run.sh, L1 checks and contributor notes. Include forbidden CWP conf/hook dependencies, ldconfig and insecure downloads. Keep the legacy ShellCheck baseline informational. Run locally and report commands, results and gaps. Any optional GitHub workflow must be manual dispatch only. P01 reported bash -n only, without ShellCheck or Bats.

Keep V1 read-only VPS observations separate from P02. See [CWP compatibility](architecture/cwp-compatibility.md) §6 before P03. Keep open decisions such as Memcache Q-01 explicit.

## AlmaLinux 9 lab observations

The operator prepared a disposable minimal EL9 VPS with CWP panel PHP. Do not assume a prior selector build supplied dependencies or generated php85.conf. At the last reported rpm query, gcc, gcc-c++, make, autoconf, automake and pkgconf-pkg-config were present. libtool, bison, re2c and cmake were absent. This is a point-in-time observation. Determine actual phase requirements independently.

The historical PCRE2 incident involved a build without JIT under /usr/local/lib and PHP startup failure. LD_PRELOAD was a diagnostic workaround. Preserve library isolation and verify both CLI and FPM runtime linkage and JIT in later integration work.

## Separate operational context for future CWP drift checks

A newsletter stalled while Postfix logged local SMTPS message rate warnings. The observed client limit was 500 per 3600s. Sending resumed after restoring 8000 and reloading Postfix. The sender-domain quota in cbpolicyd is a separate control. These numbers belong to one host. The process that rewrote the settings was not traced.

For incoming Mautic bounces, distinguish outgoing envelope senders from incoming recipients of the form bounces+bounce_TOKEN@example.org. Postfix virtual_transport was lmtp:unix:private/dovecot-lmtp and delivery logs confirmed LMTP. The master.cf dovecot pipe was outside that observed path. A Saved reply alone does not establish INBOX placement or Mautic processing.

The effective LMTP settings included recipient_delimiter = +, lda_mailbox_autocreate = no, lda_mailbox_autosubscribe = yes and lmtp_save_to_detail_mailbox = yes. The last setting targeted a folder per extension. The recommended value for this host was no, subject to other users' plus-folder needs. Reload and final INBOX placement remain unverified. Separate 450 hostname rejections occurred before queue admission.

For follow-up, compare effective settings against a per-host baseline, verify the destination of a fresh bounce and confirm Mautic ingestion. Keep mail configuration changes outside the PHP builder. Do not include production addresses, tokens or credentials in fixtures.
