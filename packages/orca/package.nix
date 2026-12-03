{
  appimageTools,
  buildFHSEnv,
  fetchurl,
  lib,
  stdenvNoCC,
}:
let
  version = "1.4.287";
  release = "https://github.com/stablyai/orca/releases/download/v${version}";
  meta = {
    homepage = "https://orca.dev";
    license = lib.licenses.mit;
    mainProgram = "orca-ide";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
  desktop = {
    inherit version;
    pname = "orca-ide";
    src = fetchurl {
      url = "${release}/orca-linux.AppImage";
      hash = "sha256-IadGa3595wfJx1jFRIYj1cAV/SuH4B6pkQbfrKoEy/k=";
    };
  };
  contents = appimageTools.extract desktop;
  serverBundle = stdenvNoCC.mkDerivation {
    inherit version;
    pname = "orca-server-bundle";
    src = fetchurl {
      url = "${release}/orca-server-linux-x64.tar.gz";
      hash = "sha256-o6AkAQn/TZaLWRbrg64zt7rCkiF5NX5o/P41VrarHhU=";
    };
    dontBuild = true;
    dontFixup = true;
    installPhase = ''
      runHook preInstall
      cp -a . "$out"
      runHook postInstall
    '';
  };
in
{
  orca-desktop = appimageTools.wrapAppImage (
    desktop
    // {
      inherit contents;
      passthru.cliEntry = "${contents}/resources/app.asar.unpacked/out/cli/index.js";
      extraInstallCommands = ''
        install -Dm644 ${contents}/orca-ide.desktop "$out/share/applications/orca-ide.desktop"
        substituteInPlace "$out/share/applications/orca-ide.desktop" \
          --replace-fail 'Exec=AppRun' "Exec=$out/bin/orca-ide"
        cp -r ${contents}/usr/share/icons "$out/share/"
      '';
      meta = meta // {
        description = "Orca agent development environment";
      };
    }
  );

  orca-server = buildFHSEnv {
    inherit version;
    pname = "orca-server";
    executableName = meta.mainProgram;
    targetPkgs = pkgs: [ pkgs.procps ];
    runScript = "${serverBundle}/bin/orca-ide";
    meta = meta // {
      description = "Headless Orca runtime and CLI";
    };
  };
}
