{
  flake.modules.nixos.ai-desktop =
    { pkgs, ... }:
    {
      environment.systemPackages = [
        pkgs.claude-desktop
        # OpenAI distributes the Linux Codex app as this package.
        pkgs.chatgpt
      ];
    };
}
