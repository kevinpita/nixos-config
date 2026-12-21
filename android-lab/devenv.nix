{ pkgs, config, ... }:
let
  labRoot = config.devenv.root;

  nixpkgs = import pkgs.path {
    system = pkgs.stdenv.hostPlatform.system;
    config = {
      allowUnfree = true;
      android_sdk.accept_license = true;
    };
  };

  android = nixpkgs.androidenv.composeAndroidPackages {
    platformVersions = [ "35" ];
    systemImageTypes = [ "google_apis" ];
    abiVersions = [ "x86_64" ];
    buildToolsVersions = [ ];
    includeEmulator = true;
    includeSystemImages = true;
    includeCmake = false;
    includeNDK = false;
  };

  sdk = android.androidsdk;
  sdkRoot = "${sdk}/libexec/android-sdk";
in
{
  packages = [
    sdk
    pkgs.mitmproxy
    pkgs.frida-tools
    pkgs.apkeep
    pkgs.curl
    pkgs.jq
    pkgs.openssl
    pkgs.xz
  ];

  env = {
    ANDROID_LAB_ROOT = labRoot;
    ANDROID_SDK_ROOT = sdkRoot;
    ANDROID_HOME = sdkRoot;
    ANDROID_AVD_HOME = "${labRoot}/.state/avd";
    ANDROID_USER_HOME = "${labRoot}/.state/android";
    ANDROID_EMULATOR_HOME = "${labRoot}/.state/android";
    ANDROID_SERIAL = "emulator-5554";
    LAB_AVD_NAME = "android-lab";
    MITM_PORT = "8080";
    MITM_WEB_PORT = "8081";
  };

  enterShell = ''
    echo "Android lab: mitmweb http://127.0.0.1:8081/?token=android-lab (proxy 127.0.0.1:8080)"
    echo "Start the emulator and mitmweb with: devenv up"
  '';

  scripts = {
    lab-configure.exec = ''
      bash ${labRoot}/scripts/configure-device.sh "$@"
    '';
    lab-install.exec = ''
      bash ${labRoot}/scripts/install-apk.sh "$@"
    '';
    lab-aurora.exec = ''
      bash ${labRoot}/scripts/install-aurora.sh "$@"
    '';
    lab-unpin.exec = ''
      bash ${labRoot}/scripts/unpin.sh "$@"
    '';
    lab-apk.exec = ''apkeep "$@"'';
  };

  processes = {
    mitmweb.exec = ''
      bash ${labRoot}/scripts/start-mitmweb.sh
    '';

    emulator.exec = ''
      bash ${labRoot}/scripts/start-emulator.sh
    '';

    unpin-all.exec = ''
      python3 ${labRoot}/scripts/unpin-all.py
    '';
  };
}
