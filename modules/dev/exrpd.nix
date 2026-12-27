{
  flake.modules.nixos.development =
    {
      lib,
      pkgs,
      username,
      ...
    }:
    let
      releases = lib.importJSON ../../exrpd/releases.json;
      packageFor =
        network:
        if releases.${network} == releases.mainnet then
          pkgs.exrpd
        else
          pkgs.exrpd.override { release = releases.${network}; };
      profile =
        {
          name,
          network,
          chainId,
          node,
          package ? packageFor network,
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
        })
      ];
    };
}
