#!/usr/bin/env bash
set -euo pipefail

# Helpers library
# shellcheck disable=SC1091 source=./helpers.sh
source "${INTRODUS_HELPERS_PATH:-$(dirname "${BASH_SOURCE[0]}")}/helpers.sh"

# User variables
target_hostname=""
target_destination=""
target_user=${BOOTSTRAP_USER-$(whoami)} # Set BOOTSTRAP_ defaults in your shell.nix
ssh_port=${BOOTSTRAP_SSH_PORT-22}
ssh_key=${BOOTSTRAP_SSH_KEY-}
persist_dir=""
show_trace=""
luks_passphrase="passphrase"
luks_secondary_drive_labels=""
git_root=$(git rev-parse --show-toplevel)
introdus_dir=${INTRODUS_DIR:-"$git_root"/../introdus}
nix_secrets_dir=${NIX_SECRETS_DIR:-"$git_root"/../nix-secrets}
shared_secrets=1 # Does host have access to shared.yaml
lock_file=""

# Create a temp directory for generated host keys
temp=$(mktemp -d)

# Cleanup temporary directory on exit
function cleanup() {
    rm -rf "$temp"
}

trap_add cleanup exit

# Copy data to the target machine
function sync() {
    # $1 = user, $2 = source, $3 = destination
    rsync -av --filter=':- .gitignore' -e "ssh -l $1 -oport=${ssh_port}" "$2" "$1@${target_destination}:"
}

# Usage function
function help_and_exit() {
    echo
    echo "Remotely installs NixOS on a target machine using this nix-config."
    echo
    echo "USAGE: $0 -n <target_hostname> -d <target_destination> -k <ssh_key> [OPTIONS]"
    echo
    echo "ARGS:"
    echo "  -n <target_hostname>                    Specify target_hostname of the target host to deploy the nixos config on."
    echo "  -d <target_destination>                 Specify ip or domain to the target host."
    echo "  -k <ssh_key>                            Specify the full path to the ssh_key you'll use for remote access to the"
    echo "                                          Target during install process."
    echo "                                          Example: -k /home/${target_user}/.ssh/my_ssh_key"
    echo
    echo "OPTIONS:"
    echo "  -u <target_user>                        Specify target_user with sudo access. nix-config will be cloned to their home."
    echo "                                          Default='${target_user}'."
    echo "  --port <ssh_port>                       Specify the ssh port to use for remote access. Default=${ssh_port}."
    echo "  --luks-secondary-drive-labels <drives>  Comma-separated list of luks device names (as declared by disko)"
    echo "                                          These will have an unlock key generated for automatic post-boot unlocking"
    echo '                                          Example: --luks-secondary-drive-labels "cryptprimary,cryptextra"'
    echo " --lock-file                              Specify the lockfile to use for the host being built"
    echo " --impermanence                           Use this flag if the target machine has impermanence enabled. "
    echo " --temp-override                          Specify a temp directory instead of randomly generating"
    echo "                                          WARNING: Assumes /persist path."
    echo " --no-shared-secrets                      Use this flag if the target isn't trusted to access shared.yaml in nix-secrets"
    echo "  --debug                                 Enable debug mode (set -x)."
    echo "  --show-trace                            Enable traces in nixos-anywhere."
    echo "  -h | --help                             Print this help."
    exit 0
}

# Handle command-line arguments
while [[ $# -gt 0 ]]; do
    case "$1" in
    -n)
        shift
        target_hostname=$1
        ;;
    -d)
        shift
        target_destination=$1
        ;;
    -u)
        shift
        target_user=$1
        ;;
    -k)
        shift
        ssh_key=$1
        ;;
    --luks-secondary-drive-labels)
        shift
        luks_secondary_drive_labels=$1
        ;;
    --port)
        shift
        ssh_port=$1
        ;;
    --temp-override)
        shift
        temp=$1
        ;;
    --lock-file)
        shift
        lock_file=$1
        ;;
    --impermanence)
        persist_dir="/persist"
        ;;
    --no-shared-secrets)
        shared_secrets=0
        ;;
    --debug)
        set -x
        ;;
    --show-trace)
        show_trace="--show-trace"
        ;;
    -h | --help) help_and_exit ;;
    *)
        red "ERROR: Invalid option detected: $1"
        help_and_exit
        ;;
    esac
    shift
