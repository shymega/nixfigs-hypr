{
  pkgs,
  config,
  lib,
  inputs,
  ...
} @ args: let
  cfg = config.nixfigs.hypr.hypridle;

  hasosConfig = builtins.hasAttr "osConfig" args;

  lockScripts = import ../session-lock.nix {
    inherit pkgs;
    hyprlockPackage = inputs.hyprlock.packages.${pkgs.stdenv.hostPlatform.system}.hyprlock;
  };
  lockPrep = lib.getExe lockScripts.lockPrep;
  unlockResume = lib.getExe lockScripts.unlockResume;
  wasScheduledWake = lib.getExe lockScripts.wasScheduledWake;
  hyprlockLaunch = lib.getExe lockScripts.hyprlockLaunch;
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
          lock_cmd = hyprlockLaunch;
          # `|| true` after swaync-client: swaync isn't guaranteed to be up
          # (or installed) on every session, and a failed DND toggle shouldn't
          # abort the rest of the lock/unlock chain.
          on_lock_cmd = "${lockPrep} && (swaync-client -dn || true) && hyprctl dispatch '${mkDpms "off"}'";
          on_unlock_cmd = "${unlockResume} && (swaync-client -df || true) && hyprctl dispatch '${mkDpms "on"}'";
          before_sleep_cmd = "loginctl lock-session";
          # hypridle's idle listener timers aren't suspend-aware and don't
          # reset across a sleep cycle (see hyprwm/hypridle #73, #178), so a
          # listener that already fired pre-suspend (e.g. the 90s lock-screen
          # re-blank below) never re-arms after resume. Restarting the
          # service gives every listener a clean slate; backgrounding it
          # avoids killing the shell mid-restart since systemctl hands the
          # request straight to systemd.
          # Skip forcing the display back on when the machine was woken by an
          # unattended RTC timer (see `wasScheduledWake`) -- nobody is there to
          # look at it, so turning it on just leaves it lit until the next
          # idle cycle catches up.
          after_sleep_cmd = "${wasScheduledWake} || hyprctl dispatch '${mkDpms "on"}'; (systemctl --user restart hypridle.service &disown)";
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
