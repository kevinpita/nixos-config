{
  writeShellApplication,
  electron_45,
  xdg-utils,
}:

writeShellApplication {
  name = "share-test";
  runtimeInputs = [
    electron_45
    xdg-utils
  ];
  text = ''
    case "''${1:-meet}" in
      meet) exec xdg-open ${./index.html} ;;
      # Slack 4.53 ships Electron 45.
      slack) exec electron ${./.}/main.js ;;
      *)
        echo "Usage: share-test [meet|slack]" >&2
        exit 2
        ;;
    esac
  '';
  meta.description = "Test screen sharing the way Meet and Slack request it";
}
