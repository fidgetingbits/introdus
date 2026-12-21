# NOTE: This module doesn't enable introdus.services.x11 (see the commented
# line below). Without it services.xserver.dpi is unset, so QT_FONT_DPI is skipped.
{
  inputs,
  config,
  lib,
  ...
}:
let
  cfg = config.introdus.services.silent-sddm;
in
{
  options.introdus.services.silent-sddm = {
    enable = lib.mkEnableOption "sddm via SilentSDDM";
    theme = lib.mkOption {
      type = lib.types.str;
      default = "rei";
      description = "The name of the sddm theme within the theme package.";
    };
  };

  imports = [ inputs.silentSDDM.nixosModules.default ];
  config = lib.mkIf cfg.enable {
    # Use X11 because SDDM+Wayland fails to run properly on multiple hosts
    # with Radeon 9070
    # introdus.services.x11.enable = true;

    programs.silentSDDM = {
      enable = true;
      inherit (cfg) theme;
      settings.General =
        let
          inherit (config.services.xserver) dpi;
          greeterEnvVars = lib.optionals config.hostSpec.hdr (
            [ "QT_SCREEN_SCALE_FACTORS=${config.hostSpec.scaling}" ]
            # dpi is null unless something (e.g. introdus.services.x11) sets it,
            # and toString null would give an empty QT_FONT_DPI=
            ++ lib.optional (dpi != null) "QT_FONT_DPI=${toString dpi}"
          );
        in
        {
          GreeterEnvironment = lib.concatStringsSep "," greeterEnvVars;
        };
    };

    security.pam.services.sddm.enableGnomeKeyring = true;
  };
}
