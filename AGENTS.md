# introdus (`ta` worktree) — Agent Guidelines

Shared NixOS / Home Manager library, modules, overlays, packages, and base Neovim wrapper (`fidgetingbits/introdus`).

## Cross-Session Memory
- Check `/home/ta/dev/nix/agent-memory/reminders.md` and `learnings.md` at the start of a task, and log important findings or follow-ups there when wrapping up.

## Worktree Boundaries
- `/home/ta/dev/nix/introdus` is a bare repo with multiple worktrees:
  - `ta` (`/home/ta/dev/nix/introdus/ta`): `ta`'s personal development branch. **Work here by default.**
  - `aa` (`/home/ta/dev/nix/introdus/aa`): Co-owner's worktree. **Do not edit or switch branches here.**
  - `main` & `staging`: Shared branches. Only touch when explicitly instructed (e.g., merging/reviewing).

## Development & Verification
- Run `just check` (executes `nix fmt` and `NIXPKGS_ALLOW_UNFREE=1 nix flake check --impure --show-trace -L`).
- `checks/default.nix` runs:
  - `bats-test`: `bats -x tests` with `HELPERS_PATH` pointing to `introdus-helpers`.
  - `pre-commit-check`: formatting (`treefmt-nix` via `.config/treefmt.nix`), `destroyed-symlinks`, and `conventional-commit-lint` (`cog verify -f`).
- Follow Conventional Commits (enforced by `cocogitto`).
- Remember downstream consumers (`nix-config` and `neovim`) point to `path:///home/ta/dev/nix/introdus/ta`; test breaking module/lib/wrapper changes against them when relevant.
