# Architectural Decision Records (ADRs)

This directory contains the Architectural Decision Records (ADRs) for **Velonia**, our personal NixOS daily-driver configuration. 

When a design choice departs from upstream defaults or requires a deliberate trade-off, it is documented here with its context, alternatives considered, and consequences. This ensures that architectural intent remains clear across machines, git commits, and future updates.

## Index

| ID | Title | Status | Date |
|:---|:---|:---|:---|
| [0001](adr/0001-channels-over-flakes.md) | Channels, Not Flakes | Accepted | 2023-10-11 |
| [0002](adr/0002-wayland-first-and-xorg-force-off.md) | Wayland-First, X.Org Forcibly Off | Accepted | 2023-10-11 |
| [0003](adr/0003-keepassxc-over-kwallet.md) | KeePassXC over KWallet for Secret Service | Accepted | 2023-10-11 |
| [0004](adr/0004-python-low-priority-interpreter.md) | Python Interpreter at `lib.lowPrio` | Accepted | 2023-10-11 |
| [0005](adr/0005-laptop-build-resource-limits.md) | Build Core and Parallel Job Limits | Accepted | 2023-10-11 |
