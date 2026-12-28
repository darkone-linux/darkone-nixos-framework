# DNF temporary workarounds registry
#
# Every patch, pin or bypass the framework carries while waiting on an
# upstream fix: one entry each, dropped together with the workaround.
# `just workarounds` reports each entry's upstream status.
#
# :::caution[Registration is enforced]
# `tests/unit/config/workarounds_test.nix` rejects an unregistered overlay
# (`lib/overlays/`), backport (`backports/nixos/`) or `nixpkgs-*` input, and
# an entry whose file or input is gone.
# :::
#
# :::note[Fields]
# - `kind`: `overlay` (`lib/overlays/`), `backport` (`backports/nixos/`),
#   `pin` (package from another nixpkgs), `inline` (in-module bypass),
#   `insecure` (`permittedInsecurePackages`)
# - `files`: framework files carrying it, from the dnf root (overlays and
#   backports are also wired: `lib/overlays/default.nix`, `lib/flake/mk-configuration.nix`)
# - `reason`: the upstream defect; `dropWhen`: the cleanup condition
# - `since`: date added, `YYYY-MM-DD`
# - `upstream` (opt.): `owner/repo#N`, the fix awaited (PR or issue)
# - `package` (opt.): nixpkgs attribute path, probed on unstable; omit it
#   when a green Hydra build does not mean fixed
# - `inputs` (opt.): flake inputs to drop with it
# :::

