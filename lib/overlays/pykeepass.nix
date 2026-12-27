# Overlay: skip the `pykeepass` test suite.
#
# Temporary: `test_find_entries_by_otp` builds an OTP secret under 80 bits,
# which pyotp 2.12 now rejects; uncached, it blocks `keepmenu` (home-manager
# path of `gfx`). Registered in `config/workarounds.nix`.

_final: prev: {
  pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
    (_: pyPrev: { pykeepass = pyPrev.pykeepass.overrideAttrs { dontUseUnittestCheck = true; }; })
  ];
}
