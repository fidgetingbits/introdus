{ lib, ... }@args:
{
  imports = lib.custom.scanPaths ./.;
  options = {
    introdus = {
      autoModules = lib.mkOption {
        type = lib.types.bool;
        # Follow the NixOS-level setting when used as a NixOS home-manager
        # module, but still work under standalone home-manager (no osConfig).
        default = args.osConfig.introdus.autoModules or true;
        defaultText = lib.literalExpression "osConfig.introdus.autoModules or true";
        description = "Auto-loads opinionated home-manager module settings";
      };
    };
  };
}
