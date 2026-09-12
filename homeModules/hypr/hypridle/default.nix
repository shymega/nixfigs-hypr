{
  pkgs,
  config,
  lib,
  ...
} @ args: let
  cfg = config.nixfigs.hypr.hypridle;

  hasosConfig = builtins.hasAttr "osConfig" args;

  lockScripts = import ../session-lock.nix {inherit pkgs;};
  lockPrep = lib.getExe lockScripts.lockPrep;
  unlockResume = lib.getExe lockScripts.unlockResume;
in {
  config = lib.mkIf cfg.enable {
    services.hypridle = {
      enable = true;
      settings = let
        hyprlandConfigType = config.wayland.windowManager.hyprland.configType;
        hyprlandVersion =
          if hasosConfig
          then args.osConfig.programs.hyprland.package.version or null
          else null;
        # `configType` ("hyprlang" vs "lua") is slated for removal in
        # Hyprland v0.57.0, once hyprlang config support is dropped entirely
        # and `hyprctl dispatch` always evaluates its argument as Lua. Until
        # then, the two config engines need different DPMS dispatch syntax:
        # the classic `dpms <on|off>` string for hyprlang, or the
        # `hl.dsp.dpms({ action = ... })` helper for Lua — even when invoked
        # from a plain shell (e.g. these hypridle callbacks) rather than from
        # inside Hyprland's own config. See
        # https://github.com/hyprwm/Hyprland/discussions/14255.
        mkDpms = x:
          assert lib.assertMsg (x == "on" || x == "off")
          "mkDpms: `x` must be \"on\" or \"off\", got \"${x}\"";
            lib.warnIf (hyprlandVersion != null && lib.versionAtLeast hyprlandVersion "0.57.0")
            "mkDpms: Hyprland ${hyprlandVersion} has removed `configType`; drop the hyprlang branch and the configType/hyprlandVersion plumbing from mkDpms"
            (
              if hyprlandConfigType == "hyprlang"
              then "dpms ${x}"
              else "hl.dsp.dpms({ action = \"${x}\" })"
            );
      in {
        general = {
          # Let media players (Firefox, mpv, Steam) hold off the idle timers.
          ignore_dbus_inhibit = false;
          ignore_systemd_inhibit = false;
          lock_cmd = "pidof hyprlock || hyprlock";
          on_lock_cmd = "${lockPrep} && swaync-client -dn && hyprctl dispatch '${mkDpms "off"}'";
          on_unlock_cmd = "${unlockResume} && swaync-client -df && hyprctl dispatch '${mkDpms "on"}'";
          before_sleep_cmd = "loginctl lock-session";
          after_sleep_cmd = "hyprctl dispatch '${mkDpms "on"}'";
        };
        listener = [
          {
            timeout = 150;
            on-timeout = "brightnessctl -s set 10";
            on-resume = "brightnessctl -r";
          }
          {
            timeout = 290;
            on-timeout = "loginctl lock-session";
          }
          {
            timeout = 310;
            on-timeout = "hyprctl dispatch '${mkDpms "off"}'";
            on-resume = "hyprctl dispatch '${mkDpms "on"}' && brightnessctl -r";
          }
          {
            # Hyprland wakes the monitor on any input while hyprlock is up
            # (e.g. typing a password), even with DPMS off. This re-blanks
            # the screen after 90s of no further interaction with the lock
            # screen, independent of the pre-lock idle chain above.
            timeout = 90;
            on-timeout = "pidof hyprlock && hyprctl dispatch '${mkDpms "off"}'";
          }
        ];
      };
    };
  };
}
