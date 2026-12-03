{
  fetchurl,
  stdenvNoCC,
  unzip,
}:

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "openmono-nerd";
  version = "1.001";

  src = fetchurl {
    url = "https://github.com/anomalyco/openmono/releases/download/v${finalAttrs.version}/OpenMonoNerd-${finalAttrs.version}.zip";
    hash = "sha256-HOQfwJ7BgCROzBwV0B2it1X+SRKMR5ZLiiPnYx3A5mc=";
  };

  nativeBuildInputs = [ unzip ];

  installPhase = ''
    runHook preInstall
    install -Dm644 -t "$out/share/fonts/truetype" ttf/*.ttf
    install -Dm644 -t "$out/share/licenses/openmono-nerd" OFL.txt NERD-FONTS.md
    install -Dm644 -t "$out/share/licenses/openmono-nerd/licenses" licenses/*.txt
    runHook postInstall
  '';

  meta = {
    description = "OpenMono with single-cell Nerd Fonts icons";
    homepage = "https://openmono.com";
  };
})
