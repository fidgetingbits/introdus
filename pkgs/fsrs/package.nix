# fsrs is a python library, so build it with python3Packages.callPackage.
# The top-level callPackage used by packagesFromDirectoryRecursive can't
# provide buildPythonPackage and friends.
{ python3Packages }: python3Packages.callPackage ./fsrs.nix { }
