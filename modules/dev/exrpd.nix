{
  flake.modules.nixos.development =
    {
      lib,
      pkgs,
      username,
      ...
    }:
    let
      profile =
        {
          name,
          network,
          chainId,
          node,
          package ? pkgs.exrpd,
        }:
        let
          home = ".exrpd/${network}";
        in
        {
          home.packages = [
            (pkgs.writeShellApplication {
              inherit name;
              text = ''
                exec ${lib.getExe package} --home "$HOME/${home}" "$@"
              '';
            })
          ];
          home.file."${home}/config/client.toml".text = ''
            chain-id = "${chainId}"
            node = "${node}"
          '';
        };
    in
    {
      home-manager.users.${username} = lib.mkMerge [
        (profile {
          name = "mexrpd";
          network = "mainnet";
          chainId = "xrplevm_1440000-1";
          node = "https://cosmos-rpc.xrplevm.org:443";
        })
        (profile {
          name = "texrpd";
          network = "testnet";
          chainId = "xrplevm_1449000-1";
          node = "https://cosmos-rpc.testnet.xrplevm.org:443";
        })
        (profile {
          name = "dexrpd";
          network = "devnet";
          chainId = "xrplevm_1449900-1";
          node = "https://cosmos-rpc.devnet.xrplevm.org:443";
          package = pkgs.exrpd.override {
            release = {
              version = "12.0.0-rc.2";
              hash = "sha256-bSqM33fVIRtLhrnOS8EQZ1Pt/7jT+onRKVXGKTW7rw0=";
            };
          };
        })
      ];
    };
}
