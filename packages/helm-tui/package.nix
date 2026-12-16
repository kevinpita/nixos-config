{
  lib,
  buildGoModule,
  fetchFromGitHub,
}:

buildGoModule (finalAttrs: {
  pname = "helm-tui";
  version = "0.6.0";

  src = fetchFromGitHub {
    owner = "pidanou";
    repo = "helm-tui";
    tag = "v${finalAttrs.version}";
    hash = "sha256-NvA33es0SIm0b8+y8xyOpHNzwqKHkUBjyqYWdEQIpe4=";
  };

  vendorHash = "sha256-2uQswNCcJ+jtxEy3Nk3VWENCPOaGK8rhvbH9bHQfClE=";

  ldflags = [
    "-s"
    "-w"
  ];

  meta = {
    description = "Simple terminal UI for Helm";
    homepage = "https://github.com/pidanou/helm-tui";
    license = lib.licenses.mit;
    mainProgram = "helm-tui";
  };
})
