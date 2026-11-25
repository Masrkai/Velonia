# 0003. KeePassXC over KWallet for Secret Service

- **Status:** Accepted
- **Date:** 2023-10-11
- **Updated:** 2026-11-01

## Context

Desktop applications require secure secret storage adhering to the `org.freedesktop.secrets` D-Bus specification. KDE Plasma defaults to KWallet, which manages passwords in custom encrypted wallet files tied to user login sessions.

## Decision

We disable KWallet PAM integration and configure **KeePassXC** as the primary `org.freedesktop.secrets` D-Bus secret provider on supported hardware (`Services/SSI.nix`).

## Alternatives Considered

- **KWallet + KWallet PAM**: Rejected to avoid maintaining a separate password database alongside KeePassXC.
- **GNOME Keyring**: Rejected as heavier and less aligned with cross-desktop preference.

## Consequences

- **Pros**: Single secret store (`.kdbx` database file), cross-platform compatibility, easy offline backup.
- **Cons**: Requires KeePassXC running and unlocked for application secret requests.
