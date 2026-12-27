# Facts about a host that the introdus modules read, as `config.hostSpec` on the
# NixOS side and `osConfig.hostSpec` in home-manager. They describe the host;
# they don't configure anything by themselves.
#
# Only declare an option here if a module in introdus reads it. A consumer can
# add its own by declaring `options.hostSpec` again, as the submodules merge:
#
# ```
# options.hostSpec = lib.mkOption {
#   type = lib.types.submodule {
#     options.isLaptop = lib.mkOption { ... };
#   };
# };
# ```
#
# An option can only be declared once, so a consumer that already declares some
# of these has to drop its copies. To keep its own hostSpec instead:
#
# ```
# disabledModules = [ "${inputs.introdus}/modules/nixos/host-spec.nix" ];
# ```
{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  cfg = config.hostSpec;
in
{
  options.hostSpec = mkOption {
    description = "Facts about the host that modules use to pick their defaults";
    type = types.submodule {
      options = {
        # Users
        primaryUsername = mkOption {
          type = types.str;
          description = "The primary administrative username of the host";
        };
        users = mkOption {
          type = types.listOf types.str;
          default = [ cfg.primaryUsername ];
          defaultText = lib.literalExpression "[ config.hostSpec.primaryUsername ]";
          description = "The names of all users on the host";
        };
        userFullName = mkOption {
          type = types.str;
          description = "The full name of the user";
        };
        handle = mkOption {
          type = types.str;
          description = "The handle of the user (eg: github user)";
        };
        email = mkOption {
          type =
            let
              leaf = types.oneOf [
                (types.listOf types.str)
                types.str
                types.int
              ];
              # Allow any amount of nested attrs
              nested = types.either leaf (types.attrsOf nested);
            in
            nested;
          default = { };
          description = "The email addresses of the user, by purpose";
        };

        # Kind of host
        isMinimal = mkOption {
          type = types.bool;
          default = false;
          description = "Indicate a minimal host";
        };
        isWork = mkOption {
          type = types.bool;
          default = false;
          description = "Indicate a host that uses work resources";
        };
        isDevelopment = mkOption {
          type = types.bool;
          default = false;
          description = "Indicate a host used for development";
        };

        # Storage
        isImpermanent = mkOption {
          type = types.bool;
          default = false;
          description = "Indicate a host uses impermanence";
        };
        persistFolder = mkOption {
          type = types.nullOr types.str;
          # "" (not null) when not impermanent, because consumers interpolate it
          # into paths, e.g. "${persistFolder}/etc/ssh/..."
          default = if cfg.isImpermanent then "/persist" else "";
          defaultText = lib.literalExpression ''if config.hostSpec.isImpermanent then "/persist" else ""'';
          description = "The folder to persist data in if impermanence is enabled";
        };

        # Hardware
        useYubikey = mkOption {
          type = types.bool;
          default = false;
          description = "Indicate if the host uses a yubikey";
        };
        hdr = mkOption {
          type = types.bool;
          default = false;
          description = "Indicate a host that uses HDR";
        };
        scaling = mkOption {
          type = types.str;
          default = "1";
          description = "Indicate what scaling to use. Floating point number";
        };

        # Desktop
        useWindowManager = mkOption {
          type = types.bool;
          default = true;
          description = "Indicate a host that uses a window manager";
        };
        isAutoStyled = mkOption {
          type = types.bool;
          default = false;
          description = "Indicate a host that wants auto styling like stylix";
        };
        useNeovimTerminal = mkOption {
          type = types.bool;
          default = false;
          description = "Indicate a host that uses neovim for terminals";
        };
        defaultBrowser = mkOption {
          type = types.str;
          default = "firefox";
          description = "The default browser to use on the host";
        };
        defaultEditor = mkOption {
          type = types.str;
          default = "nvim";
          description = "The default editor command to use on the host";
        };
      };
    };
  };

  config.assertions =
    let
      isImpermanent = config.introdus.impermanence.enable;
      hasPersistFolder = cfg.persistFolder != null && cfg.persistFolder != "";
    in
    [
      {
        assertion = isImpermanent -> hasPersistFolder;
        message = "introdus.impermanence.enable is true but hostSpec.persistFolder is not set";
      }
      {
        assertion = hasPersistFolder -> isImpermanent;
        message = "hostSpec.persistFolder is \"${lib.toString cfg.persistFolder}\" but introdus.impermanence.enable is false";
      }
      {
        assertion = lib.elem cfg.primaryUsername cfg.users;
        message = "hostSpec.primaryUsername \"${cfg.primaryUsername}\" is not in hostSpec.users";
      }
    ];
}
