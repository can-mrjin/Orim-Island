# Security Policy

## Local-First Design

Orim Island processes AI coding agent hooks and transcripts locally on your machine using Unix domain sockets (macOS) and user-scoped named pipes (Windows). It does not upload prompts, diffs, or telemetry to any external service.

## Reporting a Vulnerability

If you discover a security issue (for example, socket/pipe permission bypass, command injection in hook scripts, or unsafe remote installer behavior), please **do not** open a public issue.

Instead, report it privately via GitHub Security Advisories on [can-mrjin/Orim-Island](https://github.com/can-mrjin/Orim-Island/security/advisories/new) with:

- Affected platform and version
- Minimal reproduction steps
- Potential impact and suggested fix (if any)

We will acknowledge receipt and coordinate a fix before public disclosure.