done

if [ "$target_hostname" = "" ] || [ "$target_destination" = "" ] || [ "$ssh_key" = "" ]; then
    red "ERROR: -n, -d, and -k are all required"
    echo
    help_and_exit
fi

# SSH commands
ssh_cmd="ssh \
	-oControlPath=none \
	-oport=${ssh_port} \
	-oForwardAgent=yes \
	-oStrictHostKeyChecking=no \
	-oUserKnownHostsFile=/dev/null \
	-i $ssh_key \
	-t $target_user@$target_destination"

# shellcheck disable=SC2001
ssh_root_cmd=$(echo "$ssh_cmd" | sed "s|${target_user}@|root@|") # uses @ in the sed switch to avoid it triggering on the $ssh_key value

scp_cmd="scp -oControlPath=none -oport=${ssh_port} -oStrictHostKeyChecking=no -i $ssh_key"

asked_for_luks=0
function set_luks_passphrase() {
    if [[ $asked_for_luks -eq 1 ]]; then
        return
    fi
    asked_for_luks=1
    # when using luks, disko expects a passphrase on /tmp/disko-password,
    # so we set it for now and will update the passphrase later
    if no_or_yes "Manually set luks encryption passphrase? (Default: \"$luks_passphrase\")"; then
        blue "Enter your luks encryption passphrase:"
        read -rs luks_passphrase
    else
        green "Using '$luks_passphrase' as the luks encryption passphrase. Change after installation."
    fi
}

# Setup minimal environment for nixos-anywhere and run it
generated_hardware_config=0
function nixos_anywhere() {
    # Clear the known keys, since they should be newly generated for the iso
    green "Wiping known_hosts of $target_destination"
    sed -i "/$target_hostname/d; /$target_destination/d" ~/.ssh/known_hosts

    green "Installing NixOS on remote host $target_hostname at $target_destination"

    ###
    # nixos-anywhere extra-files generation
    ###
    green "Preparing a new ssh_host_ed25519_key pair for $target_hostname."
    # Create the directory where sshd expects to find the host keys
    install -d -m755 "$temp/$persist_dir"/etc/ssh

    # Generate host ssh key pair without a passphrase
    ssh-keygen -t ed25519 -f "$temp/$persist_dir/etc/ssh/ssh_host_ed25519_key" -C "$target_user@$target_hostname" -N ""

    # Set the correct permissions so sshd will accept the key
    chmod 600 "$temp/$persist_dir/etc/ssh/ssh_host_ed25519_key"

    green "Adding ssh host fingerprint at $target_destination to ~/.ssh/known_hosts"
    # This will fail if we already know the host, but that's fine
    ssh-keyscan -p "$ssh_port" "$target_destination" | grep -v '^#' >>~/.ssh/known_hosts || true

    ###
    # nixos-anywhere installation
    ###
    # when using luks, disko expects a passphrase on /tmp/disko-password, so we set it for now and will update the passphrase later

    set_luks_passphrase
    $ssh_root_cmd "/bin/sh -c 'echo \"$luks_passphrase\" > /tmp/disko-password'"

    # If you are rebuilding a machine without any hardware changes, this is likely unneeded or even possibly disruptive
    if no_or_yes "Collect hardware information for this host?\n    Yes if your nix config doesn't have an entry for this host"; then

        $ssh_root_cmd 'nix --extra-experimental-features "flakes nix-command" run github:nix-community/nixos-facter > facter.json'
        $scp_cmd root@"$target_destination":facter.json "$git_root"/hosts/"$target_hostname"/facter.json
        # FIXME: This breaks when using isolated build folder
        git add "$git_root"/hosts/"$target_hostname"/facter.json
        generated_hardware_config=1
    fi

    # --extra-files here picks up the ssh host key we generated earlier and
    # puts it onto the target machine
    #
    # NOTE: We assume you are using <host>Minimal configuration for initial
    # bootstrap to speed things up, thus we add --flake .#<host>Minimal below.
    SHELL=/bin/sh nix run --refresh github:nix-community/nixos-anywhere -- \
        --ssh-port "$ssh_port" \
        --post-kexec-ssh-port "$ssh_port" \
        --extra-files "$temp" \
        --flake .#"${target_hostname}Minimal" \
        "$show_trace" \
        root@"$target_destination"

    if
        ! yes_or_no "Has your system restarted and are you ready to continue?\n \
        Your system should be LUKS unlocked before answering y\n \
        NOTE: Answering n exits the installer"
    then
        exit 0
    fi
}

