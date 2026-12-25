{
  flake.modules.nixos.thinkpad-laptop =
    { lib, pkgs, ... }:
    let
      keyboardBacklightLevel = "/sys/class/leds/tpacpi::kbd_backlight/brightness_hw_changed";
      keyboardBacklightOsd = pkgs.writeTextFile {
        name = "keyboard-backlight-osd";
        destination = "/bin/keyboard-backlight-osd";
        executable = true;
        text = ''
          #!${lib.getExe pkgs.python3}
          import errno
          import os
          import select
          from subprocess import DEVNULL, run

          dms = "${lib.getExe pkgs.dux-shell}"
          percentages = {0: "0", 1: "51", 2: "100"}

          # The kernel notifies this file when the keyboard changes the level. It
          # has no data before the first change. Each read arms the next poll.
          level_file = os.open("${keyboardBacklightLevel}", os.O_RDONLY)

          def read_level():
              try:
                  return int(os.pread(level_file, 16, 0))
              except OSError as error:
                  if error.errno != errno.ENODATA:
                      raise

          def show_osd(level):
              percentage = percentages.get(level)
              if percentage is None:
                  return
              run(
                  [dms, "ipc", "call", "brightness", "set", percentage, "leds:tpacpi::kbd_backlight"],
                  stdout=DEVNULL,
                  stderr=DEVNULL,
                  check=False,
              )

          read_level()
          poller = select.poll()
          poller.register(level_file, select.POLLPRI)
          while True:
              poller.poll()
              show_osd(read_level())
        '';
      };
      micMuteLed = pkgs.writeShellApplication {
        name = "mic-mute-led";
        runtimeInputs = with pkgs; [
          pulseaudio
          systemd
        ];
        text = ''
          export LC_ALL=C

          set_led() {
            busctl call org.freedesktop.login1 /org/freedesktop/login1/session/auto \
              org.freedesktop.login1.Session SetBrightness ssu leds platform::micmute "$1"
          }

          sync_led() {
            case "$(pactl get-source-mute @DEFAULT_SOURCE@)" in
              "Mute: yes") set_led 1 ;;
              "Mute: no") set_led 0 ;;
            esac
          }

          pactl subscribe | {
            # Writing 0 detaches the kernel's audio-micmute trigger, which follows
            # the analog codec's capture switch instead of the digital microphone.
            set_led 0
            sync_led
            while read -r event; do
              case "$event" in
                *" on source #"* | *" on server"*) sync_led ;;
              esac
            done
          }
        '';
      };
    in
    {
      systemd.user.services.mic-mute-led = {
        description = "Sync the microphone mute LED with the default source";
        after = [
          "graphical-session.target"
          "pipewire-pulse.service"
          "wireplumber.service"
        ];
        partOf = [ "graphical-session.target" ];
        wantedBy = [ "graphical-session.target" ];
        unitConfig.ConditionPathExists = "/sys/class/leds/platform::micmute/brightness";
        serviceConfig = {
          ExecStart = lib.getExe micMuteLed;
          Restart = "always";
          RestartSec = 3;
        };
      };

      systemd.user.services.keyboard-backlight-osd = {
        description = "Show keyboard backlight changes in the DMS OSD";
        after = [
          "graphical-session.target"
          "dms.service"
        ];
        partOf = [ "graphical-session.target" ];
        wantedBy = [ "graphical-session.target" ];
        unitConfig.ConditionPathExists = keyboardBacklightLevel;
        serviceConfig = {
          ExecStart = "${keyboardBacklightOsd}/bin/keyboard-backlight-osd";
          Restart = "on-failure";
          RestartSec = 1;
        };
      };
    };
}
