# 0004. Python Interpreter at `lib.lowPrio`

- **Status:** Accepted
- **Date:** 2023-10-11
- **Updated:** 2026-11-01

## Context

Installing system-wide Python environments and libraries via NixOS environment packages often causes `python` or site-packages to shadow or conflict with local project virtual environments (`venv`, `poetry`, `conda`).

## Decision

The system Python environment and packages are installed with `lib.lowPrio` so they never shadow user-space project virtualenvs. Nix-provided interpreters remain globally available in the `$PATH` without hijacking `python` resolution in development directories.

## Alternatives Considered

- **No System Python**: Rejected because having core python tooling available globally for quick scripts is convenient.
- **Default Priority System Python**: Rejected due to constant conflicts with development virtual environments.

## Consequences

- **Pros**: Local project virtualenvs take precedence; global tools remain accessible without path collision.
- **Cons**: System-wide python packages are deprioritized in package resolution.
