# Overlay: skip two `opentelemetry-instrumentation-*` test suites.
#
# Temporary: 0.64b0 blocks `open-webui` (uncached, Hydra red too):
# - sqlalchemy: pins `sqlalchemy < 2.1.0`, nixpkgs ships 2.1, 37 tests fail;
# - fastapi: sub-app/uninstrument tests count extra spans on fastapi 0.162.
# Registered in `config/workarounds.nix`.

_final: prev: {
  pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
    (_: pyPrev: {
      opentelemetry-instrumentation-sqlalchemy =
        pyPrev.opentelemetry-instrumentation-sqlalchemy.overrideAttrs
          { dontUsePytestCheck = true; };
      opentelemetry-instrumentation-fastapi = pyPrev.opentelemetry-instrumentation-fastapi.overrideAttrs {
        dontUsePytestCheck = true;
      };
    })
  ];
}
