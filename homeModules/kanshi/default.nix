{
  config,
  lib,
  ...
}: let
  cfg = config.nixfigs.kanshi;
in {
  config = lib.mkIf cfg.enable {
    services.kanshi = {
      enable = true;
      settings = import ./kanshi-config.nix;
      systemdTarget = "graphical-session.target";
    };
  };
}
