{
  asar,
  appimageTools,
  bash,
  buildFHSEnv,
  fetchurl,
  lib,
  nodejs_24,
  stdenvNoCC,
}:
let
  releaseInfo = lib.importJSON ../../orca/release.json;
  inherit (releaseInfo) version;
  release = "https://github.com/stablyai/orca/releases/download/v${version}";
  meta = {
    homepage = "https://orca.dev";
    license = lib.licenses.mit;
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
  desktop = {
    inherit version;
    pname = "orca-ide";
    src = fetchurl {
      url = "${release}/orca-linux.AppImage";
      hash = releaseInfo.desktopHash;
    };
  };
  serverBundle = stdenvNoCC.mkDerivation {
    inherit version;
    pname = "orca-server-bundle";
    src = fetchurl {
      url = "${release}/orca-server-linux-x64.tar.gz";
      hash = releaseInfo.serverHash;
    };
    dontBuild = true;
    dontFixup = true;
    installPhase = ''
      runHook preInstall
      cp -a . "$out"
      runHook postInstall
    '';
  };
  contents = appimageTools.extract (
    desktop
    // {
      postExtract = ''
        substituteInPlace "$out/resources/bin/orca-ide" \
          --replace-fail '#!/usr/bin/env bash' '#!${lib.getExe bash}' \
          --replace-fail 'ELECTRON_RUN_AS_NODE=1 exec "$ELECTRON" "$CLI" "$@"' \
            'exec ${lib.getExe nodejs_24} "$CLI" "$@"'
        ${lib.getExe nodejs_24} ${./patch-settings.cjs} "$out/resources/app.asar" \
          ${asar}/lib/node_modules/@electron/asar
        install -m644 ${./nix-settings.cjs} "$out/resources/nix-settings.cjs"
      '';
    }
  );
in
{
  orca-desktop = appimageTools.wrapAppImage (
    desktop
    // {
      inherit contents;
      executableName = "orca-ide-desktop";
      passthru = {
        cliEntry = "${contents}/resources/app.asar.unpacked/out/cli/index.js";
        # Orca reports its CLI as registered only when ~/.local/bin/orca-ide
        # links directly to this file.
        cliLauncher = "${contents}/resources/bin/orca-ide";
      };
      extraInstallCommands = ''
        ln -s ${contents}/resources/bin/orca-ide "$out/bin/orca-ide"
        install -Dm644 ${contents}/orca-ide.desktop "$out/share/applications/orca-ide.desktop"
        substituteInPlace "$out/share/applications/orca-ide.desktop" \
          --replace-fail 'Exec=AppRun' "Exec=$out/bin/orca-ide-desktop"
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
    executableName = "orca-ide";
    targetPkgs = pkgs: [ pkgs.procps ];
    runScript = "${serverBundle}/bin/orca-ide";
    meta = meta // {
      description = "Headless Orca runtime and CLI";
    };
  };
}
