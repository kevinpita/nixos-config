{
  flake.modules.nixos.dni =
    {
      inputs,
      lib,
      options,
      pkgs,
      username,
      ...
    }:
    {
      imports = [ inputs.dnie-nix.nixosModules.default ];

      programs.dnie.enable = true;

      # EADTrust now serves its certificates as DER. Convert them back to PEM, so
      # that they match the hashes that autofirma-nix pins.
      programs.autofirma.truststore.package =
        options.programs.autofirma.truststore.package.default.override
          (old: {
            govTrustedCerts = map (
              cert:
              if lib.hasPrefix "eadtrust-" cert.name then
                cert.overrideAttrs {
                  postFetch = ''
                    ${lib.getExe pkgs.openssl} x509 -in "$out" -out "$TMPDIR/cert.pem"
                    mv "$TMPDIR/cert.pem" "$out"
                  '';
                }
              else
                cert
            ) old.govTrustedCerts;
          });

      # Gives the OpenSC module a path that does not change between generations.
      environment.pathsToLink = [ "/lib/pkcs11" ];

      home-manager.users.${username} =
        {
          config,
          lib,
          pkgs,
          ...
        }:
        let
          openscModule = "/run/current-system/sw/lib/pkcs11/opensc-pkcs11.so";
        in
        {
          # Chromium browsers have no policy for PKCS#11 modules. They only load
          # the modules registered in their NSS database, and they use the XDG
          # path only when ~/.pki/nssdb does not exist.
          home.activation.registerOpenscInNss = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
            nssDb="$HOME/.pki/nssdb"
            if [ ! -d "$nssDb" ]; then
              nssDb=${lib.escapeShellArg "${config.xdg.dataHome}/pki/nssdb"}
            fi
            if [ ! -e "$nssDb/cert9.db" ] && [ ! -e "$nssDb/key4.db" ]; then
              run mkdir -p -m 700 "$nssDb"
              run ${lib.getExe' pkgs.nss.tools "certutil"} -N --empty-password -d "sql:$nssDb"
            fi
            if ! grep -qsFx "library=${openscModule}" "$nssDb/pkcs11.txt"; then
              run ${lib.getExe' pkgs.nss.tools "modutil"} -force -dbdir "sql:$nssDb" \
                -add OpenSC -libfile ${openscModule}
            fi
          '';
        };
    };
}
