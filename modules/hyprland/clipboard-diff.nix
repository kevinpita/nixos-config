{
  flake.modules.nixos.hyprland =
    {
      lib,
      pkgs,
      username,
      ...
    }:
    let
      src = ../../hyprland/plugins/clipboardDiff;
    in
    {
      programs.nixos-hyprland.dmsPlugins.clipboardDiff = pkgs.runCommand "clipboard-diff-plugin" { } ''
        mkdir -p $out
        cp ${src}/plugin.json ${src}/DiffWindow.qml ${src}/DiffPane.qml $out/
        cp ${
          pkgs.replaceVars "${src}/ClipboardDiff.qml" {
            python = lib.getExe pkgs.python3;
            engine = "${src}/diff.py";
            timeout = lib.getExe' pkgs.coreutils "timeout";
            wlPaste = lib.getExe' pkgs.wl-clipboard "wl-paste";
            wlCopy = lib.getExe' pkgs.wl-clipboard "wl-copy";
          }
        } $out/ClipboardDiff.qml
      '';

      home-manager.users.${username}.xdg.configFile."hypr/hyprland.lua".text = lib.mkAfter ''
        local clipboardDiffWindow = "title:^Clipboard Diff$"
        hl.bind("SUPER + SHIFT + C", function()
            if hl.get_window(clipboardDiffWindow) then
                hl.dispatch(hl.dsp.focus({ window = clipboardDiffWindow }))
            else
                hl.dispatch(hl.dsp.exec_cmd("dms ipc call clipboardDiff open"))
            end
        end)
        hl.window_rule({
            name = "clipboard-diff",
            match = { initial_title = "^Clipboard Diff$" },
            float = true,
            center = true,
        })
      '';
    };
}
