{
  inputs,
  ...
}:
let
  overlays = {
    additions = final: prev: {
      # All packages exposed by introdus go into introdus namespace
      introdus = prev.lib.packagesFromDirectoryRecursive {
        callPackage = final.lib.callPackageWith final;
        directory = ../pkgs;
      };

      # Some packages like unwanted-builtins need pkgs.stable both when introdus is
      # used as a module and standalone (devshell, checks, etc). Due to the latter, we
      # can't rely on this overlay coming from a module consumer like our nix-config
      # flake.
      stable = import inputs.nixpkgs-stable {
        system = final.stdenv.hostPlatform.system;
        config.allowUnfree = true;
      };
    };
    # niri, signal and the neovim wrapper use pkgs.unstable. Keep a consumer's
    # own pkgs.unstable if an earlier overlay set it otherwise fall back to
    # the consumer's pkgs.
    unstable = final: prev: {
      unstable = prev.unstable or final;
    };
  };
in
{
  default =
    final: prev:
    prev.lib.attrNames overlays
    |> map (name: (overlays.${name} final prev))
    # nixfmt hack
    |> prev.lib.mergeAttrsList;
}
