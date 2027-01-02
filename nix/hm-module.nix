self:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.programs.quickshellua;
  defaultPackage = self.packages.${pkgs.stdenv.hostPlatform.system}.quickshellua;
in
{
  options.programs.quickshellua = {
    enable = lib.mkEnableOption "QuickShellUA desktop shell";

    package = lib.mkOption {
      type = lib.types.package;
      default = defaultPackage;
      defaultText = lib.literalExpression "inputs.quickshellua.packages.\${pkgs.stdenv.hostPlatform.system}.quickshellua";
      description = "The QuickShellUA package to install.";
    };

    initialSettings = lib.mkOption {
      type = lib.types.attrs;
      default = { };
      example = lib.literalExpression ''
        {
          Interface = {
            language = "en";
          };
          Panel = {
            position = "top";
            barStyle = "islands";
          };
        }
      '';
      description = ''
        Initial JSON written once to `$XDG_CONFIG_HOME/quickshellua/settings.json`
        only when this option is non-empty and the target file does not yet exist.
        Leaving it empty (`{ }`) preserves one-time migration from legacy
        `~/.config/quickshell/settings.json` and lets the shell UI own mutations.
      '';
    };

    systemd.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Whether to enable the Obriy systemd user service.";
    };

    keepOtherShells = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Pass --keep-other-shells to obriy-launch so other bars/notification daemons are not stopped.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ cfg.package ];

    # Never symlink settings.json into /nix/store (the UI writes atomically via QSaveFile).
    # Only seed settings.json when initialSettings is explicitly non-empty and no file exists,
    # so the default `{ }` does not block Config.qml's one-time legacy migration.
    home.activation.quickshelluaInit = lib.mkIf (cfg.initialSettings != { }) (
      lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        qsua_cfg_dir="${config.xdg.configHome}/quickshellua"
        $DRY_RUN_CMD mkdir -p "$qsua_cfg_dir"
        if [ ! -f "$qsua_cfg_dir/settings.json" ]; then
          $DRY_RUN_CMD cp --no-preserve=mode ${pkgs.writeText "quickshellua-initial-settings.json" (builtins.toJSON cfg.initialSettings)} "$qsua_cfg_dir/settings.json"
        fi
      ''
    );

    systemd.user.services.quickshellua = lib.mkIf cfg.systemd.enable {
      Unit = {
        Description = "Obriy desktop shell";
        PartOf = [ "graphical-session.target" ];
        After = [ "graphical-session.target" ];
        ConditionEnvironment = "WAYLAND_DISPLAY";
        StartLimitBurst = 5;
        StartLimitIntervalSec = 30;
      };
      Service = {
        ExecStart = "${cfg.package}/bin/obriy-launch${lib.optionalString cfg.keepOtherShells " --keep-other-shells"}";
        Restart = "on-failure";
        RestartSec = "1s";
      };
      Install = {
        WantedBy = [ "graphical-session.target" ];
      };
    };
  };
}
