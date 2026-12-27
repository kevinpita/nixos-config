{
  flake.modules.nixos.base =
    {
      config,
      lib,
      pkgs,
      username,
      ...
    }:
    {
      users.groups = {
        _laurel = { };
        audit-read = { };
      };

      users.users._laurel = {
        description = "Laurel auditd JSON log processor";
        isSystemUser = true;
        group = "_laurel";
      };

      systemd.tmpfiles.rules = [
        "d /var/log/laurel 0750 _laurel audit-read -"
      ];

      environment.etc."laurel/config.toml".text = ''
        directory = "/var/log/laurel"
        user = "_laurel"
        input = "stdin"

        [auditlog]
        file = "audit.log"
        size = 10000000
        generations = 5
        read-groups = [ "audit-read" ]

        [transform]
        execve-argv = [ "array" ]

        [translate]
        user-db = true
        universal = true
        drop-raw = false

        [enrich]
        execve-env = []
        container = true
        pid = true
        parent-info = true
      '';

      security.audit = {
        enable = true;
        backlogLimit = 8192;
        failureMode = "printk";
        rules = [
          # Ignore paths that do not exist on a given host (for example,
          # desktop autostart directories on headless servers).
          "-i"

          # Identity and privilege escalation files.
          "-w /etc/passwd -p wa -k identity"
          "-w /etc/shadow -p wa -k identity"
          "-w /etc/group -p wa -k identity"
          "-w /etc/gshadow -p wa -k identity"
          "-w /etc/sudoers -p wa -k identity"
          "-w /etc/sudoers.d -p wa -k identity"

          # Persistence paths.
          "-w /etc/ssh -p wa -k persistence"
          "-w /root/.ssh -p wa -k persistence"
          "-w /home/${username}/.ssh -p wa -k persistence"
          "-w /home/${username}/.config/systemd/user -p wa -k persistence"
          "-w /home/${username}/.config/autostart -p wa -k persistence"
          "-w /var/spool/cron -p wa -k persistence"

          # Host age key used by sops-nix.
          "-w /var/lib/sops-nix/key.txt -p rwa -k sops_key"

          # Kernel module loading and removal (rootkit indicator).
          "-a always,exit -F arch=b64 -S init_module,finit_module,delete_module -k kernel_modules"
        ];
      };

      security.auditd = {
        enable = true;
        settings = {
          max_log_file = 8;
          num_logs = 3;
          max_log_file_action = "rotate";
        };
        plugins.laurel = {
          active = true;
          direction = "out";
          path = lib.getExe' pkgs.laurel "laurel";
          format = "string";
          args = [
            "--config"
            "/etc/laurel/config.toml"
          ];
        };
      };

      systemd.services.auditd.restartTriggers = [
        config.environment.etc."laurel/config.toml".source
      ];
    };
}
