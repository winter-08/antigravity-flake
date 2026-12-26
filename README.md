# antigravity-flake

Nix flake for [Google Antigravity](https://antigravity.google) — both the [Antigravity desktop app](https://antigravity.google/product/antigravity-2) (`antigravity-hub`) and [Antigravity CLI (`agy`)](https://github.com/google-antigravity/antigravity-cli) — across `x86_64-linux`, `aarch64-linux`, and `aarch64-darwin` (plus `x86_64-darwin` via `overlays.default` on `nixpkgs-26.05-darwin`).

## Packages

- **`antigravity-hub`** (also exposed as **`antigravity`** in `packages`): Google Antigravity desktop app (Antigravity 2.0) for managing autonomous agents. Named `antigravity-hub` in `overlays.default` to match `nixpkgs` and avoid colliding with `nixpkgs`'s `antigravity` alias for `antigravity-ide`.
- **`antigravity-cli`** (also `default`): Google Antigravity terminal agent CLI (`agy`).
- **`antigravity-cli-musl`** (Linux only, when published by upstream): Static `musl` build of `agy` (`useMusl = true`, zero dynamic section).

## Why not `nixpkgs`?

1. **Release cadence:** Upstream cuts releases nearly daily for both the desktop app and CLI; pinning a dedicated flake lets you bump them without rolling all of `nixpkgs`.
2. **Hermetic ELF linking on Linux:** `nixpkgs` runs `autoPatchelfHook` without `glibc` in `DT_RUNPATH`—so on hosts with `envfs` (`/lib -> /usr/lib`), `ld-linux` resolves `libc.so.6` through `/lib` instead of `/nix/store`. Both `antigravity-cli` and `antigravity-hub` stamp an explicit `${glibc}/lib` `DT_RUNPATH` and assert it during `installCheckPhase`.
3. **Optional static `musl` CLI variant:** Exposes `packages.<system>.antigravity-cli-musl` (`useMusl = true`) on Linux whenever upstream publishes static `musl` builds in its release manifest.
4. **Full platform matrix & manifest-verified hashes:** Covers `x86_64-darwin` in addition to `aarch64-darwin`, `x86_64-linux`, and `aarch64-linux`, pinning SHA-512 hashes directly from upstream release manifests (attaching GitHub Releases as a fallback mirror for the CLI when available).
5. **Hermetic runtime `PATH` & overrides:** Wraps `agy` with `makeBinaryWrapper --inherit-argv0` so `ripgrep` (`rg`) and `netcat` (`nc`, used by `agy acp --ide-mcp-port`) are always reachable, and supports `extraRuntimeInputs` (and `commandLineArgs` for `antigravity-hub`) via `.override`.

## Usage

```nix
{
  inputs.antigravity = {
    url = "github:winter-08/antigravity-flake";
    inputs.nixpkgs.follows = "nixpkgs";
  };
}
```

Use `inputs.antigravity.packages.${system}.antigravity-hub` (or `.antigravity`), `.antigravity-cli` (or `.antigravity-cli-musl` on Linux), or apply `inputs.antigravity.overlays.default` (which provides `pkgs.antigravity-hub`, `pkgs.antigravity-cli`, and `pkgs.antigravity-cli-musl`).

To append desktop helpers to `antigravity-cli` (such as `xdg-open`, `wl-copy`, or PipeWire's `pw-cat` for `/voice` and `agy mic-serve`) without bloating headless closures:

```nix
pkgs.antigravity-cli.override {
  extraRuntimeInputs = [
    pkgs.pipewire
    pkgs.wl-clipboard
    pkgs.xdg-utils
  ];
}
```

To pass extra flags or runtime tools to `antigravity-hub`:

```nix
pkgs.antigravity-hub.override {
  commandLineArgs = "--ozone-platform-hint=auto";
  extraRuntimeInputs = [
    pkgs.xdg-utils
  ];
}
```

## Updating

Separate scheduled workflows keep each concern isolated:

- **`update-cli.yml`** & **`update-hub.yml`** (every 6 hours, staggered): lightweight Nushell updaters check upstream manifests (`antigravity-hub` tracks versions per platform so staggered rollouts never block other platforms).
- **`update-flake-lock.yml`** (weekly): refreshes `flake.lock`.
- **`ci.yml`** (Determinate Nix): reusable verification across `x86_64-linux`, `aarch64-linux` (`ubuntu-24.04-arm`), and `aarch64-darwin` (including macOS `codesign` verification).

Verified updates open a short-lived PR with the diff and immediately rebase-merge via `GITHUB_TOKEN`, while persistent failures are tracked in a single deduplicated `updater-broken` issue. To run locally:

```sh
nix run .#update       # update both CLI and desktop app (or .#update-cli / .#update-hub)
nix build .#antigravity-hub
nix build .#antigravity-cli
```
