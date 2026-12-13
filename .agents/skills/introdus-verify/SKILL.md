---
name: introdus-verify
description: >-
  Format and run flake checks, bats tests, and pre-commit checks in introdus/ta,
  and optionally verify downstream nix-config and neovim builds. Use when
  modifying shared modules, lib functions, packages, or wrappers in introdus/ta.
---

# Verify introdus/ta

## Steps

1. Ensure you are working in `/home/ta/dev/nix/introdus/ta` (never `aa` or `main` unless explicitly instructed).
2. Stage any new files with intent-to-add so the flake evaluates them:
   - `git add --intent-to-add .`
3. Format and run all `introdus` checks (`bats-test`, `pre-commit-check`, `formatting`):
   - `just check`
   - Or directly: `nix fmt && NIXPKGS_ALLOW_UNFREE=1 nix flake check --impure --show-trace -L`
4. If you changed shared `lib`, `modules`, `overlays`, or `wrappers/neovim`, check downstream consumers:
   - `neovim`: `cd /home/ta/dev/nix/neovim && nix flake update introdus && NIXPKGS_ALLOW_UNFREE=1 nix build --impure .#full`
   - `nix-config`: `cd /home/ta/dev/nix/nix-config && nix flake update introdus --timeout 5 && just check`
