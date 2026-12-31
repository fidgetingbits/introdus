{
  pkgs,
  inputs,
  config,
  lib,
  utils,
  ...
}:
let
  cfg = config.introdus.impermanence;
in
{
  imports = [ inputs.impermanence.nixosModules.impermanence ];

  options.introdus.impermanence = {
    # NOTE: Unlike the other auto modules, this deliberately doesn't follow
    # introdus.autoModules. nix-config's per-host minimal installer sets
    # autoModules = false but still needs impermanence on impermanent hosts
    # (its disks.nix lays out the btrfs subvolumes from this option).
    enable = lib.mkOption {
      type = lib.types.bool;
      default = config.hostSpec.isImpermanent;
      description = "Enable impermanence";
    };
    removeTmpFilesOlderThan = lib.mkOption {
      type = lib.types.int;
      default = 30;
      example = 14;
      description = "Number of days to keep old btrfs_tmp files";
    };
    autoPersistHomes = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Automatically persist all user's home directories

        This currently assumes you want permission "u=rwx,g=,o=" and
        your user is in "users" group.
      '';
    };
    subvolume = lib.mkOption {
      type = lib.types.str;
      default = "@root";
      example = "@root";
      description = "btrfs subvolume to backup and rollback.";
    };
  };

  options.environment = {
    persist = lib.mkOption {
      type = lib.types.attrs;
      default = { };
      description = "Files and directories to persist in the home";
    };
  };

  config = lib.mkIf cfg.enable (
    let
      disks = config.introdus.disks;
      drivePath = if disks.luks.enable then "/dev/mapper/${disks.luks.label}" else disks.primary;
      btrfs-diff = pkgs.writeShellApplication {
        name = "btrfs-diff";
        runtimeInputs = lib.attrValues { inherit (pkgs) eza fd btrfs-progs; };
        runtimeEnv = {
          BTRFS_VOL = drivePath;
          ROOT_LABEL = cfg.subvolume;
        };
        text = lib.readFile ./btrfs-diff.sh;
      };
    in
    {
      # NOTE: With boot.initrd.systemd.enable = true, we can't use boot.initrd.postDeviceCommands as per
      # https://discourse.nixos.org/t/impermanence-vs-systemd-initrd-w-tpm-unlocking/25167
      # So we build an early stage systemd service, which is modeled after
      # https://github.com/kjhoerr/dotfiles/blob/trunk/.config/nixos/os/persist.nix
      # Also see https://github.com/Misterio77/nix-config/blob/main/hosts/common/optional/ephemeral-btrfs.nix
      boot.initrd =
        let
          hostname = config.networking.hostName;
        in
        {
          supportedFilesystems = [ "btrfs" ];
          systemd.services.btrfs-rollback =
            let
              luks = config.introdus.disks.luks;
            in
            {
              description = "Rollback BTRFS root subvolume to a pristine state";
              wantedBy = [ "initrd.target" ];
              after = lib.optionals luks.enable [
                (utils.escapeSystemdPath "dev/mapper/${luks.label}.device")
                # LUKS/TPM process
                "systemd-cryptsetup@${hostname}.service"
              ];
              before = [ "sysroot.mount" ];
              unitConfig.DefaultDependencies = "no";
              serviceConfig.Type = "oneshot";
              # IMPORTANT: Don't use lib.writeShellApplication, since the store paths won't work
              script =
                # bash
                ''
                  ## Reset current root to clear any files that are not persisted.
                  ## Runs during stage-0
                  ##
                  ## This script makes some critical assumptions about how the filesystem has
                  ## been created.
                  ##
                  ## Note that unlike similar scripts, we don't use a blank snapshot to reset the root,
                  ## instead we delete the root and create a new one.

                  mkdir /btrfs_tmp

                  mount -t btrfs -o subvol=/ ${drivePath} /btrfs_tmp

                  if [[ -e /btrfs_tmp/${cfg.subvolume} ]]; then
                      mkdir -p /btrfs_tmp/@old_roots || true
                      timestamp=$(date --date="@$(stat -c %Y /btrfs_tmp/${cfg.subvolume})" "+%Y-%m-%d_%H:%M:%S")
                      mv /btrfs_tmp/${cfg.subvolume} "/btrfs_tmp/@old_roots/$timestamp"
                  fi

                  delete_subvolume_recursively() {
                      IFS=$'\n'
                      for i in $(btrfs subvolume list -o "$1" | cut -f 9- -d ' '); do
                          delete_subvolume_recursively "/btrfs_tmp/$i"
                      done
                      btrfs subvolume delete "$1"
                  }

                  find /btrfs_tmp/@old_roots/ -mindepth 1 -maxdepth 1 -mtime +${toString cfg.removeTmpFilesOlderThan}  | while read -r old; do
                      delete_subvolume_recursively "$old"
                  done

                  btrfs subvolume create /btrfs_tmp/${cfg.subvolume}
                  umount /btrfs_tmp
                '';
            };
        };

      fileSystems."${config.hostSpec.persistFolder}".neededForBoot = true;

      # NOTE: This is a list of directories and files that we want to persist across reboots for all systems
      # per-system lists are provided in hosts/<host>/
      environment.persistence."${config.hostSpec.persistFolder}" = {
        hideMounts = true; # Temporary disable for debugging
        directories = lib.flatten (
          [
            "/var/log"
            "/var/lib/bluetooth" # move to bluetooth-specific
            "/var/lib/nixos"
            "/var/lib/systemd/coredump"
            # When Persistent=true timers last ran, so a run missed while powered off is caught up on
            "/var/lib/systemd/timers"
            "/etc/NetworkManager/system-connections" # move to network manager specific

            # systemd DynamicUser requires /var/{lib,cache}/private to exist and be 0700
            {
              directory = "/var/lib/private";
              mode = "0700";
            }
            {
              directory = "/var/cache/private";
              mode = "0700";
            }

          ]
          ++ lib.optionals config.services.fwupd.enable [
            "/var/cache/fwupd"
            "/var/lib/fwupd"
          ]
          # Key behind stable addresses, last used networks, Wi-Fi on/off
          ++ lib.optional config.networking.networkmanager.enable {
            directory = "/var/lib/NetworkManager";
            mode = "0700";
          }
          # Login and node key
          ++ lib.optional config.services.tailscale.enable {
            directory = "/var/lib/tailscale";
            mode = "0700";
          }
          # Result of the last scrub
          ++ lib.optional config.services.btrfs.autoScrub.enable "/var/lib/btrfs"
          # Authorized Thunderbolt devices
          ++ lib.optional config.services.hardware.bolt.enable "/var/lib/boltd"
          # Session and language picked at login
          ++ lib.optional config.services.accounts-daemon.enable "/var/lib/AccountsService"
          # Charge limit and battery history
          ++ lib.optional config.services.upower.enable "/var/lib/upower"
          # Selected power profile
          ++ lib.optional config.services.power-profiles-daemon.enable "/var/lib/power-profiles-daemon"
          # Color profiles assigned to displays
          ++ lib.optional config.services.colord.enable {
            directory = "/var/lib/colord";
            user = "colord";
            group = "colord";
          }
          ++ lib.optional cfg.autoPersistHomes (
            map (user: {
              directory = "/home/${user}";
              inherit user;
              group = config.users.users.${user}.group;
              mode = "u=rwx,g=,o=";
            }) config.hostSpec.users
          )
        );

        files = [
          # Essential. If you don't have these for basic setup, you will have a bad time
          # FIXME: There is some bug where sometimes on first rebuild after
          # minimal install that it complains these files already exist
          "/etc/machine-id"
          "/etc/ssh/ssh_host_ed25519_key"
          "/etc/ssh/ssh_host_ed25519_key.pub"

          # Non-essential
          "/root/.ssh/known_hosts"
        ];
      };

      programs.fuse.userAllowOther = true;

      environment.systemPackages = [ btrfs-diff ];
    }
  );
}
