Modules in `auto/` are tied to existing nix modules and automatically set to
opinionated defaults and settings for the related features. Unless you are one
of the Introdus authors, probably want to disable loading of the auto settings
by setting `introdus.autoModules = false;`.

The home-manager side has its own `introdus.autoModules` option, which defaults
to the NixOS value when available (and `true` under standalone home-manager).
Modules that already have their own `enable` option, such as
`introdus.impermanence`, are controlled by that option rather than by
`autoModules`.
