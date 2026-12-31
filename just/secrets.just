# sops and nix-secrets recipes

# Generate a new age key
[group("secrets")]
age-key:
    nix-shell -p age --run "age-keygen"

# Update nix-secrets flake
[group("update")]
update-nix-secrets HOST=`hostname`:
    @(cd ${NIX_SECRETS_DIR:-../nix-secrets} 2>/dev/null && git fetch && git rebase > /dev/null || echo "Push your nix-secrets changes") || true
    @just update {{ HOST }} nix-secrets

# NOTE: Without FILE, generates a new identity on the plugged-in key. Sets the
# yk_NAME anchor in .sops.yaml. If NAME already exists, it rekeys every file to
# the new identity and then drops the old one.

# Add or replace a YubiKey's age identity in nix-secrets keys/yubikeys/age-fido2.txt
[group("secrets")]
sops-add-yubikey NAME FILE="":
    #!/usr/bin/env bash
    set -euo pipefail
    source {{ HELPERS_PATH }}
    secrets=${NIX_SECRETS_DIR:-../nix-secrets}
    export NIX_SECRETS_DIR="$secrets" SOPS_FILE="$secrets/.sops.yaml"
    dest="$secrets/keys/yubikeys/age-fido2.txt"
    header="# yubikey: {{ NAME }}"
    src="{{ FILE }}"
    if [ -z "$src" ]; then
        src=$(mktemp)
        trap 'rm -f "$src"' EXIT
        age-plugin-fido2-hmac -g >"$src"
    fi
    grep -q '^AGE-PLUGIN-FIDO2-HMAC-' "$src" || { echo "No identity in $src" >&2; exit 1; }
    recipient=$(grep -o 'age1pq1[a-z0-9]*' "$src" || grep -o 'age1[a-z0-9]*' "$src" | head -1)
    mkdir -p "$(dirname "$dest")"
    touch "$dest"
    replacing=$(grep -cxF "$header" "$dest" || true)
    { echo "$header"; cat "$src"; } >>"$dest"
    sops_update_age_key users "yk_{{ NAME }}" "$recipient"
    if [ "$replacing" -gt 0 ]; then
        # Decrypting still works with the old identity, which stays until here
        (cd "$secrets" && shopt -s nullglob && for f in sops/*; do sops updatekeys -y "$f"; done)
        # Drop the older blocks for NAME, keep the one just added (the last)
        awk -v h="$header" '
            /^# yubikey: / { n++; name[n] = $0 } { line[NR] = $0; blk[NR] = n }
            END {
                for (b = 1; b <= n; b++) if (name[b] == h) last = b
                for (i = 1; i <= NR; i++) if (!(name[blk[i]] == h && blk[i] != last)) print line[i]
            }' "$dest" >"$dest.new" && mv "$dest.new" "$dest"
    fi
    git -C "$secrets" add "keys/yubikeys/age-fido2.txt" .sops.yaml
    [ "$replacing" -gt 0 ] && git -C "$secrets" add sops
    echo "yk_{{ NAME }} is now $recipient"

# Update sops keys in nix-secrets repo
[group("secrets")]
sops-rekey:
    #!/usr/bin/env bash
    cd ${NIX_SECRETS_DIR:-../nix-secrets} && for file in $(ls sops/*); do \
      sops updatekeys -y $file; \
    done

# Update all keys in sops/*.yaml files in nix-secrets to match the creation rules keys
[group("secrets")]
rekey: sops-rekey
    cd ${NIX_SECRETS_DIR:-../nix-secrets} && \
      (pre-commit run --all-files || true) && \
      git add -u && (git commit -nm "chore: rekey" || true) && git push

# Update an age key anchor or add a new one
[group("secrets")]
sops-update-age-key FIELD KEYNAME KEY:
    #!/usr/bin/env bash
    source {{ HELPERS_PATH }}
    sops_update_age_key {{ FIELD }} {{ KEYNAME }} {{ KEY }}

# Update an existing user age key anchor or add a new one
[group("secrets")]
sops-update-user-age-key USER HOST KEY:
    just sops-update-age-key users {{ USER }}_{{ HOST }} {{ KEY }}

# Update an existing host age key anchor or add a new one
[group("secrets")]
sops-update-host-age-key HOST KEY:
    just sops-update-age-key hosts {{ HOST }} {{ KEY }}

# Automatically create creation rules entries for a <host>.yaml file for host-specific secrets
[group("secrets")]
sops-add-host-creation-rules USER HOST:
    #!/usr/bin/env bash
    source {{ HELPERS_PATH }}
    sops_add_host_creation_rules "{{ USER }}" "{{ HOST }}"

# Automatically create creation rules entries for a shared.yaml file for shared secrets
[group("secrets")]
sops-add-shared-creation-rules USER HOST:
    #!/usr/bin/env bash
    source {{ HELPERS_PATH }}
    sops_add_shared_creation_rules "{{ USER }}" "{{ HOST }}"

# Automatically add the host and user keys to creation rules for shared.yaml and <host>.yaml
[group("secrets")]
sops-add-creation-rules USER HOST:
    just sops-add-host-creation-rules {{ USER }} {{ HOST }} && \
    just sops-add-shared-creation-rules {{ USER }} {{ HOST }}