function sops_generate_host_age_key() {
    green "Generating an age key based on the new ssh_host_ed25519_key"

    target_key=$(ssh-keyscan -p "$ssh_port" -t ssh-ed25519 "$target_destination" 2>&1 | grep ssh-ed25519 | cut -f2- -d" ") || {
        red "Failed to get ssh key. Host down or maybe SSH port now changed?"
        exit 1
    }

    host_age_key=$(echo "$target_key" | ssh-to-age)

    if grep -qv '^age1' <<<"$host_age_key"; then
        red "The result from generated age key does not match the expected format."
        yellow "Result: $host_age_key"
        yellow "Expected format: age10000000000000000000000000000000000000000000000000000000000"
        exit 1
    fi

    green "Updating nix-secrets/.sops.yaml"
    sops_update_age_key "hosts" "$target_hostname" "$host_age_key"
}

function luks_setup_secondary_drive_decryption() {
    green "Generating secondary unlock key"

    # Possibly ask for luks passphrase, in case nixos-anywhere hasn't run
    set_luks_passphrase

    local key="$persist_dir/luks-secondary-unlock.key"
    $ssh_root_cmd "dd bs=512 count=4 if=/dev/random of=$key iflag=fullblock && chmod 400 $key"

    green "$key will be added as an additional unlock for drives: $luks_secondary_drive_labels"
    green "Add the following lines to your environment.etc.crypttab.text for this system"
    readarray -td, drivenames <<<"$luks_secondary_drive_labels"
    for name in "${drivenames[@]}"; do
        stripped=$(echo "$name" | xargs)
        device_path=$($ssh_root_cmd -q "/bin/sh -c 'cryptsetup status $stripped'" | awk '/device:/ {print $2}')
        # Strip out any \n or \r
        device_path="${device_path%%[[:cntrl:]]}"
        $ssh_root_cmd /bin/sh -c "'echo \"$luks_passphrase\" | cryptsetup luksAddKey $device_path $key'"
    done
}

# Validate required options
if [ -z "${target_hostname}" ] || [ -z "${target_destination}" ] || [ -z "${ssh_key}" ]; then
    red "ERROR: -n, -d, and -k are all required"
    echo
    help_and_exit
fi

yellow "REMINDER: If inside a dev shell, you need to run 'just dev' to get $0 updates"

green "Validating target connectivity"
if ! nc -z "$target_destination" "$ssh_port" >/dev/null 2>&1; then
    # if ! $ssh_cmd /bin/sh -c 'echo foo' >/dev/null 2>&1; then
    red "ERROR: The host $target_destination doesn't seem accessible over ssh with port $ssh_port"
    exit 1
fi

# Use isolated builds for systems using per-host lock file. This allows us
# to still use the base repo while a bootstrap is running.
if [ ! "$lock_file" = "" ]; then
    BUILD_FOLDER=$(mktemp -d)
    green "Prepping build folder: $BUILD_FOLDER"
    cp -R . "$BUILD_FOLDER"
    cp "$lock_file" "$BUILD_FOLDER"/flake.lock
    trap_add "rm -rf $BUILD_FOLDER" exit
    cd "$BUILD_FOLDER"
fi

ran_nixos_anywhere=0
if yes_or_no "Run nixos-anywhere installation?"; then
    nixos_anywhere
    ran_nixos_anywhere=1 # indicates we must rekey since there was a new host ssh key created
fi

