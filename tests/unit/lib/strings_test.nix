# Tests for dnf/lib/strings.nix
# Run with: nix-unit --flake .#libTests
{ dnfLib }: {
  testUcFirst = {
    expr = dnfLib.ucFirst "hello";
    expected = "Hello";
  };
  testUcFirstSingle = {
    expr = dnfLib.ucFirst "a";
    expected = "A";
  };
  testUcFirstEmpty = {
    expr = dnfLib.ucFirst "";
    expected = "";
  };
  testCleanNewlines = {
    expr = dnfLib.cleanString "hello\n\n\n\nworld";
    expected = "hello\n\nworld";
  };
  testCleanClean = {
    expr = dnfLib.cleanString "no consecutive newlines here";
    expected = "no consecutive newlines here";
  };

  # A single blank line survives; surrounding whitespace is trimmed.
  testCleanKeepsOneBlankLineAndTrims = {
    expr = dnfLib.cleanString "\n  a\n\nb\n\n\n\n\nc  \n";
    expected = "a\n\nb\n\nc";
  };

  # An interpolated store path stays in the closure of the cleaned string.
  testCleanKeepsContext = {
    expr = builtins.hasContext (dnfLib.cleanString "\n root * ${builtins.toFile "x" "y"} \n");
    expected = true;
  };

  # ----- extractCountryFromLocale -----

  testLocaleCountryFr = {
    expr = dnfLib.extractCountryFromLocale "fr_FR.UTF-8";
    expected = "FR";
  };
  testLocaleCountryEn = {
    expr = dnfLib.extractCountryFromLocale "en_US.UTF-8";
    expected = "US";
  };

  # Language and country differ: only the country (after `_`) is returned.
  testLocaleCountryMixed = {
    expr = dnfLib.extractCountryFromLocale "en_GB.UTF-8";
    expected = "GB";
  };

  # The regex is the option type of `darkone.system.i18n.locale`.
  testLocaleRegex = {
    expr = map (l: builtins.match dnfLib.localeRegex l != null) [
      "fr_FR.UTF-8"
      "fr_FR"
      "FR_fr.UTF-8"
      "fr_FR.UTF-8 "
    ];
    expected = [
      true
      false
      false
      false
    ];
  };

  # Malformed inputs yield null rather than crashing.
  testLocaleCountryNoEncoding = {
    expr = dnfLib.extractCountryFromLocale "fr_FR";
    expected = null;
  };
  testLocaleCountryEmpty = {
    expr = dnfLib.extractCountryFromLocale "";
    expected = null;
  };

  # ----- mkCaddySecurityHeaders -----

  # No upload size: no `request_body` block
  testCaddyHeadersNoUpload = {
    expr =
      let
        out = dnfLib.mkCaddySecurityHeaders { };
      in
      {
        hasFrameOptions = builtins.match ".*X-Frame-Options.*" out != null;
        hasHsts = builtins.match ".*Strict-Transport-Security.*" out != null;
        hasEncode = builtins.match ".*encode gzip.*" out != null;
        hasRequestBody = builtins.match ".*request_body.*" out != null;
      };
    expected = {
      hasFrameOptions = true;
      hasHsts = true;
      hasEncode = true;
      hasRequestBody = false;
    };
  };

  # With maxUploadSize: the `request_body` block is inserted
  testCaddyHeadersWithUpload = {
    expr =
      let
        out = dnfLib.mkCaddySecurityHeaders { maxUploadSize = "4GB"; };
      in
      {
        hasRequestBody = builtins.match ".*request_body.*" out != null;
        hasSize = builtins.match ".*max_size 4GB.*" out != null;
      };
    expected = {
      hasRequestBody = true;
      hasSize = true;
    };
  };

  # extraHeaders is injected into the `header { ... }` block
  testCaddyHeadersExtraHeaders = {
    expr =
      let
        out = dnfLib.mkCaddySecurityHeaders { extraHeaders = ''X-Content-Type-Options "nosniff"''; };
      in
      builtins.match ".*X-Content-Type-Options.*" out != null;
    expected = true;
  };
}
