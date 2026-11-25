# 0005. Build Core and Parallel Job Limits

- **Status:** Accepted
- **Date:** 2023-10-11
- **Updated:** 2026-11-01

## Context

Building large Nix packages (especially AI/ML libraries, LLM runtimes, and large toolchains like clang/rustc) on laptops with finite RAM (16GB–32GB) frequently leads to Out-Of-Memory (OOM) crashes and system lockups when parallelism is unbounded.

## Decision

Nix daemon build settings are capped at 12 cores and 4 parallel jobs (`nix-system.nix`):
```nix
nix.settings.max-jobs = 4;
nix.settings.cores = 12;
```

## Alternatives Considered

- **Unbounded Parallelism**: Rejected because compiling heavy C++/CUDA derivations causes frequent OOM kills on laptops.
- **Strict Single-Job Builds**: Rejected as unnecessarily slow for smaller packages.

## Consequences

- **Pros**: Stable, predictable system builds without OOM crashes during daily-driver use.
- **Cons**: Slightly longer compilation times for heavy packages.
