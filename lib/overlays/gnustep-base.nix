# Overlay: backport the two upstream patches nixos-unstable adds to
# `gnustep-base`.
#
# Temporary: without them `configure` rejects the compiler
# (`-fconstant-string-class`), which blocks `unar` (home-manager path).
# Registered in `config/workarounds.nix`.

_final: prev: {
  gnustep-base = prev.gnustep-base.overrideAttrs (old: {

    # `unique`: a nixpkgs already carrying these patches would apply them
    # twice, which fails `patchPhase`. The overlay is then a no-op.
    patches = prev.lib.unique (
      (old.patches or [ ])
      ++ [

        # https://github.com/gnustep/libs-base/issues/589
        (prev.fetchpatch {
          url = "https://github.com/gnustep/libs-base/commit/bace6f54fd5fb882cb3adc79c87cc82d5c6d9c70.patch";
          hash = "sha256-+dYOpMulyB2A4O2yILrE0EhrerEmhmN1jY4xwgdxcYo=";
        })

        # https://github.com/gnustep/libs-base/issues/809
        (prev.fetchpatch {
          url = "https://github.com/gnustep/libs-base/commit/4a61eee44f537e5f83f68d447c29a6e5b6e40fdc.patch";
          hash = "sha256-f3v4JxHnUnIoyfecXx4B051OKyWXLLpHrUZbP9N4WYI=";
        })
      ]
    );
  });
}
