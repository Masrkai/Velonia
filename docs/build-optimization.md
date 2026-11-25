# What makes `nixos-rebuild switch` slow, and how to cut build time and closure size on NixOS 26.05 with channels

*Research date: 20 Nov 2026, from NixOS Discourse, the NixOS Wiki, Nix, nixpkgs and Home Manager release notes and docs, nixpkgs commits, and the Nix manual. (judgment) marks my own synthesis rather than a measured result. (verify) marks something I could not confirm for 26.05.*

## 0. Scope and target snapshot

This report assumes the following setup:

- System-wide configuration uses standard Nix channels: `nixos` (stable), `nixos-unstable`, and `home-manager`. There is no system flake and no `flake.lock`, which avoids lockfile churn and per-machine lock drift.
- Flakes stay disabled system-wide. External flakes are consumed ad hoc by fetching their sources with `builtins` fetchers (section 7).

| Item | Status as of this report |
|---|---|
| NixOS / Nixpkgs | 26.05 "Yarara", released 30 May 2026; security and bug fixes promised through 31 Dec 2026 |
| Next release | 26.11 (several removals scheduled, see section 2) |
| Home Manager channel | `release-26.05` (branches track NixOS releases and get fixes, usually not new modules) |
| Nix (CppNix) | 2.35.0 was released 22 Jun 2026, after 26.05 shipped, so the default `nix` in 26.05 is probably older (verify with `nix --version`) |
| 26.05 scale | 85 new modules, 1,547 new options, 25 removed modules, 355 removed options |
| Toolchain | GCC 14 to 15, glibc 2.42, Node 24 LTS |
| Boot | systemd-based stage 1 initrd is now the default; the scripted initrd is deprecated and slated for removal in 26.11 |

