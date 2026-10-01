{
  description = "@shymega's Nix Flake for their Hyprland configs";

  inputs = {
    # Core repos
    nixpkgs.url = "https://flakehub.com/f/NixOS/nixpkgs/*";

    # Home Environment deps
    home-manager = {
      url = "github:nix-community/home-manager?ref=release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Hyprland dependencies.
    hyprnix = {
      url = "github:shymega/hyprnix?ref=shymega/manual-bump";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.systems.follows = "systems";
    };
    hyprland.follows = "hyprnix/hyprland";
    hyprland-plugins = {
      url = "github:hyprwm/hyprland-plugins?ref=v0.55.0";
      inputs.hyprland.follows = "hyprland"; # Prevents version mismatch.
    };
    split-monitor-workspaces = {
      url = "github:Duckonaut/split-monitor-workspaces?ref=v0.55.4";
      inputs.hyprland.follows = "hyprland";
    };
    hy3 = {
      url = "github:outfoxxed/hy3?ref=hl0.55.0";
      # hy3 tracks Hyprland's main branch; follow to keep the plugin build in sync.
      inputs.hyprland.follows = "hyprland";
    };
    snappy-switcher = {
      url = "github:OpalAayan/snappy-switcher?rev=0957cd612fadf80fa95034515cb6fa2c163e497e";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    hyprlock = {
      # Stock hyprlock (any version) aborts with SIGABRT the instant it
      # loses its Wayland connection to Hyprland for *any* reason --
      # shutdown, DPMS monitor power-cycling, hotplugging a display --
      # instead of exiting cleanly (RASSERT at hyprlock.cpp:412, tracked
      # upstream as hyprwm/hyprlock #991). The fix
      # (hyprwm/hyprlock #1052, "handle compositor connection loss
      # gracefully instead of aborting") is unmerged and doesn't apply
      # cleanly to the stock release as a patch, so this pins straight to
      # that PR's own commit -- a complete, self-contained buildable tree
      # with the fix already in it. hyprlock only talks to Hyprland over
      # stable public Wayland protocols (session-lock, layer-shell,
      # screencopy), so it doesn't need to track the compositor's own
      # hyprutils/hyprland version.
      url = "github:hyprwm/hyprlock/d1ebb16b9a072ca98658cb7938fb9cbfae1bff36";
    };
    nixfigs-wallpapers = {
      url = "github:shymega/nixfigs-wallpapers";
      flake = false;
    };

    # Hyprland theme (W2K)
    hypr-dotw2k = {
      url = "github:shymega/hypr-dotw2k";
      inputs.hyprnix.follows = "hyprnix";
      inputs.home-manager.follows = "home-manager";
      inputs.hyprland-plugins.follows = "hyprland-plugins";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.snappy-switcher.follows = "snappy-switcher";
    };

    # Flake utils
    systems.url = "github:nix-systems/triplet";
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };
    ez-configs = {
      url = "github:ehllie/ez-configs";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
    };
  };

  outputs = inputs: let
    inherit (inputs) self;
  in
    with inputs;
      flake-parts.lib.mkFlake {inherit inputs;} {
        imports = [
          ez-configs.flakeModule
        ];
        systems = import systems;

        ezConfigs = {
          earlyModuleArgs = {
            inherit inputs;
          };
          home = {
            modulesDirectory = ./homeModules;
          };
        };

        perSystem = {
          config,
          pkgs,
          lib,
          self,
          ...
        }: {};

        flake = {
          overlays.default = import ./overlays {inherit inputs;};
        };
      };
}
