# Overlay: port `veloren` off the `box_patterns` feature.
#
# Temporary: removed in Rust 1.100 (superseded by `deref_patterns`), the
# only toolchain nixpkgs ships; 3 spots in `server/`. Registered in
# `config/workarounds.nix`.

_final: prev: {
  veloren = prev.veloren.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ./veloren-box-patterns.patch ];
  });
}