Channel setup used throughout (all as root, because `nixos-rebuild` uses root's channels):

```bash
sudo nix-channel --add https://channels.nixos.org/nixos-26.05 nixos
sudo nix-channel --add https://channels.nixos.org/nixos-unstable nixos-unstable
sudo nix-channel --add https://github.com/nix-community/home-manager/archive/release-26.05.tar.gz home-manager
sudo nix-channel --update
```

## 1. TL;DR

`nixos-rebuild switch` is three costs stacked together, and channels add a fourth source of delay, the channel update itself.

| Phase | What happens | Typical culprits | Biggest levers |
|---|---|---|---|
| 1. Evaluation | Nix evaluates `configuration.nix`, the NixOS modules, Home Manager and any extra package sets. Single-threaded. | Growing module/option count, several nixpkgs instances (each `import <nixos-unstable> {}` is one), heavy packages, IFD, eval-time fetchers, Home Manager | One shared unstable import, `useGlobalPkgs`, eval profiler, newer Nix/Lix |
| 2. Build / substitute | Download from cache or compile locally | Cache misses from overlays, `overrideAttrs`, `stdenv` changes, `-small` channels, mixed stable/unstable sets; non-cacheable steps like `man-cache` | Keep overlays small, stay on large channels, disable man cache, tune `max-jobs`/`cores`, remote builders |
| 3. Activation | `switch-to-configuration` restarts or reloads units | Many changed units, mount changes, stuck units | `test`/`dry-activate`; `boot` for risky changes |
| Channel update | `nix-channel --update` moves each channel to the newest verified commit | Big downloads, a channel jump that breaks your config, channels updated out of step | Update all channels together, know `nix-channel --rollback` (section 3.3) |

For size, measure the closure of `/run/current-system`; `/nix/store` also holds garbage nobody references. Most savings come from docs, default packages, locales, firmware and large packages, then GC (including old channel generations), store optimisation and boot-generation limits.

Always start by finding out which phase is slow (section 4).

## 2. What is specific to 26.05

### 2.1 Evaluation keeps getting heavier

Option counts rose from 3,373 (15.09) to 28,444 (25.05) per a Discourse analysis, and 26.05 added 1,547 more options net of removals. The 2019 measurement by Infinisil found that module count matters more than options per module, because every module file is parsed and its `enable`-style options evaluated even when unused. Work on a minimal module list and conditional imports (RFC 0022, nixpkgs PRs #401751 and #399527) was still in progress when discussed in mid-2025 (verify whether any landed in 26.05). Expect a plain 26.05 eval to be somewhat slower than 25.11 on the same hardware (judgment, from the trend).

### 2.2 `nixpkgs.config` can take `lib`

26.05 release notes: `nixpkgs.config` (or the `config` argument to `import nixpkgs`) now accepts a `lib` argument as well as `pkgs`. Using `lib` avoids depending on the `pkgs` fixed point, which the notes say is faster and avoids infinite-recursion errors. Switch `pkgs.lib.licenses` inside `nixpkgs.config` to `{ lib, ... }:`. For configs that must also work on 25.11, the notes suggest `{ pkgs, lib ? pkgs.lib, ... }:`. This matters for channels because the same `config` is typically passed to the extra `import <nixos-unstable> { ... }`.

### 2.3 systemd initrd is the default

- The scripted initrd is deprecated and scheduled for removal in 26.11.
- Reports flag LUKS and headless-unlock setups as the place to read the notes carefully before rebooting (a Clan release post echoes this).
- Size impact on `/boot` is not documented in what I found; measure it after the first switch (verify). Earlier reports show initrds of 100+ MB with GPU drivers.

### 2.4 Activation changes

- The Rust `switch-to-configuration-ng` is the only implementation (the Perl one was removed in 2025), so the old Perl `update-users-groups` slowdowns do not apply.
- 26.05 deprecates reloading or restarting systemd units from NixOS activation scripts, with removal in 26.11. Convert custom `system.activationScripts` that call `systemctl` into systemd services now.
- A Clan release post lists D-Bus moving to dbus-broker, with one expected-failure activation followed by a reboot. Treat the first 26.05 switch as one to follow with a reboot.

### 2.5 Toolchain bump affects local builds

GCC 15 and glibc 2.42 mean the binary cache is built with the new toolchain, so your own overrides may now fail or need patches (GCC 15 has backward-incompatible changes, per the release notes). Every overlay you keep is both a cache-miss source and a compatibility risk.

### 2.6 Smaller changes that touch a channel setup

- The man-page cache option was renamed: `documentation.man.generateCaches` to `documentation.man.cache.enable` (nixpkgs PR #488395, reflected on the wiki in April 2026). A commit shows the old name kept as a rename alias (verify it is in your 26.05 revision). Home Manager still uses `programs.man.generateCaches`.
- 26.05 added `system.nix` as an alternative entry point to `configuration.nix` that configures NixOS without `nix-channel`, together with the option `nix.channel.enable`. You are staying on channels, so you can ignore both, but section 8 mentions it as an off-ramp.
- Nix 2.35 (June 2026) copies flake sources to the store lazily and unpacks nixpkgs tarballs about twice as fast. Most of that targets flake fetching, so a channel-based system gains little. It may speed up ad-hoc fetches (verify).

## 3. Where the time goes

### 3.1 Phase 1: Evaluation

Evaluation is single-threaded; a forum reply notes 40 s is not unusual and one config reportedly takes 6 minutes. Channels have no evaluation cache; I believe the eval cache exists only for flake evaluation, so every `nixos-rebuild` evaluates from scratch (judgment).

| Cause | Evidence | Effect |
|---|---|---|
| Several nixpkgs instances | Flake users cut 3 to 4 min to ~2 min by making inputs share one nixpkgs; the mechanism applies to channels too | Each `import <nixos-unstable> {}` or stray `import <nixpkgs> {}` instantiates another package set (judgment on cost) |
| Patched nixpkgs copies | One user removed `applyPatch` (~30 s) and extra branches, reaching ~1 m 15 s total | A patched copy of nixpkgs is evaluated on top of the stock one |
| One huge package in the set | `haskell-language-server` took ~8.5 s to evaluate vs ~0.6 s for `pkgs.hello`; ~10% of one user's eval | Moving it to a `nix profile` cut system eval |
| Home Manager as a NixOS module | Slow-HM thread; one user reported Lix cut HM eval from ~1 min to seconds (anecdote) | Large extra module tree |
| Import From Derivation | Nix manual: the evaluator is sequential, so it finds store paths to realise one at a time | Builds serialise into evaluation |
| Eval-time fetchers | `builtins.fetchTarball`, `fetchGit` and friends run while evaluating (see section 7) | The first fetch blocks evaluation; unpinned fetches can hit the network repeatedly |

Memory: Nix 2.30 reportedly cut whole-nixpkgs eval memory by about 25%.

### 3.2 Phase 2: Build and substitution

Local compiling means no configured substituter has that exact output.

1. Overlays and `overrideAttrs` invalidate everything downstream. One thread had a keyboard-layout overlay rebuild mutter, gnome-shell and more; the advice was to avoid overlays or use `system.replaceRuntimeDependencies` (with correctness caveats).
2. `stdenv` overrides rebuild the world, including bootstrap tools.
3. `-small` channels update before Hydra builds everything, so more compiles locally; large channels wait for the full build.
4. Mixed stable and unstable sets: a forum answer warns that when sets fall out of sync you can get problems with GUI applications and local servers, and advises keeping graphics-related packages on one set.
5. Substituters removed or misconfigured: check `nix show-config | grep -E 'substituters|trusted-public-keys'`.
6. `man-cache`: minutes-long builds after trivial changes, regenerated on every `environment.systemPackages` change; some programs (fish named) enable it by default.

Parallelism (Nix manual): `max-jobs` is the number of concurrent derivations (`0` means no local builds); `cores` is cores per derivation; load is roughly `max-jobs × cores`, and oversubscription degrades performance.

### 3.3 Channel mechanics that cost time

- `nix-channel --update` moves each channel to the newest verified commit; nothing is pinned to a revision, and the system stays at the revision of the last update until you update again.
- `nixos-rebuild --upgrade` updates the root user's `nixos` channel, plus root channels that contain a file named `.update-on-nixos-rebuild`. nixpkgs channel tarballs include it, so nixpkgs channels are updated; whether the Home Manager channel is, was unclear in the thread (verify). `--upgrade-all` updates all of root's channels.
- Root and each user have separate channel lists. `nixos-rebuild` uses root's. A plain `nix-channel --update` without sudo only touches your own list.
- A channel update can move you to a commit where your configuration no longer builds (reported for `nixos-unstable` when Hydra was stuck). `nix-channel --rollback` undoes the last update; one user had to roll back twice after updating twice by habit.
- The channel name must match your Home Manager branch: `nixos-26.05` with `release-26.05`. Updating one without the other gives a mismatched pair (judgment).

### 3.4 Phase 3: Activation

- Unit restarts dominate no-op switches: one report shows ~4 s to build but 1 m 40 s at "restarting sysinit-reactivation.target".
- Changed `fileSystems` can trigger mount-unit restarts and a loop; the workaround was `nixos-rebuild boot` plus reboot.
- Find slow units with `systemd-analyze` or `systemctl list-units` during the switch.

## 4. Diagnose first

Split the phases so you know which one hurts. These commands use the classic tools, so they work with flakes disabled:

```bash
# Phase 1 only: evaluation, no builds (root's channels, as nixos-rebuild uses)
time sudo nix-instantiate '<nixpkgs/nixos>' -A system \
  -I nixos-config=/etc/nixos/configuration.nix

# Phases 1+2: build, don't activate
time sudo nixos-rebuild build

# Show what would restart
sudo nixos-rebuild dry-activate

# Activate without changing the boot default
sudo nixos-rebuild test
```

(`<nixpkgs/nixos>` resolving to root's `nixos` channel is the NixOS default `NIX_PATH`; verify on your machine.)

Eval flamegraph (the `eval-profiler` setting comes from a Discourse profiling thread that used `nix eval`; check it exists in your Nix, verify):

```bash
sudo nix-instantiate '<nixpkgs/nixos>' -A system \
  -I nixos-config=/etc/nixos/configuration.nix \
  --option eval-profiler flamegraph --option eval-profile-file host
flamegraph.pl host > host.svg
```

Statistics:

```bash
NIX_SHOW_STATS=1 NIX_SHOW_STATS_PATH=stats.json \
  sudo --preserve-env=NIX_SHOW_STATS,NIX_SHOW_STATS_PATH \
  nix-instantiate '<nixpkgs/nixos>' -A system
jq . stats.json          # e.g. .nrThunks, .gc.totalBytes, cpuTime
```

Add `NIX_COUNT_CALLS=1` for function-call counts. The NixOS Wiki page "Nix Evaluation Performance" explains thunks and these variables, though parts are still marked TODO.

Other checks: `nom` (nix-output-monitor) to see what is building and why; `nix-channel --list` and `sudo nix-channel --list` to compare user and root lists; `nixos-version` to read the channel revision; `systemd-analyze blame` for activation.

## 5. Home Manager with channels

Home Manager can be used as a NixOS module, standalone, or both (HM manual). With channels, the manual's recommended route for the NixOS module is a Home Manager channel added to the root user.

### 5.1 Module versus standalone

| | NixOS module (`<home-manager/nixos>`) | Standalone (`home-manager` tool) |
|---|---|---|
| Channel needed | `home-manager` in root's list | `home-manager` in the user's own list (a second channel list to keep in step) |
| Command | `sudo nixos-rebuild switch` | `home-manager switch` |
| Root for a dotfile change | Yes | No |
| Evaluates the NixOS module tree | Yes, every time | No |
| System activation on every HM edit | Yes (phase 3) | No |
| System and user move in lockstep | Yes | No |
| Drift risk across machines | One channel set per machine | Two channel lists per machine (root and user) |

The forum consensus is that standalone does not change nixpkgs evaluation cost much, because both paths need nixpkgs. My reading (judgment): on dotfile-only edits, standalone Home Manager skips NixOS evaluation and system activation and needs no root. For a channels-only setup the extra per-user channel list is a real cost, so on a NixOS host I would pick the module and reserve standalone for non-NixOS machines.

### 5.2 Rules for channel-based Home Manager

1. Match branches: `nixos-26.05` with `release-26.05`. Update both channels together.
2. Import the module once, from root's channel: `imports = [ <home-manager/nixos> ];`. The HM manual also shows a channel-free variant that fetches the tarball directly with `builtins.fetchTarball`; it works, but unpinned it refetches on a timer (section 7.4).
3. Set `home-manager.useGlobalPkgs = true` so Home Manager reuses the system `pkgs` instead of instantiating another. With it, set `nixpkgs.config` and `nixpkgs.overlays` only in the NixOS config; HM warns that setting them in both will stop working.
4. Set `home-manager.useUserPackages = true` and, to avoid file-collision failures on the first switch, `home-manager.backupFileExtension = "backup"` (seen in a user's working config; verify the option on your HM revision).
5. Set `home.stateVersion = "26.05"` once and do not bump it just to update Home Manager.
6. Keep heavy, rarely changed dev tooling out of the system closure (the `haskell-language-server` case): put it in a dev shell or `nix profile`.
7. Disable the man cache on both sides if unused: `documentation.man.cache.enable = false` (NixOS) and `programs.man.generateCaches = false` (Home Manager). The wiki notes the NixOS option does not cover HM-installed programs.

## 6. Using unstable next to stable

Both channels are expanded through `NIX_PATH`, so `<nixos-unstable>` resolves to the root channel of that name. The Wiki FAQ pattern is `import <nixos-unstable> {}`, with `config = { allowUnfree = true; }` when you need unfree packages.

Eval and size cost grow with each instantiation, so define it once and pass it around (judgment):

```nix
# /etc/nixos/unstable.nix
{ config, ... }:
{
  _module.args.unstable = import <nixos-unstable> {
    config = config.nixpkgs.config;   # reuse allowUnfree etc. (verify no recursion on your config)
  };
}
```

Then take `unstable` as a module argument wherever you need it. Guidelines:

- Use unstable only for leaf packages; a forum answer recommends keeping GUI and graphics-driver packages on the stable set.
- Each unstable package brings its own dependency closure when versions differ, which adds to `/nix/store` and to build/download time (judgment).
- A stable module importing an unstable module path can hit infinite recursion; one user fixed it by importing from the input path instead of `pkgs.unstable.path` (that report used flakes, the mechanism is general).

## 7. Consuming external flakes ad hoc, without enabling flakes

### 7.1 What works with flakes disabled

| Tool | Works without flakes? | Notes |
|---|---|---|
| `builtins.fetchTarball`, `fetchGit`, `fetchurl` | Yes | Stable fetchers; pin with `sha256` (tarball) or `rev` (git) |
| `builtins.fetchTree` with an attribute set | Only with the `fetch-tree` experimental feature (split out of flakes in Nix 2.19) | A string argument requires `flakes` (source: Nix `fetchTree.cc`) |
| `builtins.getFlake` | Part of the flakes feature since Nix 2.4 (verify gating on your Nix) | A forum answer calls it impractical without input overrides (nix issue #9154), and a known bug makes it behave differently from real flake inputs |
| `flake-compat` | Yes | Evaluates a flake's outputs with plain Nix; fetch it with `fetchTarball` too |
| Plain `import` of a repo's `default.nix` | Yes | Many projects ship one; use it when present |

Given the rule that flakes stay off, the practical choice is `fetchTarball` or `fetchGit` plus either a direct `import` or `flake-compat`.

### 7.2 Pattern

Keep every external pin in one file, so the sources are visible in one place and shared by all machines (section 8):

```nix
# /etc/nixos/pins.nix
{
  flake-compat = builtins.fetchTarball {
    url = "https://github.com/edolstra/flake-compat/archive/<rev>.tar.gz";
    sha256 = "<sha256>";
  };
  some-tool = builtins.fetchTarball {
    url = "https://github.com/<owner>/<repo>/archive/<rev>.tar.gz";
    sha256 = "<sha256>";
  };
}
```

Get a hash with `nix-prefetch-url --unpack <url>` (general knowledge; verify the flag on your Nix).

Using a flake-only repo:

```nix
{ pkgs, ... }:
let
  pins = import ./pins.nix;
  someTool = (import pins.flake-compat { src = pins.some-tool; }).defaultNix;
in
{
  # Preferred: apply the flake's overlay, so it builds with YOUR nixpkgs
  nixpkgs.overlays = [ someTool.overlays.default ];

  # Alternative: consume a prebuilt package. This uses the flake's own locked nixpkgs.
  # environment.systemPackages = [ someTool.packages.${pkgs.stdenv.hostPlatform.system}.default ];
}
```

(`defaultNix` is flake-compat's documented output attribute; verify against the revision you pin.)

### 7.3 Overlay or package?

A forum comment points out that overlays are designed to be consumed regardless of the upstream flake's nixpkgs. `flake-compat` uses the flake's own `flake.lock`, so `packages.<system>.<name>` is built from the flake's locked nixpkgs, not yours. My reading of the consequences (judgment):

| Consume | Which nixpkgs builds it | Eval cost | Closure size | Cache hits |
|---|---|---|---|---|
| `overlays.default` or `nixosModules` | Yours (channel) | Low | Shares your libraries | Rebuilds only that package and dependents |
| `packages.<system>.<name>` | The flake's locked one | Extra nixpkgs instance | Can duplicate glibc and friends | Good if the flake's cache is configured, otherwise a local build |

### 7.4 Costs of eval-time fetching

- Builtin fetchers run during evaluation, sequentially, which is the same serial-evaluation property that makes IFD slow. A fixed-output derivation such as `pkgs.fetchFromGitHub` runs at build time instead (judgment).
- An unpinned `fetchTarball` (no `sha256`) is re-fetched after the tarball TTL expires, so evaluation can hit the network on later rebuilds (verify the TTL on your Nix). With `sha256`, a later evaluation is a store lookup.
- `fetchGit` is not reproducible in all cases; the gitignore.nix author documents at least one reproducibility problem and notes that a built-in fetcher has no pinned implementation.
- Fetched code runs with root during `nixos-rebuild`; pin the hash and review what you pin (judgment).
- In pure evaluation mode, unpinned fetches fail; on a classic channel setup evaluation is impure, so they succeed silently. Pin anyway.

## 8. Multi-machine consistency without lockfiles

Channels give "same channel name on every machine", not "same commit on every machine".

- Each machine sits at the revision of its last `nix-channel --update`. Packages stay at that revision until the channel is updated (a forum answer shows Firefox stuck at an older version until `--upgrade` ran).
- Compare machines with `nixos-version`; the revision is embedded (for example `26.05.10620.f5c082a40f75` in a thread).
- To keep machines close: update all channels on the same day with `sudo nix-channel --update`, then rebuild everywhere. `system.autoUpgrade` is intended to work with channels as well as flakes (per a forum reply); give the machines the same schedule (verify its channel behavior on 26.05).
- The ad-hoc pins in `pins.nix` are the only commit-level pins; commit that file to the shared config repository so every machine sees the same revisions.
- Channels cannot pin by commit. A forum answer names that as the main reason to use flakes or niv-style pinning. If two machines ever need to match exactly, you need something extra (verify the options below).
- Off-ramp inside your constraints: 26.05's `system.nix` entry point plus a pinning tool such as npins (a third-party tool, per the migration guide) removes `nix-channel` while still avoiding flakes. It reintroduces a pin file (`npins/sources.json`) per machine, which is the lock-like churn you are avoiding, so treat it as optional.

## 9. Minimizing build and rebuild time

### 9.1 Evaluation

1. Instantiate each extra package set once (section 6); avoid stray `import <nixpkgs> {}` inside modules, and use the module's `pkgs` argument.
2. Avoid patched copies of nixpkgs; upstream the patch or override a single package.
3. Use `lib` in `nixpkgs.config` (26.05, section 2.2).
4. Move heavy tools out of the system config.
5. Avoid IFD. `allow-import-from-derivation = false` makes IFD an error, which both flags accidental uses and guarantees evaluation completes before building starts (may break some configurations).
6. Pin every eval-time fetch with a hash (section 7.4).
7. Upgrade Nix where possible: memory savings landed in 2.30. Lix claims 8 to 20% faster evaluation than CppNix 2.18 in its own materials, and user reports are larger on HM-heavy configs; benchmark on your config.

### 9.2 Building

1. Keep overlays small. Check what an overlay or `overrideAttrs` touches before adding it; never override `stdenv` globally. With GCC 15 in 26.05, overrides of old packages may also need patching.
2. Stay on large channels (`nixos-26.05`, not `-small`) unless you need the speed of security fixes and can afford local builds.
3. Update channels deliberately, in one step. If the update leaves your config unbuildable, `sudo nix-channel --rollback` and retry later.
4. Disable the man cache if you do not need `apropos`/`man -k`.
5. Tune `max-jobs` and `cores` so the product matches your CPU; use `max-jobs = 0` with `builders` (and `builders-use-substitutes`) to offload.
6. Cap boot generations (section 10.5).

### 9.3 Activation

1. Use `test` or `dry-activate` while iterating; use `boot` for changes that touch mounts or other units that restart slowly.
2. Convert custom activation scripts that restart or reload units into systemd services (deprecated in 26.05, removed in 26.11).
3. Use `systemd-analyze` for slow units rather than guessing.
4. After the first 26.05 switch, reboot (initrd and D-Bus changes).

## 10. Minimizing package and system size

### 10.1 Measure the right thing

```bash
nix path-info -Sh /run/current-system     # closure size
nix-tree /run/current-system              # full vs "unique" size per path
nix-du ...                                # deeper analysis
```

`nix-tree` shows each package's whole-closure size and a parenthesised size that would be freed by removing it and its unique dependencies. For Home Manager packages, check the user profile as well.

### 10.2 Trim the closure

| Lever | Option | Notes |
|---|---|---|
| Documentation | `documentation.enable = false;` or `documentation.{doc,info,man,nixos}.enable = false;` | The `minimal.nix` profile disables installation docs and manuals (plus logrotate, udisks2) |
| Default packages | `environment.defaultPackages = [ ];` | Removes `nano` and others; keep an editor |
| Locales | `i18n.supportedLocales` | Default is only `defaultLocale` plus `extraLocaleSettings`; release notes cite about 200 MB saved versus all locales. Do not set `"all"` |
| Firmware | `hardware.enableRedistributableFirmware`, `hardware.enableAllFirmware` | netboot-minimal turns redistributable firmware off; only on machines that do not need it |
| Extra outputs | `environment.extraOutputsToInstall` | Default is `bin` and `man`; each extra output adds size |
| Minimal profile | `imports = [ "${modulesPath}/profiles/minimal.nix" ];` | Changes several defaults; read it first |
| Hidden dependencies | e.g. `swraid` adds `mdadm` | Find with `nix why-depends` |
| Duplicated packages | System and Home Manager both install the same app | Pick one owner (judgment) |
| Unstable packages | `unstable.<pkg>` brings its own dependency versions | Use sparingly (judgment) |
| Flake packages consumed ad hoc | `packages.<system>.<name>` uses the flake's own nixpkgs | Prefer its overlay (section 7.3) |

Nixpkgs splits packages into outputs (`bin`, `lib`, `dev`, `doc`, `man`...) to cut runtime closures, sometimes by half or more. Accidental references to a whole package (for example LLVM static plus dynamic libraries together) are usually reportable bugs.

### 10.3 Reclaim space

```bash
sudo nix-collect-garbage -d        # system generations; without sudo only your user's
nix-store --gc --print-roots       # what pins paths
```

- Each channel update creates a new generation of root's channel profile (that is why `nix-channel --rollback` exists), and each generation keeps its nixpkgs source tree alive. `sudo nix-collect-garbage -d` removes old generations of root's profiles, including channels (judgment; verify with `ls /nix/var/nix/profiles/per-user/root/`).
- With the Home Manager module, old HM generations also hold paths; they are part of the system generation. A standalone HM install has its own generations, cleaned by running GC as that user.
- `result` symlinks, `/run/booted-system` (until reboot) and old generations are GC roots.
- Automate it: `nix.gc = { automatic = true; dates = "weekly"; options = "--delete-older-than 14d"; };`
- Deduplicate with `nix.optimise.automatic = true;` (periodic) or `nix.settings.auto-optimise-store = true;` (every build; may slow builds, applies only to new files, so run `nix-store --optimise` once). Old Nix release notes say 25 to 35% store savings; treat that as a rough figure.

### 10.4 Store size versus closure size

A large `/nix/store` may just hold unreferenced paths, which garbage collection frees. A large closure needs the trimming in 10.2.

### 10.5 `/boot` size (matters more with a new initrd default)

```nix
boot.loader.systemd-boot.configurationLimit = 5;   # grub/extlinux have this too
boot.initrd.compressor = "zstd";                    # option shown in user configs; check default on 26.05
```

Reports show 162 MB initrds (GPU drivers push past 100 MB) filling 512 MB to 1 GiB ESPs. GRUB can read kernels from the root filesystem if the ESP is small (not with encrypted root). Prefer a 1 GiB+ ESP on new installs. Hand-deleted boot entries are recreated on the next switch; the limit prunes boot entries, so also run GC.

## 11. Trade-offs and pitfalls

- Docs off removes `man configuration.nix`, `nixos-help` and `man -k`.
- `replaceRuntimeDependencies` avoids rebuilds but can give wrong results if dependents baked in data at build time.
- `auto-optimise-store` trades build speed for disk space; the scheduled option avoids the per-build cost.
- Firmware and locale trimming can break hardware or language support; test with `nixos-rebuild boot` or `test`.
- Channels move under you. An update can break a build, and two machines updated a day apart can differ.
- `sudo` matters: `nixos-rebuild` uses root's channels. Your own channel list never affects the system.
- Unpinned ad-hoc fetches make evaluation depend on the network.
- 26.05 first boot: systemd initrd and D-Bus changes; read the release notes before rebooting encrypted or headless machines.
- Lix versus CppNix is a different project; gains vary.
- Eval timing is noisy: repeat runs and compare like with like (same channel revisions).

## 12. Checklist

1. Time eval alone: `time sudo nix-instantiate '<nixpkgs/nixos>' -A system -I nixos-config=/etc/nixos/configuration.nix`.
2. Profile with `--option eval-profiler flamegraph`.
3. Confirm one `import <nixos-unstable> {}` for the whole config; no stray `import <nixpkgs> {}`.
4. Match HM `release-26.05` with `nixos-26.05`; update channels together; `useGlobalPkgs = true`; `nixpkgs.*` set only on the NixOS side; `lib` in `nixpkgs.config`.
5. Put every external flake or tarball in `pins.nix` with a hash; prefer overlays and modules over prebuilt flake packages.
6. `nom` a build; trace each local compile to an overlay, override or channel cause; re-check overrides against GCC 15.
7. Disable the man cache (NixOS and HM) if unused.
8. Tune `max-jobs` and `cores`; consider remote builders.
9. Convert custom activation scripts that touch units into systemd services.
10. `nix path-info -Sh /run/current-system`, then `nix-tree`; trim docs, default packages, firmware, locales.
11. `configurationLimit`, scheduled GC (also clears old channel generations), store optimisation.
12. Compare `nixos-version` across machines after each update round; roll back with `nix-channel --rollback` if needed.
13. Reboot after the first 26.05 switch.

## 13. Example configuration (26.05, channels)

```nix
# /etc/nixos/configuration.nix
{ config, lib, pkgs, ... }:
{
  imports = [
    ./hardware-configuration.nix
    ./unstable.nix                 # defines _module.args.unstable once (section 6)
    <home-manager/nixos>
  ];

  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    backupFileExtension = "backup";
    users.alice = { ... }: {
      imports = [ ./home/alice.nix ];
      home.stateVersion = "26.05";
    };
  };

  # build and eval time
  documentation.man.cache.enable = lib.mkForce false;   # was documentation.man.generateCaches
  nix.settings = {
    max-jobs = "auto";
    cores = 0;                              # tune: max-jobs * cores is about the CPU thread count
    allow-import-from-derivation = false;   # surface accidental IFD
  };

  # use lib (not pkgs.lib) inside nixpkgs.config (26.05)
  nixpkgs.config = { lib, ... }: {
    allowUnfreePredicate = pkg: builtins.elem (lib.getName pkg) [ /* ... */ ];
  };

  # size
  documentation.enable = false;
  environment.defaultPackages = [ ];        # keep an editor in systemPackages
  i18n.defaultLocale = "en_US.UTF-8";
  nix.gc = { automatic = true; dates = "weekly"; options = "--delete-older-than 14d"; };
  nix.optimise.automatic = true;
  boot.loader.systemd-boot.configurationLimit = 5;

  # keep machines on the same schedule (verify channel behavior)
  # system.autoUpgrade = { enable = true; dates = "Sun 04:00"; };
}
```

Home Manager side (`home/alice.nix`):

```nix
{ ... }:
{
  programs.man.generateCaches = false;   # HM option name
}
```

## 14. Caveats

- Much of the performance evidence is forum anecdote from different hardware and Nix versions; it shows mechanisms and will not predict your speedup.
- I did not benchmark anything.
- 26.05-specific claims come from release notes, release announcements and nixpkgs commits; I could not confirm the default Nix version, whether the minimal-module-list work landed in 26.05, or whether `--upgrade` updates the Home Manager channel.
- Several flake-compat, `getFlake`, tarball-TTL and `nix-prefetch-url` details are from general knowledge or secondary discussions and are marked (verify).
- Option names change between releases; check `search.nixos.org/options?channel=26.05`.

## 15. Sources

26.05

- NixOS 26.05 released (announcement thread) <https://discourse.nixos.org/t/nixos-26-05-released/77930>
- Nixpkgs 26.05 release notes <https://nixos.org/manual/nixpkgs/stable/release-notes.html>
- Phoronix: NixOS 26.05 released <https://phoronix.com/news/nixos-26.05-released>
- Igor's Lab: 26.05 overview <https://www.igorslab.de/en/nixos-26-05-yarara-systemd-nixpkgs-cleanup/>
- Linux Journal: 26.05 overview <https://www.linuxjournal.com/index%2ephp/node/1341431>
- Clan 26.05 release (notes on initrd, dbus-broker) <https://discourse.nixos.org/t/clan-26-05-release/78545>
- nixpkgs 26.05 release notes source (activation deprecation) <https://tangled.org/tjh.dev/nixpkgs/blob/python-updates/doc/release-notes/rl-2605.section.md>
- Nix 2.35.0 release notes <https://raw.githubusercontent.com/NixOS/nix/2.35.0/doc/manual/source/release-notes/rl-2.35.md>
- Migrating NixOS configuration.nix inputs from nix-channel to npins and system.nix (26.05 `system.nix`) <https://discourse.nixos.org/t/migrating-nixos-configuration-nix-inputs-from-nix-channel-to-npins-and-system-nix/80049>

Channels and Home Manager

- Home Manager manual, NixOS module (channel for root, `<home-manager/nixos>`, `fetchTarball` variant) <https://nix-community.github.io/home-manager/installation/nixos.html>
- Channel branches (NixOS Wiki: add, update, rollback) <https://wiki.nixos.org/wiki/Nix_channels>
- Discussion: Channel updates, minor versions and packages (`--upgrade`, `.update-on-nixos-rebuild`) <https://discourse.nixos.org/t/discussion-channel-updates-minor-versions-and-packages/48854>
- Why does `builtins.getFlake` only pick up updates after a second `nixos-rebuild` (`--upgrade-all`) <https://discourse.nixos.org/t/why-does-builtins-getflake-only-pick-up-updates-after-a-second-nixos-rebuild/78468>
- How to handle channel generations with the unstable channel being stuck <https://discourse.nixos.org/t/how-to-handle-channel-generations-with-the-unstable-channel-being-stuck-for-a-while/10597>
- Installing multiple packages from unstable channel in configuration.nix <https://discourse.nixos.org/t/installing-multiple-packages-from-unstable-channel-in-configuration-nix/19271>
- Install nixpkgs unstable in configuration.nix (Wiki FAQ pattern) <https://discourse.nixos.org/t/install-nixpkgs-unstable-in-configuration-nix/6462>
- How do you go about keeping multiple hosts in sync? <https://discourse.nixos.org/t/how-do-you-go-about-keeping-multiple-hosts-in-sync/37439>
- Why is home-manager so slow? <https://discourse.nixos.org/t/why-is-home-manager-so-slow/65547>
- Switching home manager module to stand-alone install? <https://discourse.nixos.org/t/switching-home-manager-module-to-stand-alone-install/65588>
- Using `home-manager.useGlobalPkgs` while using `nixpkgs.overlays` or `nixpkgs.config` <https://discourse.nixos.org/t/using-home-manager-useglobalpkgs-while-using-nixpkgs-overlays-or-nixpkgs-config/60505>
- Home Manager not functional (working option names) <https://discourse.nixos.org/t/home-manager-not-functional-solved/80320>

Ad-hoc flakes without enabling flakes

- How to use flakes without converting the entire system to a flake <https://discourse.nixos.org/t/nixos-how-to-use-flakes-without-converting-entire-system-to-flake/77009>
- Flake-compat as alternative to flakes or npins <https://discourse.nixos.org/t/flake-compat-as-alternative-to-flakes-or-npins/64029>
- How to distribute package with flake or derivation? (flake-compat, `fetchTree`) <https://discourse.nixos.org/t/how-to-distribute-package-with-flake-or-derivation/21755>
- I'm not convinced flake inputs should exist (overlays, `getFlake` behaviour) <https://discourse.nixos.org/t/im-not-convinced-flake-inputs-should-exist/50636>
- Nix source, `fetchTree.cc` (string argument needs the `flakes` feature) <https://github.com/NixOS/nix/blob/864fc85fc88ff092725ba99907611b2b8d2205fb/src/libexpr/primops/fetchTree.cc>
- Nix 2.19 release notes (`fetch-tree` experimental feature) <https://nix.dev/manual/nix/2.22/release-notes/rl-2.19>
- Nix 2.4 release notes (`getFlake`, `fetchTree`) <https://nix.dev/manual/nix/2.20/release-notes/rl-2.4>
- nix.dev: Flakes concepts (alternatives, `fetchTree`) <https://nix.dev/concepts/flakes>
- gitignore.nix (`fetchGit` reproducibility caveat) <https://GitHub.com/hercules-ci/gitignore.nix>

Evaluation time

- How can I speed up `nixos-rebuild switch`? <https://discourse.nixos.org/t/how-can-i-speed-up-nixos-rebuild-switch/65775>
- Evaluating derivation getting slow <https://discourse.nixos.org/t/evaluating-derivation-getting-slow/49985>
- Profiling/optimising NixOS Configuration Derivation <https://discourse.nixos.org/t/profiling-optimising-nixos-configuration-derivation/75095>
- A look at NixOS/Nixpkgs evaluation times over the years <https://discourse.nixos.org/t/a-look-at-nixos-nixpkgs-evaluation-times-over-the-years/65114>
- Nix Evaluation Performance (Wiki) <https://wiki.nixos.org/wiki/Nix_Evaluation_Performance>
- Import From Derivation (Nix manual) <https://nix.dev/manual/nix/2.21/language/import-from-derivation>
- Nix parallelism & Import From Derivation <https://fzakaria.com/2020/10/20/nix-parallelism-import-from-derivation>
- Lix <https://lix.systems/about/> , <https://lix.systems/blog/2025-11-18-lix-2.94-release/>
- Memory improvement thread <https://discourse.nixos.org/t/want-to-beta-test-33-memory-improvement-in-nix-evaluations/69577>

Build time and cache

- Nixos builds a ton of packages instead of fetching them <https://discourse.nixos.org/t/nixos-builds-a-ton-of-packages-instead-of-fetching-them-in-the-cache/13231>
- Customizing cflags rebuilds too much <https://discourse.nixos.org/t/customizing-cflags-rebuilds-too-much/60506>
- How to debug nix cache misses? <https://discourse.nixos.org/t/how-to-debug-nix-cache-misses/49151>
- Slow build at "building man-cache" <https://discourse.nixos.org/t/slow-build-at-building-man-cache/52365>
- Apropos (Wiki) <https://wiki.nixos.org/wiki/Apropos>
- Tuning Cores and Jobs <https://nix.dev/manual/nix/2.35/advanced-topics/cores-vs-jobs>
- Distributed builds <https://github.com/NixOS/nix/blob/83f2b110cecf50877ce1585c698dbed6dd225562/doc/manual/advanced-topics/distributed-builds.xml>

Activation

- Nixos-switch rebuild quite long to run restarting <https://discourse.nixos.org/t/nixos-switch-rebuild-quite-long-to-run-restarting-sysinit-reactivation-target/40955>
- nixos-rebuild switch takes 10 seconds <https://discourse.nixos.org/t/nixos-rebuild-switch-takes-10-seconds/46462>
- Nixos-rebuild stuck in an activation loop <https://discourse.nixos.org/t/nixos-rebuild-stuck-in-an-activation-loop/55448>
- switch-to-configuration-ng: <https://code.ornl.gov/mdf/nixpkgs/-/commit/fe63e7a0aa149ed3ac2cee0c803451ffef0ab8e6> , <https://code.ornl.gov/nix/nixpkgs/-/commit/dc90d2701164b4e8f7ffc129383295be23151bef>

Size

- Storage optimization (Wiki) <https://wiki.nixos.org/wiki/Storage_optimization>
- Disk usage for Nix store <https://discourse.nixos.org/t/disk-usage-for-nix-store-speaking-of-bloat/74217>
- Pkgs and storage space <https://discourse.nixos.org/t/pkgs-and-storage-space-how-can-i-find-out-how-much-storage-a-package-uses/74084>
- Removing system packages <https://discourse.nixos.org/t/removing-system-packages/24995>
- Multiple-output packages <https://code.ornl.gov/nix/nixpkgs/-/commit/370097ce864f731c6e281ab3970cef1b39dfa06f>
- minimal / netboot-minimal profile <https://code.ornl.gov/nix/nixpkgs/-/commit/bb5370b8b33570e62347a958e309c0161c271db8>
- `i18n.supportedLocales` <https://code.ornl.gov/nix/nixpkgs/-/commit/3f13b3fb7ead04908cf40be976c91b9268c168d3>
- No space left on /boot <https://discourse.nixos.org/t/no-space-left-on-boot/24019>
- Boot partition too small <https://discourse.nixos.org/t/boot-partition-is-too-small-and-becoming-full/32194>
- Large initrd example <https://discourse.nixos.org/t/nvidia-build-dependency-errors-using-nvidiapackages-mkdriver/75009>
