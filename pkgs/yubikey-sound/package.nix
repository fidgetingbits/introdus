{
  lib,
  python3Packages,
  mpv,
  yubikey-manager,
  ...
}:
python3Packages.buildPythonApplication {
  pname = "yubikey-sound";
  version = "0.1.0";
  pyproject = true;
  src = ./.;

  build-system = [ python3Packages.setuptools ];
  nativeCheckInputs = [ python3Packages.pytestCheckHook ];
  pythonImportsCheck = [ "yubikey_sound" ];

  # Default player (the manifest's `player` can point elsewhere) and ykman for `keys`
  makeWrapperArgs = [
    "--prefix"
    "PATH"
    ":"
    (lib.makeBinPath [
      mpv
      yubikey-manager
    ])
  ];

  meta = {
    description = "Play a rotating set of sounds when a YubiKey is waiting for a touch";
    license = lib.licenses.mit;
    mainProgram = "yubikey-sound";
  };
}
