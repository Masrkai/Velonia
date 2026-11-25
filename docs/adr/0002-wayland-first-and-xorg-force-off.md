# 0002. Wayland-First, X.Org Forcibly Off

- **Status:** Accepted
- **Date:** 2023-10-11
- **Updated:** 2026-11-01

## Context

Desktop environments on modern laptops (running KDE Plasma 6 on Wayland with NVIDIA/Intel/AMD graphics) perform best under native Wayland compositing. However, various modular imports or third-party packages can implicitly re-enable X11 services (`services.xserver.enable`), causing session confusion or fallback to legacy X sessions.

## Decision

We enforce Wayland-first operation by explicitly forcing X.Org off using `lib.mkForce false`:
```nix
services.xserver.enable = lib.mkForce false;
```
Xwayland remains enabled for legacy applications, and tear-free rendering is handled at the display compositor/screen section level rather than global `forceFullCompositionPipeline`.

## Alternatives Considered

- **Default X11 with Wayland Session Option**: Rejected because accidental fallback or module leakage re-enables unwanted X11 components.
- **Pure Wayland without Xwayland**: Impractical due to non-Wayland-native applications in daily use.

## Consequences

- **Pros**: Guaranteed clean Wayland session start; no accidental X11 fallback; superior touchpad gestures and multi-monitor scaling.
- **Cons**: Legacy applications depend entirely on Xwayland compatibility.
