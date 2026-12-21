{
  inputs,
  ...
}:
let
  overlays = {
    additions = final: prev: {
      # All packages exposed by introdus go into introdus namespace
      introdus = prev.lib.packagesFromDirectoryRecursive {
        # unwanted-builtins needs a lib that is no newer than the consumer's lib
        # (see its package.nix). Pass just the stable lib rather than injecting a
        # whole second nixpkgs as pkgs.stable into every consumer.
        callPackage = final.lib.callPackageWith (final // { stableLib = inputs.nixpkgs-stable.lib; });
        directory = ../pkgs;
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
