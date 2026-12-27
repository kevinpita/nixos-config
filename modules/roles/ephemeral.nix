{ config, ... }:
{
  # A host that lives for one task and that an agent may break, such as a
  # sandbox VM. It has the command-line environment of a server. It imports
  # `cli` in place of `base`, so it has no secret and no tailnet access.
  flake.modules.nixos.ephemeral =
    { username, ... }:
    let
      repo = "/home/${username}/nixos-config";
      # The shared aspects link these files from the repository checkout,
      # which this host does not have.
      repoFiles = {
        "agy/settings.json" = ../../agy/settings.json;
        "omp/config.yml" = ../../omp/config.yml;
        "omp/WATCHDOG.yml" = ../../omp/WATCHDOG.yml;
        "herdr/config.toml" = ../../herdr/config.toml;
        "modules/dev/ai/claude-settings.json" = ../dev/ai/claude-settings.json;
      };
    in
    {
      imports = with config.flake.modules.nixos; [
        cli
        development
        herdr-remote-host
        podman
      ];

      host.roles = [ "ephemeral" ];

      # The exporter serves its metrics on the tailnet.
      services.podman-exporter.enable = false;

      # An agent on this host may change anything in it.
      security.sudo.wheelNeedsPassword = false;

      home-manager.users.${username} =
        { lib, ... }:
        {
          # The signing key stays on the other hosts.
          programs.git = {
            signing.signByDefault = lib.mkForce false;
            settings.tag.gpgsign = lib.mkForce false;
          };

          home.activation.installRepoFiles = lib.hm.dag.entryAfter [ "writeBoundary" ] (
            lib.concatLines (
              lib.mapAttrsToList (file: source: ''
                [ -e "${repo}/${file}" ] || run install -D -m 644 ${source} "${repo}/${file}"
              '') repoFiles
            )
          );
        };
    };
}
