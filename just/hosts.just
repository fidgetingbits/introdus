# Recipes that act on a host

# Check if sops-nix activated successfully
[group("checks")]
check-sops:
    check-sops

# Pin the current nixos generation of a host to the systemd-boot loader menu
[group("admin")]
pin HOST=`hostname`:
    pin-systemd-boot-entry {{ HOST }}

# Generate remote facter.json and add it to the repo. Mostly for migrating hosts. Use nixos-bootstrap otherwise
[group("admin")]
facter HOST="":
    #!/usr/bin/env bash
    set -euo pipefail
    source {{ HELPERS_PATH }}
    source {{ HOST_RUN_PATH }}
    target_host "{{ HOST }}"
    host_run "sudo nix run --option experimental-features 'nix-command flakes' nixpkgs#nixos-facter -- -o /tmp/facter.json && sudo chmod 644 /tmp/facter.json"
    mkdir -p "hosts/$host"
    host_cp /tmp/facter.json "hosts/$host/facter.json"
    if ! grep facter .gitattributes | grep -q crypt; then
        echo "WARNING: You are potentially exposing your facter.json file publicly. Add a git-crypt entry to .gitattributes"
        exit 0
    fi
    echo "Added and generated hosts/$host/facter.json"
    git add "hosts/$host/facter.json"
