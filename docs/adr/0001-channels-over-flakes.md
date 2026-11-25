# 0001. Channels, Not Flakes

- **Status:** Accepted
- **Date:** 2023-10-11
- **Updated:** 2026-11-01

## Context

Nix Flakes introduced pinned inputs (`flake.lock`), strict dependency graphs, and reproducible outputs. However, managing flakes across multiple laptops (Dell G15, IdeaPad 5, ThinkPad T14) with shifting development workloads introduced friction: lockfile churn, registry drift, and debugging flake evaluation errors mid-rebuild.

## Decision

We use standard Nix channels (`nixos`, `unstable`, `home-manager`) rather than flakes for system configuration management. Day-to-day updates are handled through a unified shell helper (`update`) that wraps channel updates and `nixos-rebuild switch --upgrade`.

## Alternatives Considered

- **Nix Flakes**: Rejected for daily-driver multi-machine setups due to lockfile maintenance overhead and friction with local mutable overlays/submodules.
- **Pure Pinning without Flakes**: Too manual and error-prone compared to standard channels.

## Consequences

- **Pros**: Simplified multi-machine workflow; no lockfile management required; fast channel updates.
- **Cons**: Lack of strict input pinning per build (mitigated by consistent channel release dates).
