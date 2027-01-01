# Tool used to rebuild the system configuration on a remote host or the local host.
{
  curlMinimal,
  diffutils,
  git,
  introdus,
  lib,
  nix,
  nixos-rebuild-ng,
  openssh,
  pkgs,
  rsync,
  sops,
  stdenvNoCC,
  ...
}:
stdenvNoCC.mkDerivation (
  finalAttrs:
  let
    shellScript = pkgs.writeShellApplication {
      name = "rebuild-host";
      runtimeInputs = [
        curlMinimal
        diffutils # cmp
        git
        nix
        # Runs its own nix instead of the one on PATH
        (nixos-rebuild-ng.override { inherit nix; })
        openssh
        rsync
        sops
      ];
      runtimeEnv = {
        PER_HOST_LOCKS = lib.boolToString finalAttrs.perHostLocks;
        NIXPKGS_ALLOW_UNFREE = 1;
        NH_NO_CHECKS = 1; # https://github.com/nix-community/nh/issues/353
        NIX_SSHOPTS = "-p10022"; # FIXME: This should be updated to use secrets now somehow
      };
      text =
        # bash
        ''
          # shellcheck disable=SC1091
          source "${introdus.introdus-helpers}/share/introdus-helpers/helpers.sh"

          function help_and_exit() {
              echo "USAGE: $(basename "$0") [OPTIONS]"
              echo " eg: $(basename "$0") --boot-only oedo"
              echo
              echo "OPTIONS:"
              echo "  --no-switch  Use nixos-rebuild boot instead of switch."
              echo "               Needed if you run into systemd protocol"
              echo "               errors or similar during switch."
              echo "  --test-first Run nixos-rebuild test before switch/boot, so"
              echo "               new sops secrets exist before the bootloader"
              echo "               install copies boot.initrd.secrets."
              echo "  -h, --help   Show this help message and exit"
              echo
              exit 1
          }

          parse_args() {
              local min_args=$1
              shift

              if [ $# -lt "$min_args" ]; then
                  help_and_exit
              fi

              while [[ $# -gt 0 ]]; do
                  case "$1" in
                  --debug)
                      if [ $# -lt $((min_args + 1)) ]; then
                          help_and_exit
                      fi
                      set -x
                      ;;
                  -h | --help)
                      help_and_exit
                      ;;
                  --no-switch)
                      REBUILD_CMD="boot"
                      ;;
                  --test-first)
                      TEST_FIRST=1
                      ;;
                  *)
                      if [ "''${POSITIONAL_ARGS-}" = "" ]; then
                          POSITIONAL_ARGS=()
                      fi
                      POSITIONAL_ARGS+=("$1")
                      ;;
                  esac
                  shift
                done
            }

          parse_args "0" "$@"
          HOST="''${POSITIONAL_ARGS[0]-$(hostname)}"

          reference_lock=()
          if "$PER_HOST_LOCKS"; then
            # Not needed when flake.lock already is this host's lock, and iets hands
            # over to the slower nix when it sees this flag
            if ! cmp -s flake.lock "locks/$HOST.lock"; then
              reference_lock+=("--reference-lock-file" "locks/$HOST.lock")
            fi
            trap cleanup_flake_lock EXIT
          fi
          # switch/boot install the bootloader before activating, so files that
          # boot.initrd.secrets copies from /run/secrets must already exist.
          # `test` activates without touching the bootloader.
          rebuild_cmds=()
          if [ "''${TEST_FIRST-0}" = 1 ]; then
            rebuild_cmds+=("test")
          fi
          rebuild_cmds+=("''${REBUILD_CMD-switch}")

          for cmd in "''${rebuild_cmds[@]}"; do
            if [ "$HOST" != "$(hostname)" ]; then
              # NOTE: nh doesn't work with remote yubikey auth, so is annoying
              # --elevation-strategy passwordless doesn't help
              # nh os "''${REBUILD_CMD:-switch}" . \
              #   -H "$HOST" \
              #   --target-host "$HOST" \
              #   -- \
              #   "''${reference_lock[@]}" \
              #   --impure \
              #   --show-trace

              # NOTE: Without --no-reexec, it first evaluates the config an extra time
              # to get the target's own nixos-rebuild, and then runs that one
              # FIXME: Dropping --sudo seems to be required way on a minimal to full build, not sure why
              nixos-rebuild \
                --target-host "$HOST" \
                --sudo \
                --no-reexec \
                --impure \
                --show-trace \
                --flake .#"$HOST" \
                "$cmd"
            else
              nh os "$cmd" . -- \
                "''${reference_lock[@]}" \
                --impure \
                --show-trace
            fi
          done

          # shellcheck disable=SC2181
          if [ $? -eq 0 ]; then
            green "====== POST-BUILD ======"
            green "$HOST built successfully"

            # Check for pending local changes that might influence build success
            if git diff --exit-code >/dev/null && git diff --staged --exit-code >/dev/null; then
                # Check if the current commit has a buildable tag
                if git tag --points-at HEAD | grep -q buildable; then
                    yellow "Current commit is already tagged as buildable"
                else
                    git tag "$HOST"-buildable-"$(date +%Y%m%d%H%M%S)" -m ""
                    green "Tagged current commit as buildable on $HOST"
                fi
            else
                yellow "WARN: There are pending changes that would affect the build succeeding. Commit them before tagging"
            fi
          else
            red "Build failed?"
          fi
        '';
    };
  in
  {
    pname = "rebuild-host";
    version = "0.0.1-unstable-2025-12-30";
    perHostLocks = false;
    dontUnpack = true;
    dontConfigure = true;
    dontBuild = true;

    installPhase = ''
      runHook preInstall

      install -Dm755 ${lib.getExe shellScript} $out/bin/${shellScript.meta.mainProgram}

      runHook postInstall
    '';
  }
)
