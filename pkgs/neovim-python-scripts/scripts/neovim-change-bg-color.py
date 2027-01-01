#!/usr/bin/env python
import hashlib
import os
import re
import sys
import pathlib

try:
    import pynvim
except Exception:
    # Avoid warning multiple times by checking our parent process
    runtime_dir = os.environ.get("XDG_RUNTIME_DIR") or str(pathlib.Path.home() / ".cache")
    folder = pathlib.Path(runtime_dir) / "neovim-python-scripts"
    folder.mkdir(parents=True, exist_ok=True)
    nvim_id = hashlib.sha256(os.environ.get("NVIM", "").encode()).hexdigest()[:16]
    complained = folder / f"complained.{nvim_id}"
    if not complained.exists():
        complained.touch()
        print(f"ERROR: Script {sys.argv[0]} requires the 'pynvim' package.")
        print("ERROR: This may be a virtualenv python mismatch itch you")
        raise

try:
    nvim = pynvim.attach("socket", path=os.environ["NVIM"])
except KeyError:
    # We aren't under vim, just exit
    sys.exit(0)

COLOR_RE = re.compile(r"^(#[0-9a-fA-F]{6}|#[0-9a-fA-F]{8}|[a-zA-Z][a-zA-Z0-9_]*)$")

if len(sys.argv) == 2:
    color = sys.argv[1]
    if not COLOR_RE.match(color):
        print(f"ERROR: Invalid color value: {color!r}", file=sys.stderr)
        sys.exit(1)
    # See :help winhighlight
    # nvim.command('execute "set winhighlight=Normal:TermBg"')
    nvim.command("set winhighlight=SignColumn:TermBg")

    nvim.command(f"highlight TermBg guibg={color}")
else:
    print("Usage: neovim-change-bgcolor.py <color>")
    sys.exit(1)