green "Adding $target_destination's ssh host fingerprint to ~/.ssh/known_hosts"
ssh-keyscan -p "$ssh_port" "$target_destination" | grep -v '^#' >>~/.ssh/known_hosts || true

if [ "$persist_dir" != "" ]; then
    if [[ $ran_nixos_anywhere -eq 1 ]] || yes_or_no "Copy machine-id and ssh keys to /persist folder?"; then
        $ssh_root_cmd "cp /etc/machine-id $persist_dir/etc/machine-id || true"
        $ssh_root_cmd "cp -R /etc/ssh/ $persist_dir/etc/ssh/ || true"
    fi
fi

updated_age_keys=0

if [[ $ran_nixos_anywhere -eq 1 ]] || yes_or_no "Generate host (ssh-based) age key?\nNOTE: Answer Y if this is your first run of minimal on re-installed system, even if this host has pre-existing SOPs secrets."; then
    sops_generate_host_age_key
    updated_age_keys=1
fi

if yes_or_no "Generate user age key?"; then
    # This may end up creating the host.yaml file, so add creation rules in advance
    sops_setup_user_age_key "$target_user" "$target_hostname"
    # We need to add the new file before we rekey later
    cd "$nix_secrets_dir"
    git add sops/"${target_hostname}".yaml
    cd - >/dev/null
    updated_age_keys=1
fi

if [ -n "${luks_secondary_drive_labels}" ]; then
    if yes_or_no "Generate additional LUKS drive keys?"; then
        luks_setup_secondary_drive_decryption
    fi
fi

if [[ $updated_age_keys == 1 ]]; then
    # If the age generation commands added previously unseen keys (and associated anchors) we want to add those
    # to some creation rules, namely <host>.yaml and shared.yaml
    sops_add_creation_rules "${target_user}" "${target_hostname}" "${shared_secrets}"
    # Since we may update the sops.yaml file twice above, only rekey once at the end
    just rekey
    green "Updating flake input to pick up new .sops.yaml"
    nix flake update nix-secrets
fi

if no_or_yes "Do you want to copy your full nix-config and nix-secrets to $target_hostname?"; then
    green "Adding ssh host fingerprint at $target_destination to ~/.ssh/known_hosts"
    ssh-keyscan -p "$ssh_port" "$target_destination" 2>/dev/null | grep -v '^#' >>~/.ssh/known_hosts || true

    declare -a paths
    # FIXME: This should grab the parent folder name of the current path for the config name?
    paths=("$git_root"/../nix-config "$nix_secrets_dir" "$introdus_dir")
    for p in "${paths[@]}"; do
        green "Copying $p to $target_hostname"
        sync "$target_user" "$p"
    done

    if yes_or_no "Do you want to rebuild immediately?"; then
        green "Rebuilding nix-config on $target_hostname"
        # test first: switch installs the bootloader before activation, and
        # boot.initrd.secrets may point at sops files that only exist once
        # the full config has been activated
        $ssh_cmd "cd nix-config && sudo nixos-rebuild --show-trace --flake .#$target_hostname test && sudo nixos-rebuild --show-trace --flake .#$target_hostname switch"

        # Configs can define a post-bootstrap recipe for steps that need the
        # full config running, e.g. enrolling keys created on first start
        if just --summary 2>/dev/null | tr ' ' '\n' | grep -qx post-bootstrap &&
            yes_or_no "Run 'just post-bootstrap $target_hostname'?"; then
            just post-bootstrap "$target_hostname"
        fi
    fi
else
    echo

    green "Minimal $target_hostname NixOS was successfully installed!"
    green "You should validate that things like impermanence are working before doing a full build"
    green "After you are ready either run 'just build $target_hostname' to remotely build the target"
    green "or copy nix-config, nix-secrets, and introdus to the target system to locally build"
    echo
fi

if [[ $generated_hardware_config == 1 ]]; then

    if yes_or_no "Do you want to commit and push the nix-config, which includes the facter.json for $target_hostname?"; then
        (pre-commit run --all-files 2>/dev/null || true) &&
            git commit -m "feat: facter.json for $target_hostname" --no-verify && git push
    fi
fi

green "Praise Brian!"
