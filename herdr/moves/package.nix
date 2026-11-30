{
  herdr-app,
  herdr-core,
  lib,
  python3,
  runCommand,
}:
runCommand "herdr-moves" { } ''
  substitute ${./actions.js} actions.js \
    --replace-fail @python@ ${lib.getExe python3} \
    --replace-fail @helper@ ${./move.py} \
    --replace-fail @hc@ ${lib.getExe herdr-core}
  ${lib.getExe python3} ${./package.py} ${herdr-app.src}/defaults actions.js "$out"
''
