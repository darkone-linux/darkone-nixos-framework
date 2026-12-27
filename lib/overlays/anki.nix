# Overlay: add the `meteorjson` wheel to the offline wheels of `anki`.
#
# Temporary: nixpkgs' `orjson` is now an alias wheel requiring `meteorjson`,
# which anki's `uv-wheels` lacks: offline `uv` resolution fails. Registered
# in `config/workarounds.nix`.

_final: prev: {
  anki = prev.anki.overrideAttrs (old: {
    env = old.env // {
      UV_FIND_LINKS = prev.runCommand "uv-wheels-meteorjson" { } ''
        mkdir -p $out
        ln -s ${old.env.UV_FIND_LINKS}/*.whl $out
        ln -s ${prev.python3.pkgs.meteorjson.dist}/*.whl $out
      '';
    };
  });
}
