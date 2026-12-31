{ config, lib, ... }:
{
  # mostly copied from https://git.uninsane.org/colin/nix-files/src/branch/master/modules/warnings.nix
  options = {
    introdus.silencedWarnings = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "Skipping hindent because it " ];
      description = ''
        Warnings to hide during evaluation. Any part of the warning's text
        matches.
      '';
    };
    warnings = lib.mkOption {
      # Fuzzy match warnings since multi-user password hash warnings (for example) are too long
      apply = lib.filter (
        warning: !(lib.any (silenced: lib.hasInfix silenced warning) config.introdus.silencedWarnings)
      );
    };
  };
}
