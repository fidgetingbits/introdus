# Adapted from https://github.com/berbiche/dotfiles/blob/4048a1746ccfbf7b96fe734596981d2a1d857930/modules/home-manager/yubikey-touch-detector.nix#L9
{
  inputs,
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.introdus.services.yubikey-touch-detector;
  soundCfg = cfg.sound;
  package = pkgs.introdus.yubikey-sound;

  rotationType = lib.types.submodule {
    options = {
      mode = lib.mkOption {
        type = lib.types.enum [
          "count"
          "daily"
          "every"
          "never"
        ];
        description = ''
          When to move on to the next sound:
          `count` after `count` plays, `daily` at the first play after local
          midnight (every `days` calendar days), `every` on every play, and
          `never` only when changed by hand.
        '';
      };
      count = lib.mkOption {
        type = lib.types.nullOr lib.types.ints.positive;
        default = null;
        description = "Plays before switching, for `mode = \"count\"`.";
      };
      days = lib.mkOption {
        type = lib.types.nullOr lib.types.ints.positive;
        default = null;
        description = "Calendar days per sound, for `mode = \"daily\"` (default 1).";
      };
    };
  };

  soundType = lib.types.submodule (
    { name, ... }:
    {
      options = {
        file = lib.mkOption {
          type = lib.types.either lib.types.path lib.types.str;
          description = "Sound file to play.";
        };
        description = lib.mkOption {
          type = lib.types.str;
          default = name;
          description = "Short human-readable label, shown by `yubikey-sound status` and the Noctalia plugin.";
        };
        enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Whether this sound is in rotation. Can be overridden at runtime.";
        };
        rotation = lib.mkOption {
          type = lib.types.nullOr rotationType;
          default = null;
          description = "Per-sound rotation policy, overriding the global one.";
        };
        gain = lib.mkOption {
          type = lib.types.ints.between 0 100;
          default = 100;
          description = "Per-sound volume, as a percentage of the global volume.";
        };
      };
    }
  );

  dropNulls = lib.filterAttrsRecursive (_: v: v != null);

  manifest = dropNulls {
    version = 1;
    inherit (soundCfg) order selection;
    rotation = soundCfg.rotation;
    stop_on_touch = soundCfg.stopOnTouch;
    sounds = lib.mapAttrs (_: s: {
      file = "${s.file}"; # copies Nix paths into the store
      inherit (s) description rotation gain;
      enabled = s.enable;
    }) soundCfg.sounds;
  };

  manifestFile = pkgs.writeText "yubikey-sound-manifest.json" (builtins.toJSON manifest);
in
{
  options.introdus.services.yubikey-touch-detector = {
    enable = lib.mkEnableOption "A tool to detect when your YubiKey is waiting for a touch";

    extraArgs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "--libnotify" ];
      defaultText = lib.literalExpression ''[ "--libnotify" ]'';
      description = ''
        Extra arguments to pass to the tool. The arguments are not escaped.
      '';
    };
    notificationSound = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Play sounds when the YubiKey is waiting for a touch.
      '';
    };
    notificationSoundFile = lib.mkOption {
      type = lib.types.either lib.types.path lib.types.str;
      default = "${inputs.nix-assets}/notifications/john_spartan.ogg";
      description = ''
        Sound file for the default single-sound setup. Ignored once
        `sound.sounds` is set.
      '';
    };

    sound = {
      sounds = lib.mkOption {
        type = lib.types.attrsOf soundType;
        default = {
          john-spartan = {
            file = cfg.notificationSoundFile;
            description = "John Spartan";
          };
        };
        defaultText = lib.literalExpression ''
          { john-spartan = { file = config.introdus.services.yubikey-touch-detector.notificationSoundFile; description = "John Spartan"; }; }
        '';
        example = lib.literalExpression ''
          {
            spartan = { file = "''${inputs.nix-assets}/notifications/john_spartan.ogg"; description = "John Spartan"; };
            ding = { file = ./ding.ogg; description = "Soft ding"; gain = 70; rotation.mode = "daily"; };
          }
        '';
        description = ''
          Sounds to rotate through, keyed by a stable id. Runtime changes made with
          `yubikey-sound` (or the Noctalia plugin) refer to these ids and survive rebuilds.
        '';
      };
      order = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Rotation order. Sounds not listed are appended alphabetically.";
      };
      selection = lib.mkOption {
        type = lib.types.enum [
          "sequential"
          "shuffle"
        ];
        default = "sequential";
        description = "Follow `order`, or pick randomly without immediate repeats.";
      };
      rotation = lib.mkOption {
        type = rotationType;
        default.mode = "every";
        description = "Global rotation policy; per-sound `rotation` wins over it.";
      };
      stopOnTouch = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Stop the sound as soon as the YubiKey is touched.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [
      pkgs.yubikey-touch-detector
    ]
    ++ lib.optional cfg.notificationSound package;

    assertions = lib.optional cfg.notificationSound {
      assertion = lib.all (id: lib.hasAttr id soundCfg.sounds) soundCfg.order;
      message = "introdus.services.yubikey-touch-detector.sound.order names unknown sounds: ${
        lib.concatStringsSep ", " (lib.filter (id: !(lib.hasAttr id soundCfg.sounds)) soundCfg.order)
      }";
    };

    # For the CLI and the Noctalia plugin; the service gets the path directly
    xdg.configFile."yubikey-sound/manifest.json" = lib.mkIf cfg.notificationSound {
      source = manifestFile;
    };

    systemd.user.services = {
      yubikey-touch-detector = {
        Unit = {
          Description = "Detects when your YubiKey is waiting for a touch";
        };
        Service = {
          ExecStart = "${lib.getExe' pkgs.yubikey-touch-detector "yubikey-touch-detector"} ${lib.concatStringsSep " " cfg.extraArgs}";
          Environment = [ "PATH=${lib.makeBinPath [ pkgs.gnupg ]}" ];
          Restart = "on-failure";
          RestartSec = "1sec";
        };
        Install.WantedBy = [ "graphical-session.target" ];
      };

      # Workaround for yubikey-touch-detector failing after suspend/resume.
      # https://github.com/max-baz/yubikey-touch-detector/issues/71
      yubikey-touch-detector-resume = {
        Unit = {
          Description = "Restart YubiKey touch detector after resume";
          After = [ "suspend.target" ];
        };
        Service = {
          Type = "oneshot";
          ExecStart = "${lib.getExe' pkgs.systemd "systemctl"} --user restart yubikey-touch-detector.service";
        };
        Install = {
          WantedBy = [ "suspend.target" ];
        };
      };

      # Play sound when the YubiKey is waiting for a touch
      yubikey-touch-detector-sound = lib.mkIf cfg.notificationSound {
        Unit = {
          Description = "Play sound when the YubiKey is waiting for a touch";
          Requires = [ "yubikey-touch-detector.service" ];
          After = [ "yubikey-touch-detector.service" ];
        };
        Service = {
          ExecStart = "${lib.getExe package} daemon --manifest ${manifestFile}";
          Restart = "on-failure";
          RestartSec = "1sec";
        };
        Install.WantedBy = [ "graphical-session.target" ];
      };
    };
  };
}
