# Shared just recipes

Import `base.just` from a config's justfile to get them all:

```just
import x"${INTRODUS_JUST:-../introdus/just}/base.just"
```

The dev shell should set `INTRODUS_JUST` to the introdus input, so the recipes
match the lock and it doesn't matter where introdus is checked out:

```nix
shellHook = ''
  export INTRODUS_JUST="''${INTRODUS_JUST:-${inputs.introdus}/just}"
'';
```

To try out changes to a recipe, set it to the `just` folder of a checkout. Use
an absolute path, as relative ones start from the file with the import.

## What the config provides

- `NIX_SECRETS_DIR`, or nix-secrets next to the config
- an `update HOST INPUT` recipe, for `update-nix-secrets`
- in the dev shell: `check-sops` and `pin-systemd-boot-entry` from introdus,
  plus `just`, `sops`, `yq` and `age-plugin-fido2-hmac`

A config can replace a recipe by defining one with the same name, with
`set allow-duplicate-recipes` in its justfile.
