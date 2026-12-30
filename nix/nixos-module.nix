{
  config,
  lib,
  ...
}:
let
  cfg = config.programs.quickshellua.systemSupport;
  extraUserGroups =
    lib.optional cfg.enableI2c "i2c"
    ++ lib.optional cfg.enableInputGroup "input";
in
{
  options.programs.quickshellua.systemSupport = {
    enable = lib.mkEnableOption "QuickShellUA NixOS system-level hardware and D-Bus support";

    users = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "alice" ];
      description = "Users to add to the enabled hardware groups (`i2c` for DDC/CI brightness, `input` for Keystroke Visualizer).";
    };

    enableI2c = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable `hardware.i2c` and add configured users to the `i2c` group for external monitor DDC/CI control.";
    };

    enableInputGroup = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Add configured users to the `input` group so Keystroke Visualizer can read `/dev/input/event*`.";
    };

    enablePolkit = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable PolicyKit (`security.polkit`) for QuickShellUA's built-in PolkitPrompt.";
    };

    enableUPower = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable UPower (`services.upower`) for battery and power telemetry.";
    };

    enablePowerProfiles = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable `services.power-profiles-daemon` for power profile switching and Eco Mode.";
    };
  };

  config = lib.mkIf cfg.enable {
    hardware.i2c.enable = lib.mkIf cfg.enableI2c (lib.mkDefault true);
    security.polkit.enable = lib.mkIf cfg.enablePolkit (lib.mkDefault true);
    services.upower.enable = lib.mkIf cfg.enableUPower (lib.mkDefault true);
    services.power-profiles-daemon.enable = lib.mkIf cfg.enablePowerProfiles (lib.mkDefault true);

    users.users = lib.mkIf (cfg.users != [ ] && extraUserGroups != [ ]) (
      lib.genAttrs cfg.users (_: {
        extraGroups = extraUserGroups;
      })
    );
  };
}
