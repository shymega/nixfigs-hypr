{
  pkgs,
  config,
  lib,
  inputs,
  ...
}: let
  cfg = config.nixfigs.hypr.hyprlock;

  hyprlockPackage = inputs.hyprlock.packages.${pkgs.stdenv.hostPlatform.system}.hyprlock;
  lockScripts = import ../session-lock.nix {inherit pkgs hyprlockPackage;};
  hyprlockLaunch = lib.getExe lockScripts.hyprlockLaunch;
in {
  config = lib.mkIf cfg.enable {
    programs.hyprlock = {
      enable = true;
      # See the `hyprlock` flake input: stock hyprlock SIGABRTs the instant it
      # loses its Wayland connection to Hyprland (shutdown, DPMS power-cycling
      # a monitor, hotplugging a display -- hyprwm/hyprlock #991), instead of
      # exiting cleanly. This is built from the unmerged upstream fix
      # (hyprwm/hyprlock #1052) so it doesn't abort in the first place.
      # `hyprlock-shutdown-guard` and `hyprlock-watchdog` below are additional
      # layers on top, not a replacement: even a clean `exit(1)` on connection
      # loss leaves the session locked with no locker UI ("oopsie daisy") until
      # something relaunches hyprlock.
      package = hyprlockPackage;
      settings = {
        general = {
          hide_cursor = true;
          ignore_empty_input = true;
        };

        # None of these hosts have a fingerprint reader, but hyprlock's
        # fingerprint auth backend is on by default and, once enabled, opens a
        # system D-Bus connection whose fd it polls in the main event loop
        # alongside the Wayland fd -- one more fd that can POLLHUP and (on
        # stock hyprlock) abort it. Not load-bearing now that `package` above
        # is built from the graceful-disconnect fix, but there's no reason to
        # keep an unused dbus connection open either.
        auth.fingerprint.enabled = false;

        animations.enabled = true;
        bezier = ["easeOutQuint, 0.23, 1, 0.32, 1"];
        animation = [
          "fadeIn, 1, 3, easeOutQuint"
          "fadeOut, 1, 3, easeOutQuint"
        ];
        background = [
          {
            path = "screenshot";
            blur_passes = 3;
            blur_size = 8;
          }
        ];

        label = [
          {
            monitor = "";
            text = "$TIME";
            font_size = 64;
            font_family = "sans-serif";
            color = "rgb(202, 211, 245)";
            position = "0, 160";
            halign = "center";
            valign = "center";
            shadow_passes = 2;
          }
          {
            monitor = "";
            text = "cmd[update:3600000] date +'%A, %d %B'";
            font_size = 20;
            font_family = "sans-serif";
            color = "rgb(202, 211, 245)";
            position = "0, 90";
            halign = "center";
            valign = "center";
            shadow_passes = 2;
          }
        ];

        input-field = [
          {
            size = "200, 50";
            position = "0, -80";
            monitor = "";
            dots_center = true;
            fade_on_empty = false;
            font_color = "rgb(202, 211, 245)";
            inner_color = "rgb(91, 96, 120)";
            outer_color = "rgb(24, 25, 38)";
            outline_thickness = 5;
            placeholder_text = "<span foreground=\"##cad3f5\">Password...</span>";
            shadow_passes = 2;
          }
        ];
      };
    };

    # Belt-and-suspenders on top of the graceful-disconnect fix baked into
    # `programs.hyprlock.package` above: proactively SIGUSR1s hyprlock (its
    # documented graceful-unlock signal) the moment logind announces a
    # shutdown, so it exits cleanly *before* Hyprland's socket disappears
    # instead of racing the teardown at all. Holds a `shutdown`
    # delay-inhibitor so systemd-logind blocks poweroff/reboot just long
    # enough for this to happen.
    systemd.user.services.hyprlock-shutdown-guard = {
      Unit = {
        Description = "SIGUSR1 hyprlock before shutdown so it exits cleanly instead of racing the teardown";
        PartOf = ["graphical-session.target"];
        After = ["graphical-session.target"];
      };
      Service = {
        ExecStart = lib.getExe (pkgs.writeShellScriptBin "hyprlock-shutdown-guard" ''
          set -euo pipefail
          while true; do
            ${pkgs.systemd}/bin/systemd-inhibit --what=shutdown --mode=delay \
              --who="hyprlock-shutdown-guard" \
              --why="let hyprlock exit cleanly before Hyprland's Wayland socket disappears" \
              ${lib.getExe pkgs.bash} -c '
                ${pkgs.glib}/bin/gdbus monitor --system --dest org.freedesktop.login1 \
                  --object-path /org/freedesktop/login1 2>/dev/null |
                  grep -qm1 "PrepareForShutdown"
                ${pkgs.procps}/bin/pkill -SIGUSR1 -x hyprlock || true
              '
          done
        '');
        Restart = "always";
        RestartSec = 1;
      };
      Install.WantedBy = ["graphical-session.target"];
    };

    # Second safety net: even with the graceful-disconnect fix, a hyprlock
    # that exits (cleanly or otherwise) while the session is still locked
    # leaves ext-session-lock active with no locker UI to type a password
    # into -- Hyprland's "oopsie daisy" screen. Poll for that specific state
    # (locked per logind, but no hyprlock process) and relaunch it, so a
    # crash anywhere this doesn't otherwise catch (e.g. a future regression,
    # or a completely different abort) still self-heals instead of requiring
    # a manual restart.
    #
    # Relaunches go through `hyprlockLaunch` (session-lock.nix), which
    # serializes against hypridle's own `lock_cmd` so this poll can never
    # spawn a duplicate hyprlock racing another for the ext-session-lock-v1
    # grab. That race used to hot-loop this watchdog every 3s indefinitely
    # once ext-session-lock-v1 got stuck refusing new clients (146 failed
    # "Couldn't bind" attempts in 8 minutes, observed 2026-09-18 -- the
    # SIGABRT itself was already fixed by 969a231, this was a second bug in
    # the recovery path). The backoff below is a second layer on top: if a
    # relaunch attempt doesn't leave hyprlock running a second later (e.g.
    # ext-session-lock-v1 itself is refusing binds, which flock can't fix),
    # back off up to 30s between attempts instead of hammering it.
    systemd.user.services.hyprlock-watchdog = {
      Unit = {
        Description = "Relaunch hyprlock if it dies while the session is still locked";
        PartOf = ["graphical-session.target"];
        After = ["graphical-session.target"];
      };
      Service = {
        ExecStart = lib.getExe (pkgs.writeShellScriptBin "hyprlock-watchdog" ''
          set -euo pipefail
          backoff=3
          while true; do
            sleep "$backoff"
            locked="$(${pkgs.systemd}/bin/loginctl show-session "''${XDG_SESSION_ID:-}" -p LockedHint --value 2>/dev/null || true)"
            if [ "$locked" = "yes" ] && ! ${pkgs.procps}/bin/pidof hyprlock >/dev/null 2>&1; then
              ${hyprlockLaunch} &
              disown
              sleep 1
              if ${pkgs.procps}/bin/pidof hyprlock >/dev/null 2>&1; then
                backoff=3
              else
                backoff=$(( backoff < 30 ? backoff * 2 : 30 ))
              fi
            else
              backoff=3
            fi
          done
        '');
        Restart = "always";
        RestartSec = 1;
      };
      Install.WantedBy = ["graphical-session.target"];
    };
  };
}
