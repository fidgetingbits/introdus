# Opinionated disko layout shared across hosts: a GPT primary disk with an ESP
# and a btrfs root (@root, @nix, optional @persist and @swap), optionally
# inside LUKS, plus an optional mdadm RAID array (always LUKS) mounted as a
# single @storage subvolume.
#
# The consumer must pass a flake `inputs` special arg that has a `disko` input,
# like the impermanence module expects `inputs.impermanence`.
#
# Install-time secrets: disko reads the LUKS passphrase from `passwordFile`,
# which introdus's bootstrap-nixos writes to /tmp/disko-password. Secondary
# drives (see `extraDisks`) are unlocked after boot via /etc/crypttab with
# `secondaryUnlockKeyFile`, which bootstrap-nixos creates when given
# --luks-secondary-drive-labels.
#
# mdadm and raid5 reference:
# https://github.com/mitchty/nix/blob/shenanigans/nix/nixosConfigurations/gw0/diskconfig.nix
#
# NOTE use of mdadm and raid5 will automatically trigger a resync during
# initial installation, which can impact nixos-anywhere's ability to reboot.
# You can see with systemd-inhibit that udiskd is running an operation. See the
# progress with cat /proc/mdstat (takes about 2 hours with 6TB) You can stop
# the resync by using the following:
#
# ```
# echo frozen > /sys/block/md0/md/sync_action
# echo none > /sys/block/md0/md/resync_start
# echo idle > /sys/block/md0/md/sync_action
# ```
# See https://serverfault.com/questions/216508/how-to-interrupt-software-raid-resync
{
  lib,
  config,
  inputs,
  ...
}:
let
  cfg = config.introdus.disks;
  inherit (lib) types;
  isImpermanent = config.introdus.impermanence.enable;
  hasRaid = cfg.raidDisks != null;
  hasExtraDisks = cfg.extraDisks != null && cfg.extraDisks != [ ];

  btrfsMountOptions = [
    "compress=zstd"
    "noatime"
  ];

  # Root level btrfs volumes for non-luks, or sub-content volumes for luks
  # NOTE: Rational for @-labels here: https://askubuntu.com/a/987116
  btrfsContent = {
    type = "btrfs";
    extraArgs = [ "-f" ]; # force overwrite
    subvolumes = {
      "@root" = {
        mountpoint = "/";
        mountOptions = btrfsMountOptions;
      };
      "@nix" = {
        mountpoint = "/nix";
        mountOptions = btrfsMountOptions;
      };
    }
    // lib.optionalAttrs isImpermanent {
      "@persist" = {
        mountpoint = cfg.persistFolder;
        mountOptions = btrfsMountOptions;
      };
    }
    // lib.optionalAttrs (cfg.swapSize != null) {
      "@swap" = {
        mountpoint = "/.swapvol";
        swap.swapfile.size = cfg.swapSize;
      };
    };
  };

  # Base luks volume that will contains btrfs sub-content
  luksContent = {
    type = "luks";
    name = cfg.luks.label;
    inherit (cfg) passwordFile;
    settings.allowDiscards = true;
    content = btrfsContent;
  };

  # Turn a list of drives into disko disks suitable for a raid array
  mkRaid =
    level: disks:
    disks
    |> lib.imap0 (
      i: disk: {
        "raidDrive${toString (i + 1)}" = {
          type = "disk";
          device = disk;
          content = {
            type = "gpt";
            partitions.mdadm = {
              size = "100%";
              content = {
                type = "mdraid";
                name = "raid${toString level}";
              };
            };
          };
        };
      }
    )
    |> lib.mergeAttrsList;
