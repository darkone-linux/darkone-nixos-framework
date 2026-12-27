# Overlay: port `opencpn` off the removed `LZ4_compressHC2`.
#
# Temporary: lz4 1.10 no longer declares it; `LZ4_compress_HC` takes the
# output capacity, already computed (`max_compressed_size`) at the call site.
# Registered in `config/workarounds.nix`.

_final: prev: {
  opencpn = prev.opencpn.overrideAttrs (old: {
    postPatch = (old.postPatch or "") + ''
      substituteInPlace gui/src/gl_texture_mgr.cpp \
        --replace-fail "LZ4_compressHC2(src, (char *)compressed_data, csize, 4)" \
                       "LZ4_compress_HC(src, (char *)compressed_data, csize, max_compressed_size, 4)"
    '';
  });
}
