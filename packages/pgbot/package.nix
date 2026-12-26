{
  lib,
  stdenv,
  buildGoModule,
  fetchFromGitHub,
  installShellFiles,
  versionCheckHook,
}:

buildGoModule (finalAttrs: {
  pname = "pgbot";
  version = "0.11.1";
  __structuredAttrs = true;

  src = fetchFromGitHub {
    owner = "pgrundev";
    repo = "pgbot";
    tag = "v${finalAttrs.version}";
    hash = "sha256-EJBCjUd86fvi3oj8eik6ijQqMzAjMeCSO5uLX7o5xrA=";
  };

  vendorHash = "sha256-9Nftl255rKXmmzKrTp74poc84ljpqPj/ydXyHYSkqrA=";

  subPackages = [ "cmd/pgbot" ];
  env.CGO_ENABLED = "0";

  ldflags = [
    "-s"
    "-w"
    "-X main.version=${finalAttrs.version}"
  ];

  nativeBuildInputs = [ installShellFiles ];

  checkPhase = ''
    runHook preCheck
    export GOFLAGS="''${GOFLAGS//-trimpath/}"
    # This test stores snapshots from 2026-09-22, which the 90-day retention now deletes.
    go test -p "$NIX_BUILD_CORES" -skip '^TestWithStore_ConfigOverrideHistory$' ./...
    runHook postCheck
  '';

  postInstall = lib.optionalString (stdenv.buildPlatform.canExecute stdenv.hostPlatform) ''
    installShellCompletion --cmd pgbot \
      --bash <($out/bin/pgbot completion bash) \
      --fish <($out/bin/pgbot completion fish) \
      --zsh <($out/bin/pgbot completion zsh)
  '';

  nativeInstallCheckInputs = [ versionCheckHook ];
  doInstallCheck = true;

  meta = {
    description = "In-database observability for PostgreSQL";
    homepage = "https://pgbot.dev";
    changelog = "https://github.com/pgrundev/pgbot/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.asl20;
    mainProgram = "pgbot";
  };
})
