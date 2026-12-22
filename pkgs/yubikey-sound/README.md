# yubikey-sound

Plays a rotating set of sounds when `yubikey-touch-detector` reports that a
YubiKey is waiting for a touch. Enabled through
`introdus.services.yubikey-touch-detector` (`notificationSound` plus the
`sound.*` options).

## Files

| File | Written by | Purpose |
|---|---|---|
| `$XDG_CONFIG_HOME/yubikey-sound/manifest.json` | Nix (read-only) | Sounds, descriptions, rotation policy |
| `$XDG_STATE_HOME/yubikey-sound/overrides.json` | `yubikey-sound` CLI | Sparse runtime overrides (enable/disable, pin, user-added sounds, order, rotation) |
| `$XDG_STATE_HOME/yubikey-sound/state.json` | daemon / CLI | Current sound, play count, since |
| `$XDG_STATE_HOME/yubikey-sound/volume`, `muted` | widget / CLI | Volume (0-100) and mute flag, same as before |

Everything is re-read on every touch, so changes apply without a restart.
Tools like a Noctalia plugin should call the CLI rather than edit the JSON.

## Precedence

Per-sound `rotation`: override per-sound > Nix per-sound > override global >
Nix global > default (`every`). `enabled`, `description`, `file` and `gain`
(per-sound volume as a percentage of the global volume, 0-200, so a quiet
clip can be boosted): override > Nix.
Invalid override values are ignored and reported in `status`.

## Rotation

| mode | switches |
|---|---|
| `count` | after `count` plays |
| `daily` | on the first play after local midnight, every `days` calendar days |
| `every` | on every play |
| `never` | only via `next`/`prev` |

`selection` is `sequential` (follow `order`) or `shuffle` (no immediate
repeats, every sound once per cycle). A `pin` overrides rotation. One touch
request counts as one play however many `*_1` events arrive before the
`*_0`; new requests are ignored while a sound plays, and with
`stop_on_touch` (default) the sound stops when the key is touched.

## CLI

```
yubikey-sound status [--json]        # merged view, current sound, next change, warnings
yubikey-sound list [--json]          # sounds only
yubikey-sound play [ID]              # preview without touching rotation
yubikey-sound next | prev
yubikey-sound pin ID | unpin
yubikey-sound enable ID | disable ID
yubikey-sound add ID FILE [--description TEXT]
yubikey-sound remove ID              # user-added sounds only
yubikey-sound describe ID TEXT
yubikey-sound order ID...            # ids left out are appended
yubikey-sound set KEY JSON           # e.g. set sounds.ding.rotation '{"mode":"count","count":3}'
yubikey-sound unset KEY              # back to the Nix value
yubikey-sound gain ID [N|reset]      # per-sound volume, % of the main volume (0-200)
yubikey-sound volume [N] | mute | unmute | toggle-mute
yubikey-sound keys [--json]          # plugged-in keys (ykman) with nicknames from the manifest's `keys`
yubikey-sound export-nix             # runtime changes as a home-manager snippet
yubikey-sound reset --state | --overrides
```

Keys for `set`/`unset`: `selection`, `rotation`, `pin`, `order`,
`stop_on_touch`, `player`, and `sounds.ID.{file,description,enabled,rotation,gain}`.

`status --json` returns, per sound, `id`, `description`, `file`, `exists`,
`enabled`, `rotation`, `gain`, `source` (`nix` or `user`) and `overridden`
(fields changed at runtime), plus top-level `current`, `plays`, `since`,
`next_change` (`{"after_plays": N}` or `{"on_date": "YYYY-MM-DD"}`), the global
`rotation` and `selection`, `pin`,
`volume`, `muted`, `order`, `orphaned` and `warnings`.

## Tests

`pytest` runs as part of the package build (`nix build .#yubikey-sound`), and
the package is in the flake checks.
