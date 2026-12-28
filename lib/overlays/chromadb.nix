# Overlay: skip the `chromadb` test suite.
#
# Temporary: 1.5.9 `chromadb/test/conftest.py` (`pytest_itemcollected`) reads
# `item._nodeid`, gone in pytest 9.2: collection aborts, blocks `open-webui`.
# Registered in `config/workarounds.nix`.

_final: prev: {
  pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
    (_: pyPrev: { chromadb = pyPrev.chromadb.overrideAttrs { dontUsePytestCheck = true; }; })
  ];
}