{

  #----------------------------------------------------------------------------
  # Overlays (`lib/overlays/`)
  #----------------------------------------------------------------------------

  openclaw-patchelf = {
    kind = "overlay";
    files = [ "lib/overlays/openclaw.nix" ];
    reason = "patchelf >= 0.18 sorts program headers: the repackaged Node binary segfaults";
    dropWhen = "nix-openclaw or patchelf ships the fix (`--no-sort` no longer needed)";
    since = "2026-10-23";
  };

  npm-lockfile-fix-metadata = {
    kind = "overlay";
    files = [ "lib/overlays/npm-lockfile-fix.nix" ];
    reason = "v0.1.1 pyproject.toml says 0.1.0: the python metadata check fails, drawio cannot build";
    dropWhen = "nixpkgs bumps npm-lockfile-fix past 0.1.1 or patches its version";
    since = "2026-12-27";
    package = "npm-lockfile-fix";
  };

  pykeepass-otp-tests = {
    kind = "overlay";
    files = [ "lib/overlays/pykeepass.nix" ];
    reason = "pykeepass 4.2.0 OTP tests use a secret under 80 bits: pyotp 2.12 rejects it, keepmenu cannot build";
    dropWhen = "nixpkgs bumps pykeepass past 4.2.0 or patches the tests";
    since = "2026-12-27";
    package = "python3Packages.pykeepass";
  };

  openttd-nml-metadata = {
    kind = "overlay";
    files = [ "lib/overlays/openttd-nml.nix" ];
    reason = "pname openttd-nml but project metadata nml: the python metadata check fails, openttd cannot build";
    dropWhen = "the locked nixpkgs ships the `nml` rename (already on nixos-unstable)";
    since = "2026-12-27";
    package = "openttd-nml";
  };

  gnustep-base-patches = {
    kind = "overlay";
    files = [ "lib/overlays/gnustep-base.nix" ];
    reason = "configure rejects the compiler (-fconstant-string-class): gnustep-base lacks two upstream patches, unar cannot build";
    dropWhen = "met, nixpkgs 08188e7 carries both patches (overlay self-disables): drop the file, its `default.nix` line and this entry";
    since = "2026-12-27";
    package = "gnustep-base";
  };

  anki-meteorjson = {
    kind = "overlay";
    files = [ "lib/overlays/anki.nix" ];
    reason = "orjson is now an alias wheel requiring meteorjson, missing from anki's uv-wheels: offline resolution fails";
    dropWhen = "nixpkgs anki lists meteorjson in its pythonDeps";
    since = "2026-12-27";
    package = "anki";
  };

  opencpn-lz4 = {
    kind = "overlay";
    files = [ "lib/overlays/opencpn.nix" ];
    reason = "opencpn 5.14.2 calls LZ4_compressHC2, removed from lz4 1.10 headers: compile error";
    dropWhen = "nixpkgs opencpn ships the LZ4_compress_HC port (upstream release or patch)";
    since = "2026-12-27";
    package = "opencpn";
  };

  veloren-box-patterns = {
    kind = "overlay";
    files = [
      "lib/overlays/veloren.nix"
      "lib/overlays/veloren-box-patterns.patch"
    ];
    reason = "veloren 0.18.0 uses the box_patterns feature, removed in Rust 1.100: server crate does not compile";
    dropWhen = "nixpkgs veloren ships the deref_patterns port (new release or patch)";
    since = "2026-12-27";
    package = "veloren";
  };

  logseq-og-node = {
    kind = "overlay";
    files = [ "lib/overlays/logseq-og.nix" ];
    reason = "electron-forge package exits 0 without output under Node 26: logseq-og installPhase has nothing to copy";
    dropWhen = "nixpkgs logseq-og builds on the default nodejs again";
    since = "2026-12-27";
    package = "logseq-og";
  };

  opentelemetry-instrumentation-tests = {
    kind = "overlay";
    files = [ "lib/overlays/opentelemetry-instrumentation.nix" ];
    reason = "opentelemetry-instrumentation 0.64b0: sqlalchemy plugin pins sqlalchemy < 2.1, fastapi plugin tests fail on fastapi 0.162; open-webui cannot build";
    dropWhen = "nixpkgs bumps opentelemetry-instrumentation past 0.64b0 and both test suites pass";
    since = "2026-12-28";
    package = "python3Packages.opentelemetry-instrumentation-sqlalchemy";
  };

  chromadb-pytest-nodeid = {
    kind = "overlay";
    files = [ "lib/overlays/chromadb.nix" ];
    reason = "chromadb 1.5.9 test conftest reads item._nodeid, removed in pytest 9.2: collection aborts, open-webui cannot build";
    dropWhen = "nixpkgs bumps chromadb past 1.5.9 or patches its conftest";
    since = "2026-12-28";
    package = "python3Packages.chromadb";
  };

  #----------------------------------------------------------------------------
  # Backports (`backports/nixos/`)
  #----------------------------------------------------------------------------

  geneweb = {
    kind = "backport";
    files = [
      "backports/nixos/geneweb.nix"
      "lib/overlays/geneweb.nix"
    ];
    reason = "GeneWeb module and package not merged in nixpkgs";
    upstream = "NixOS/nixpkgs#522751";
    inputs = [ "nixpkgs-geneweb" ];
    dropWhen = "nixpkgs#522751 in the locked nixpkgs";
    since = "2026-05-26";
  };

  oxicloud = {
    kind = "backport";
    files = [ "backports/nixos/oxicloud.nix" ];
    reason = "OxiCloud NixOS module not merged in nixpkgs";
    upstream = "NixOS/nixpkgs#516113";
    dropWhen = "nixpkgs#516113 in the locked nixpkgs";
    since = "2026-06-05";
  };

  virtualbox-host = {
    kind = "backport";
    files = [ "backports/nixos/virtualbox-host.nix" ];
    reason = "module overrides `linuxPackages.virtualbox` with the dropped `virtualbox` argument: evaluation fails";
    upstream = "NixOS/nixpkgs#594659";
    dropWhen = "nixpkgs#594659 in the locked nixpkgs";
    since = "2026-11-30";
  };

  #----------------------------------------------------------------------------
  # Inline bypasses
  #----------------------------------------------------------------------------

  luanti-mapserver-mod-pin = {
    kind = "inline";
    files = [ "modules/service/luanti-map.nix" ];
    reason = "nixpkgs minetest-mapserver 4.10 only serves `/api/minetest`: the mapserver mod stays on its 2024-09-03 release, later ones post to `/api/luanti/*`";
    dropWhen = "nixpkgs ships minetest-mapserver >= 4.11: bump the mod to its 2026-10-13+ release, drop the version assertion";
    since = "2026-12-15";
  };

  mineclonia-sign-glyphs = {
    kind = "inline";
    files = [ "pkgs/mineclonia/package.nix" ];
    reason = "mcl_signs `characters.tsv` maps ï/Ï to `_ie`/`_ie_`, no such texture: clients log `Could not load image \"_ie.png\"`";
    dropWhen = "Mineclonia ships `mcl_signs/textures/_ie.png` (generation self-disables): drop the glyph loop";
    since = "2026-12-19";
  };

  nix-update-flake-path = {
    kind = "inline";
    files = [ "just/dnf/dev.just" ];
    reason = "Nix 2.35 `nix flake metadata` reports an unrealised `.path`: nix-update imports it, `No such file or directory`";
    upstream = "Mic92/nix-update#687";
    dropWhen = "nix-update realises the flake source itself (#687 closed): drop the `nix` shim of `pkg-update`";
    since = "2026-11-13";
  };

  freerdp-client-redirect-crash = {
    kind = "inline";
    files = [ "just/project/manage.just" ];
    reason = "freerdp 3.34.0 frees the redirection certificate twice: `just rd <host> login` segfaults on the GDM handover";
    upstream = "NixOS/nixpkgs#600990";
    dropWhen = "nixpkgs ships freerdp >= 3.34.2 (override self-disables): drop it from the `remote-desktop` recipe";
    since = "2026-12-15";
  };

  grd-create-remote-display-polkit = {
    kind = "inline";
    files = [ "modules/graphic/remote-desktop.nix" ];
    reason = "gdm 51.2 polkit-guards `CreateRemoteDisplay` (CVE-2026-132858), grd 51.0 lacks the grant: `just rd <host> login` is cancelled";
    dropWhen = "nixpkgs ships gnome-remote-desktop >= 51.1 (rule self-disables): drop the `security.polkit.extraConfig` block";
    since = "2026-12-15";
  };

  outline-oidc-issuer = {
    kind = "inline";
    files = [ "modules/service/outline.nix" ];
    reason = "nixos/outline always sets `OIDC_AUTH_URI`/`TOKEN_URI`/`USERINFO_URI`, no issuer option: manual endpoints skip discovery, hence PKCE";
    dropWhen = "nixos/outline exposes an `oidcAuthentication` issuer option with optional endpoints: drop the `environment` override";
    since = "2026-11-25";
  };

  #----------------------------------------------------------------------------
  # Insecure packages allowed (`permittedInsecurePackages`)
  #----------------------------------------------------------------------------

  jitsi-meet = {
    kind = "insecure";
    files = [ "modules/service/jitsi-meet.nix" ];
    reason = "jitsi-meet flagged insecure: deprecated libolm";
    package = "jitsi-meet";
    dropWhen = "jitsi-meet no longer flagged insecure";
    since = "2025-12-03";
  };

  olm = {
    kind = "insecure";
    files = [ "modules/service/matrix/bridges.nix" ];
    reason = "olm deprecated, flagged insecure; legacy mautrix bridges still need it";
    package = "olm";
    dropWhen = "no enabled bridge needs olm";
    since = "2026-01-27";
  };
}
