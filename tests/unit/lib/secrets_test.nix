# Unit tests for dnf/lib/secrets.nix (internal secrets registry).

{ dnfLib, lib }:
let
  inherit (dnfLib)
    classifySecret
    mkSecretPlan
    secretBundles
    secretGenerators
    secretRules
    ;

  # Plan built from a representative slice of the fleet: a bundle, a couple of
  # plain generators, an external secret and an unknown one.
  plan = mkSecretPlan [
    "turn-secret"
    "kanidm-tls-key"
    "smtp/password"
    "kanidm-tls-chain"
    "restic/gw-ag/rest-password"
    "who-knows-what"
    "turn-secret"
  ];
in
{

  #----------------------------------------------------------------------------
  # Registry integrity
  #----------------------------------------------------------------------------

  # A rule pointing at a generator the shell script does not implement would
  # only blow up at install time.
  testRulesUseKnownGenerators = {
    expr = lib.unique (
      map (r: r.gen) (lib.filter (r: !(lib.elem r.gen (secretGenerators ++ [ "external" ]))) secretRules)
    );
    expected = [ ];
  };

  testBundlesAreGenerators = {
    expr = lib.filter (g: !(lib.elem g secretGenerators)) secretBundles;
    expected = [ ];
  };

  #----------------------------------------------------------------------------
  # classifySecret
  #----------------------------------------------------------------------------

  testClassifyOidcClient = {
    expr = classifySecret "oidc-secret-nextcloud-cloud";
    expected = "hex32";
  };

  testClassifyResticPerHost = {
    expr = classifySecret "restic/gw-ag/rest-password";
    expected = "b64";
  };

  testClassifyResticPerZone = {
    expr = classifySecret "restic-password-ag";
    expected = "b64";
  };

  # `mas-rsa-private-key` must win over the broader `mas-.*-secret` family.
  testClassifyMasRsaKey = {
    expr = classifySecret "mas-rsa-private-key";
    expected = "rsa4096";
  };

  testClassifyMasSharedSecret = {
    expr = classifySecret "mas-synapse-secret";
    expected = "hex32";
  };

  # Telegram issues these; the generic `mautrix-.*` rule must not catch them.
  testClassifyTelegramApiIsExternal = {
    expr = classifySecret "mautrix-telegram-api-hash";
    expected = "external";
  };

  testClassifyBridgeTokenIsGenerated = {
    expr = classifySecret "mautrix-telegram-as-token";
    expected = "hex32";
  };

  testClassifyLivekitAppserviceTokenIsGenerated = {
    expr = map classifySecret [
      "livekit-as-token"
      "livekit-hs-token"
    ];
    expected = [
      "hex32"
      "hex32"
    ];
  };

  # Pre-filling it would make `just configure-alert-bot` skip the account
  # registration it must perform.
  testClassifyAlertBotTokenIsExternal = {
    expr = classifySecret "alertmanager-matrix-token";
    expected = "external";
  };

  # Issued by `just space-init`, same reason.
  testClassifySpaceBotTokenIsExternal = {
    expr = classifySecret "openclaw-matrix-token";
    expected = "external";
  };

  testClassifySpaceGatewayPasswordIsGenerated = {
    expr = classifySecret "openclaw-gateway-password";
    expected = "hex32";
  };

  # A provider's key: never invented, one level per server and variable.
  testClassifySpaceMcpSecretIsExternal = {
    expr = map classifySecret [
      "mcp/github/GITHUB_PERSONAL_ACCESS_TOKEN"
      "mcp/github"
      "mcp/a/b/c"
    ];
    expected = [
      "external"
      null
      null
    ];
  };

  testClassifyAlertWebhookIsGenerated = {
    expr = classifySecret "alertmanager-webhook-secret";
    expected = "hex32";
  };

  testClassifyUserHashIsExternal = {
    expr = classifySecret "user/alice/password-hash";
    expected = "external";
  };

  # The fleet default password was removed, hash and clear alike (F4).
  testClassifyDefaultHashIsUnknown = {
    expr = classifySecret "default-password-hash";
    expected = null;
  };
  testClassifyDefaultClearIsUnknown = {
    expr = classifySecret "default-password";
    expected = null;
  };

  # Writes the hash under this key and the clear password under
  # `adguardhome-admin-password`.
  testClassifyAdguardAdminHashIsBcrypt = {
    expr = classifySecret "adguardhome-admin-password-hash";
    expected = "bcrypt";
  };

  testClassifyAiAdminPasswordIsGenerated = {
    expr = classifySecret "ai-admin-password";
    expected = "b64";
  };

  testClassifyLuantiMcpTokenIsGenerated = {
    expr = classifySecret "luanti-mcp-token";
    expected = "hex32";
  };

  testClassifyLuksIsExternal = {
    expr = classifySecret "luks/gw-ag/passphrase";
    expected = "external";
  };

  testClassifyLuksInitrdKeyIsExternal = {
    expr = classifySecret "luks/gw-ag/initrd-key";
    expected = "external";
  };

  testClassifyLuksInitrdPubKeyIsExternal = {
    expr = classifySecret "luks/gw-ag/initrd-key-pub";
    expected = "external";
  };

  testClassifyLuksFido2IsExternal = {
    expr = classifySecret "luks/gw-ag/fido2/alice/main";
    expected = "external";
  };

  testClassifyYubikeyIsExternal = {
    expr = classifySecret "yubikey/alice/main/luks-secret";
    expected = "external";
  };

  testClassifyBackupLinkSsidIsExternal = {
    expr = classifySecret "backup-link/phone/ssid";
    expected = "external";
  };

  testClassifyBackupLinkPskIsExternal = {
    expr = classifySecret "backup-link/phone/psk";
    expected = "external";
  };

  testClassifyBackupLinkOtherFieldIsUnknown = {
    expr = classifySecret "backup-link/phone/password";
    expected = null;
  };

  testClassifyUnknown = {
    expr = classifySecret "brand-new-service-secret";
    expected = null;
  };

  #----------------------------------------------------------------------------
  # mkSecretPlan
  #----------------------------------------------------------------------------

  # Deduplicated, sorted, one unit per value; the x509 pair travels as a
  # single unit so the certificate and its key are always born together.
  testPlanGenerate = {
    expr = plan.generate;
    expected = [
      {
        gen = "b64";
        keys = [ "restic/gw-ag/rest-password" ];
      }
      {
        gen = "hex32";
        keys = [ "turn-secret" ];
      }
      {
        gen = "x509";
        keys = [
          "kanidm-tls-chain"
          "kanidm-tls-key"
        ];
      }
    ];
  };

  testPlanManual = {
    expr = plan.manual;
    expected = [ "smtp/password" ];
  };

  testPlanUnknown = {
    expr = plan.unknown;
    expected = [ "who-knows-what" ];
  };

  # One unit per bundle rule: a certificate never pairs with the key of
  # another service, and an existing pair never blocks a new one.
  testPlanOneUnitPerBundleRule = {
    expr =
      (dnfLib.mkSecretPlanWith
        [
          {
            pattern = "a-tls-(chain|key)";
            gen = "x509";
          }
          {
            pattern = "b-tls-(chain|key)";
            gen = "x509";
          }
        ]
        [ "b-tls-key" "a-tls-chain" "b-tls-chain" "a-tls-key" ]
      ).generate;
    expected = [
      {
        gen = "x509";
        keys = [
          "a-tls-chain"
          "a-tls-key"
        ];
      }
      {
        gen = "x509";
        keys = [
          "b-tls-chain"
          "b-tls-key"
        ];
      }
    ];
  };

  testPlanEmpty = {
    expr = mkSecretPlan [ ];
    expected = {
      generate = [ ];
      manual = [ ];
      unknown = [ ];
    };
  };
}
