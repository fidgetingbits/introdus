{
  self,
  inputs,
  system,
  pkgs,
  formatter,
  ...
}:
let
  inherit (pkgs) lib;
  introdusLib = self.lib.mkIntrodusLib { inherit lib; };
in
{
  # Builds the package, which runs its pytest suite
  inherit (pkgs.introdus) yubikey-sound;

  bats-test =
    pkgs.runCommand "bats-test"
      {
        src = ../.;
        buildInputs = lib.attrValues {
          inherit (pkgs)
            bats
            inetutils
            ;
          inherit (pkgs.introdus)
            introdus-helpers
            ;
        };
      }
      ''
        cd $src
        export HELPERS_PATH="${pkgs.introdus.introdus-helpers}/share/introdus-helpers/helpers.sh"
        bats -x tests
        touch $out
      '';

  pre-commit-check = inputs.pre-commit-hooks.lib.${system}.run {
    src = ../.;
    default_stages = [
      "pre-commit"
      "manual"
    ];
    hooks = lib.recursiveUpdate (introdusLib.checks.mkPreCommitHooks pkgs formatter) {
      conventional-commit-lint = {
        enable = true;
        name = "conventional-commit-lint";
        description = "ensure commit follows conventional commit specification.";
        stages = [ "commit-msg" ];
        entry = "${lib.getExe' pkgs.cocogitto "cog"} verify -f";
        language = "script";
      };
    };
  };
}