in
{
  imports = [
    inputs.disko.nixosModules.disko
  ];

  options.introdus.disks = {
    enable = lib.mkOption {
      type = types.bool;
      default = true;
      description = ''
        Use the introdus disko layout. On by default: besides being used by
        disko at install time, it generates fileSystems, swapDevices and
        boot.initrd.luks.devices on every rebuild, so set this to false on
        hosts that don't use it (installer ISOs, hand-made layouts).
      '';
    };
    primary = lib.mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "/dev/disk/by-id/mmc-SCA64G_0x56567305";
      description = "Primary install disk. Required when introdus.disks.enable is true.";
    };
    primaryDiskoLabel = lib.mkOption {
      type = types.str;
      default = "primary";
      example = "disk0";
      description = ''
        Label of primary drive defined in disko.devices.disk.
        Only useful if you already had a different label defined and
        are switching to this module or want a specific disk label in
        /dev/disk/by-partlabel/ other than disk-primary-{root,luks}.
        View with 'lsblk -o NAME,PARTLABEL,LABEL,FSTYPE,MOUNTPOINT'
      '';
    };
    luks = {
      enable = lib.mkOption {
        type = types.bool;
        default = true;
        description = "Use LUKS on the primary drive. RAID arrays always use LUKS.";
      };
      label = lib.mkOption {
        type = types.str;
        default = "encrypted-nixos";
        description = "Name of the primary LUKS mapping (/dev/mapper/<label>)";
      };
    };
    passwordFile = lib.mkOption {
      type = types.str;
      default = "/tmp/disko-password";
      description = ''
        File disko reads the LUKS passphrase from at install time.
        introdus's bootstrap-nixos writes /tmp/disko-password.
      '';
    };
    persistFolder = lib.mkOption {
      type = types.nullOr types.str;
      default = config.hostSpec.persistFolder or "/persist";
      defaultText = lib.literalExpression ''config.hostSpec.persistFolder or "/persist"'';
      description = "Mountpoint of the @persist subvolume, created when introdus.impermanence is enabled";
    };
    swapSize = lib.mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "2G";
      description = "Size of the @swap swapfile, or null for no swap";
    };
    bootSize = lib.mkOption {
      type = types.str;
      default = "512M";
      example = "1G";
      description = "Size of /boot partition. Bigger allows more boot entries";
    };
    raidLevel = lib.mkOption {
      type = types.int;
      default = 5;
      description = "mdadm RAID level";
    };
    raidDisks = lib.mkOption {
      type = types.nullOr (types.listOf types.str);
      default = null;
      example = [
        "/dev/disk/by-id/nvme-EDILOCA_EN705_4TB_AA251809669"
        "/dev/disk/by-id/nvme-EDILOCA_EN705_4TB_AA251809987"
      ];
      description = "Drives to add to an mdadm RAID array. RAID is disabled if null";
    };
    raidLuksName = lib.mkOption {
      type = types.str;
      default = "encrypted-storage";
      description = "Name of the LUKS mapping on the RAID array";
    };
    raidMountPath = lib.mkOption {
      type = types.str;
      default = "/mnt/storage";
      description = "Path to mount the RAID array";
    };
    raidInitrdUnlock = lib.mkOption {
      type = types.bool;
      default = config.hostSpec.isMinimal or false;
      defaultText = lib.literalExpression "config.hostSpec.isMinimal or false";
      description = ''
        Unlock the RAID array in initrd (disko adds a boot.initrd.luks.devices
        entry). When false, the array is expected to be listed in `extraDisks`
        and is unlocked after boot through /etc/crypttab.
      '';
    };
    extraDisks = lib.mkOption {
      type = types.nullOr (
        types.listOf (
          types.submodule {
            options = {
              name = lib.mkOption {
                type = types.str;
                description = "LUKS mapping name";
              };
              path = lib.mkOption {
                type = types.str;
                description = "Device path, see ls /dev/disk/by-id/";
              };
            };
          }
        )
      );
      default = null;
      description = ''
        Non-primary LUKS disks to unlock at boot through /etc/crypttab using
        `secondaryUnlockKeyFile`. Ignored when `raidInitrdUnlock` is true.
      '';
      example = [
        {
          name = "encrypted-storage";
          path = "/dev/disk/by-id/md-name-any:raid5";
        }
      ];
    };
    secondaryUnlockKeyFile = lib.mkOption {
      type = types.str;
      default = "${lib.optionalString isImpermanent cfg.persistFolder}/luks-secondary-unlock.key";
      defaultText = lib.literalExpression ''"''${persistFolder if impermanent}/luks-secondary-unlock.key"'';
      description = "Key file used to unlock `extraDisks`. bootstrap-nixos creates it.";
    };
    mdadmMailAddress = lib.mkOption {
      type = types.str;
      default = config.hostSpec.email.admin or "root";
      defaultText = lib.literalExpression ''config.hostSpec.email.admin or "root"'';
      description = ''
        MAILADDR for mdadm.conf. Only there so mdadm doesn't refuse to start
        with "No mail address or alert command"; mdmonitor logs to syslog.
      '';
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        assertions = [
          {
            assertion = cfg.primary != null;
            message = ''
              introdus.disks.primary is not set for ${config.networking.hostName}.
              Set it to the install disk (see ls -l /dev/disk/by-id/), or set
              introdus.disks.enable = false if this host doesn't use the introdus disk layout.
            '';
          }
          {
            assertion = !isImpermanent || cfg.persistFolder != null;
            message = "introdus.disks: impermanence is enabled but introdus.disks.persistFolder is null";
          }
        ];

        # Describe our primary and raid array disks, as well as relevant mdadm settings if needed
        disko.devices = {
          disk = {
            ${cfg.primaryDiskoLabel} = {
              type = "disk";
              device = cfg.primary;
              content = {
                type = "gpt";
                partitions = {
                  ESP = {
                    priority = 1;
                    name = "ESP";
                    size = cfg.bootSize;
                    type = "EF00";
                    content = {
                      type = "filesystem";
                      format = "vfat";
                      mountpoint = "/boot";
                      mountOptions = [ "defaults" ];
                    };
                  };
                }
                # NOTE: The partition name ends up in /dev/disk/by-partlabel, so
                # changing it on an existing host breaks its mounts
                // (
                  if cfg.luks.enable then
                    {
                      luks = {
                        size = "100%";
                        content = luksContent;
                      };
                    }
                  else
                    {
                      root = {
                        size = "100%";
                        content = btrfsContent;
                      };
                    }
                );
              };
            };
          }
          // lib.optionalAttrs hasRaid (mkRaid cfg.raidLevel cfg.raidDisks);
        }
        // lib.optionalAttrs hasRaid {
          mdadm."raid${toString cfg.raidLevel}" = {
            type = "mdadm";
            level = cfg.raidLevel;
            content = {
              type = "luks";
              name = cfg.raidLuksName;
              inherit (cfg) passwordFile;
              settings = {
                allowDiscards = true;
                crypttabExtraOpts = [ "nofail" ];
              };
              # Add a boot.initrd.luks.devices entry to auto-decrypt
              initrdUnlock = cfg.raidInitrdUnlock;
              content = {
                type = "btrfs";
                extraArgs = [ "-f" ]; # force overwrite
                subvolumes."@storage" = {
                  mountpoint = cfg.raidMountPath;
                  mountOptions = btrfsMountOptions ++ [ "nofail" ];
                };
              };
            };
          };
        };
      }

      # Unlock extra disks
      # https://wiki.nixos.org/wiki/Full_Disk_Encryption#Unlocking_secondary_drives
      #
      # FIXME: See if the secondary-unlock key can actually be part of sops,
      # which would be possible if systemd-cryptsetup@xxx.service runs after sops
      # https://github.com/ckiee/nixfiles/blob/aa0138bc4b183d939cd8d2e60bcf2828febada36/hosts/pansear/hardware.nix#L16
      # The key lives directly in persistFolder (or /), so it needs no
      # environment.persistence entry.
      (lib.mkIf (hasExtraDisks && !cfg.raidInitrdUnlock) {
        # FIXME: noauto doesn't work, so path has to be correct or boot fails
        # investigate a way to use x-systemd.automount mount or similar
        environment.etc.crypttab.text = lib.concatMapStringsSep "\n" (
          d: "${d.name} ${d.path} ${cfg.secondaryUnlockKeyFile} noauto,nofail"
        ) cfg.extraDisks;
      })

      (lib.mkIf hasRaid {
        # Prevent failure: mdadm: No mail address or alert command - not monitoring
        boot.swraid.mdadmConf = ''
          MAILADDR ${cfg.mdadmMailAddress}
        '';
        # Override mdmonitor to log to syslog instead of emailing or alerting
        systemd.services.mdmonitor.environment.MDADM_MONITOR_ARGS = "--scan --syslog";
      })
    ]
  );
}
