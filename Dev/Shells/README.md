# Ad-hoc dev shells

Standalone `nix-shell` expressions. They are not imported by `configuration.nix` and do not use the `ztop.nix` convention.

Run these commands from the repository root (`/etc/nixos`):

| Shell | Purpose | Command |
|:--|:--|:--|
| `julia.nix` | Julia with an FHS wrapper and `nix-ld` for native Julia packages | `nix-shell Dev/Shells/julia.nix` |
| `jupyter_notebook.nix` | Jupyter/UV environment that creates `.venv` and registers `ipykernel` | `nix-shell Dev/Shells/jupyter_notebook.nix` |
| `rvc_shell.nix` | RVC Python environment pinned to `nixos-24.05` via `fetchTarball` | `nix-shell Dev/Shells/rvc_shell.nix` |

`rvc_shell.nix` fetches its nixpkgs tarball during evaluation, so the first entry needs network access.
