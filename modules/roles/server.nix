{ config, ... }:
{
  flake.modules.nixos.server =
    { lib, pkgs, ... }:
    {
      imports = with config.flake.modules.nixos; [
        base
        herdr-remote-host
        mosh
        node-exporter
        podman
        tailscale
      ];

      environment.systemPackages = [ pkgs.forklab ];

      host.roles = [ "server" ];

      # Let the hardware watchdog reset a host whose kernel or PID 1 hangs for
      # 5-10 minutes (systemd pings at half the timeout).
      systemd.settings.Manager.RuntimeWatchdogSec = "10min";

      # Continue the boot when a stage-2 mount fails, in place of a rescue
      # shell on the local console.
      systemd.enableEmergencyMode = false;

      # A remote host that sleeps stays unreachable until someone wakes it.
      systemd.sleep.settings.Sleep = {
        AllowSuspend = "no";
        AllowHibernation = "no";
      };

      systemd.oomd.enableUserSlices = true;

      # Cap persistent journal and coredump growth to limit SSD wear.
      services.journald.settings.Journal = {
        SystemMaxUse = "1G";
        MaxRetentionSec = "14day";
        SyncIntervalSec = "15m";
      };
      systemd.coredump.settings.Coredump = {
        MaxUse = "512M";
        ProcessSizeMax = "256M";
        ExternalSizeMax = "256M";
      };

      # Replace systemd's default tmp.conf (10d) so on-disk /tmp stays small on
      # long-running hosts without adding a second /tmp cleanup rule.
      environment.etc."tmpfiles.d/tmp.conf".text = ''
        q /tmp 1777 root root 3d
        q /var/tmp 1777 root root 30d
      '';

      # Keep servers on the LTS kernel for 24/7 stability.
      boot.kernelPackages = lib.mkDefault pkgs.linuxPackages;

      # Block legacy network protocols with a history of kernel CVEs.
      boot.blacklistedKernelModules = [
        "dccp"
        "sctp"
        "rds"
        "tipc"
      ];

      # Reboot automatically after a kernel panic, enable BBR congestion
      # control, and keep directory/inode caches longer in RAM.
      boot.kernelModules = [
        "sch_fq"
        "tcp_bbr"
      ];
      boot.kernel.sysctl = {
        "kernel.panic" = 10;
        "kernel.yama.ptrace_scope" = 1;
        "net.core.default_qdisc" = lib.mkDefault "fq";
        "net.ipv4.tcp_congestion_control" = "bbr";
        "net.ipv4.tcp_mtu_probing" = 1;
        "vm.vfs_cache_pressure" = 50;
        "vm.dirty_background_bytes" = 67108864;
        "vm.dirty_bytes" = 268435456;
        "kernel.sched_autogroup_enabled" = 0;
        "net.ipv4.tcp_rfc1337" = 1;
        "net.ipv4.conf.all.accept_redirects" = 0;
        "net.ipv4.conf.default.accept_redirects" = 0;
        "net.ipv4.conf.all.send_redirects" = 0;
        "net.ipv4.conf.default.send_redirects" = 0;
        "net.ipv6.conf.all.accept_redirects" = 0;
        "net.ipv6.conf.default.accept_redirects" = 0;
      };

      # Builds yield to the hosted services and to interactive work.
      nix = {
        daemonCPUSchedPolicy = "batch";
        daemonIOSchedClass = "idle";
      };
    };
}
