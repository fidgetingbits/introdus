# blink.cmp v2, which nixpkgs doesn't have yet. Based on the flake in the
# blink.cmp repo, which leaves out the plugin/ folder (:BlinkCmp and the LSP
# capabilities).
{
  lib,
  rustPlatform,
  vimUtils,
  gitMinimal,
  src,
  blink-lib,
}:
let
  version = "2.0.0-${src.shortRev or "dirty"}";

  fuzzy-lib = rustPlatform.buildRustPackage {
    pname = "blink-fuzzy-lib";
    inherit version src;
    cargoLock.lockFile = "${src}/Cargo.lock";
    nativeBuildInputs = [ gitMinimal ];
  };
in
vimUtils.buildVimPlugin {
  pname = "blink.cmp";
  inherit version src;
  dependencies = [ blink-lib ];

  preInstall = ''
    mkdir -p lib
    ln -s ${fuzzy-lib}/lib/libblink_cmp_fuzzy.* lib/
  '';

  nvimSkipModules = [
    # Script for bug reports, downloads lazy.nvim
    "repro"
    # The package in the blink.cmp repo skips this one too
    "blink.cmp.fuzzy.rust.init"
  ];

  meta = {
    description = "Performant, batteries-included completion plugin for Neovim";
    homepage = "https://github.com/saghen/blink.cmp";
    license = lib.licenses.mit;
  };
}
