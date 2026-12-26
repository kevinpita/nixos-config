{ config, ... }:
{
  flake.modules.nixos.server =
    { pkgs, ... }:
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

      # Let the hardware watchdog reset a host whose kernel or PID 1 hangs.
      systemd.settings.Manager.RuntimeWatchdogSec = "30s";

      # Continue the boot when a stage-2 mount fails, in place of a rescue
      # shell on the local console.
      systemd.enableEmergencyMode = false;

      # A remote host that sleeps stays unreachable until someone wakes it.
      systemd.sleep.settings.Sleep = {
        AllowSuspend = "no";
        AllowHibernation = "no";
      };

      # Builds yield to the hosted services and to interactive work.
      nix = {
        daemonCPUSchedPolicy = "batch";
        daemonIOSchedClass = "idle";
      };

      systemd.oomd.enableUserSlices = true;

      services.journald.settings.Journal = {
        SystemMaxUse = "1G";
        MaxRetentionSec = "14day";
        SyncIntervalSec = "15m";
      };
      systemd.coredump.settings.Coredump.MaxUse = "512M";

      boot.kernelModules = [ "tcp_bbr" ];
      boot.kernel.sysctl = {
        "vm.dirty_background_bytes" = 67108864;
        "vm.dirty_bytes" = 268435456;
        "kernel.sched_autogroup_enabled" = 0;
        "net.ipv4.tcp_congestion_control" = "bbr";
        "net.ipv4.tcp_mtu_probing" = 1;
        "net.ipv4.tcp_rfc1337" = 1;
        "net.ipv4.conf.all.accept_redirects" = 0;
        "net.ipv4.conf.default.accept_redirects" = 0;
        "net.ipv4.conf.all.send_redirects" = 0;
        "net.ipv4.conf.default.send_redirects" = 0;
        "net.ipv6.conf.all.accept_redirects" = 0;
        "net.ipv6.conf.default.accept_redirects" = 0;
      };
    };
}
