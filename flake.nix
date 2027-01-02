{
  description = "Obriy — modular Wayland desktop shell built with Quickshell, Rust, and Qt6";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs =
    { self, nixpkgs }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
      version = nixpkgs.lib.strings.trim (builtins.readFile ./VERSION);
    in
    {
      packages = forAllSystems (
        pkgs:
        let
          lib = pkgs.lib;

          # `native/qsua/build.rs` reads `../../VERSION`, so keep root VERSION + native/
          # while stripping local build artifacts and C++ qsua-fast sources.
          qsuaSrc = lib.cleanSourceWith {
            src = ./.;
            filter =
              path: _type:
              let
                rel = lib.removePrefix (toString ./. + "/") (toString path);
              in
              rel == "VERSION"
              || rel == "native"
              || (
                lib.hasPrefix "native/" rel
                && !(lib.hasPrefix "native/target" rel)
                && !(lib.hasPrefix "native/qsua-fast" rel)
              );
          };

          qsuaFastSrc = lib.cleanSourceWith {
            src = ./native/qsua-fast;
            filter =
              path: _type:
              let
                base = baseNameOf path;
              in
              base != "build" && base != ".git";
          };

          shellSrc = lib.cleanSourceWith {
            src = ./.;
            filter =
              path: _type:
              let
                base = baseNameOf path;
                rel = lib.removePrefix (toString ./. + "/") (toString path);
                forbiddenExact = [
                  "palette.json"
                  "bin"
                  "plugins"
                  "target"
                  "build"
                  ".git"
                  ".p0-baseline"
                  "qithub-realese"
                  "site"
                  "FUTURE"
                  "__pycache__"
                ];
                forbiddenPrefixes = [
                  "settings.json"
                  "widgets.json"
                  "ai_secrets.json"
                  "desktop-icons.json"
                  "widget-notes-"
                  "widget-tasks-"
                ];
              in
              !(builtins.elem base forbiddenExact)
              && !(lib.any (p: lib.hasPrefix p base) forbiddenPrefixes)
              && !(lib.hasSuffix ".so" base)
              && !(lib.hasSuffix ".bak" base)
              && !(lib.hasPrefix "native/" rel);
          };

          # Pure-Rust workspace + runtime dlopen for PAM (`qsua auth`) and PipeWire (`qsua media`).
          qsua = pkgs.rustPlatform.buildRustPackage {
            pname = "qsua";
            inherit version;
            src = qsuaSrc;
            sourceRoot = "${qsuaSrc.name}/native";
            cargoLock.lockFile = ./native/Cargo.lock;
            cargoBuildFlags = [
              "-p"
              "qsua"
            ];
            cargoTestFlags = [ "--workspace" ];

            postFixup = ''
              patchelf --add-rpath "${lib.makeLibraryPath [ pkgs.linux-pam pkgs.pipewire ]}" "$out/bin/qsua"
            '';

            meta = {
              description = "Unified multi-call native Rust backend for Obriy";
              homepage = "https://github.com/un11on/Obriy";
              license = lib.licenses.gpl3Only;
              platforms = systems;
              mainProgram = "qsua";
            };
          };

          # Native C++ Qt6 Scene Graph plugin (`QsuaFast`: FastSpectrum, FastParticles, FastQrCode, etc.).
          qsua-fast = pkgs.stdenv.mkDerivation {
            pname = "qsua-fast";
            inherit version;
            src = qsuaFastSrc;

            nativeBuildInputs = [
              pkgs.cmake
              pkgs.ninja
            ];
            buildInputs = [
              pkgs.qt6.qtbase
              pkgs.qt6.qtdeclarative
            ];
            dontWrapQtApps = true;
            cmakeFlags = [ "-DCMAKE_BUILD_TYPE=Release" ];

            installPhase = ''
              runHook preInstall
              mkdir -p "$out/lib/qt-6/qml/QsuaFast"
              cp -a QsuaFast/qmldir QsuaFast/libQsuaFast*.so* "$out/lib/qt-6/qml/QsuaFast/"
              if ls QsuaFast/*.qmltypes >/dev/null 2>&1; then
                cp -a QsuaFast/*.qmltypes "$out/lib/qt-6/qml/QsuaFast/"
              fi
              runHook postInstall
            '';

            meta = {
              description = "Native Qt6 Scene Graph QML plugin for Obriy";
              homepage = "https://github.com/un11on/Obriy";
              license = lib.licenses.gpl3Only;
              platforms = systems;
            };
          };

          # External CLI helpers invoked by QML services and `scripts/*`.
          # All `scripts/*.py` use Python 3 stdlib only.
          runtimeDeps = [
            pkgs.bash
            pkgs.coreutils
            pkgs.gnugrep
            pkgs.gawk
            pkgs.gnused
            pkgs.findutils
            pkgs.procps
            pkgs.util-linux
            pkgs.gnutar
            pkgs.gzip
            pkgs.curl
            pkgs.python3
            pkgs.wl-clipboard
            pkgs.slurp
            pkgs.grim
            pkgs.wf-recorder
            pkgs.ffmpeg
            pkgs.pulseaudio
            pkgs.pipewire
            pkgs.brightnessctl
            pkgs.ddcutil
            pkgs.xdg-utils
            pkgs.xdg-user-dirs
            pkgs.libnotify
            pkgs.fontconfig
            pkgs.zenity
          ];

          quickshellua = pkgs.stdenv.mkDerivation {
            pname = "quickshellua";
            inherit version;
            src = shellSrc;

            nativeBuildInputs = [ pkgs.makeWrapper ];
            dontBuild = true;

            installPhase = ''
              runHook preInstall
              mkdir -p "$out/share/quickshellua/assets" "$out/bin"

              cp -a shell.qml components scripts shaders docs VERSION "$out/share/quickshellua/"
              cp -a assets/obriy-wallpaper.jpg "$out/share/quickshellua/assets/"

              ln -s "${qsua}/bin/qsua" "$out/bin/qsua"
              ln -s "${qsua}/bin/qsua" "$out/bin/wave"

              makeWrapper "${pkgs.quickshell}/bin/quickshell" "$out/bin/quickshellua" \
                --add-flags "-p $out/share/quickshellua/shell.qml" \
                --set QSUA_IMMUTABLE 1 \
                --set QSUA_SHELL_DIR "$out/share/quickshellua" \
                --set QSUA_BIN "${qsua}/bin/qsua" \
                --set MALLOC_ARENA_MAX 2 \
                --set MALLOC_TRIM_THRESHOLD_ 131072 \
                --prefix QML_IMPORT_PATH : "${qsua-fast}/lib/qt-6/qml" \
                --prefix PATH : "${lib.makeBinPath runtimeDeps}"

              # Idempotent flock-guarded launcher (waits for WAYLAND_DISPLAY + stops competing shells).
              makeWrapper "$out/share/quickshellua/scripts/obriy-launch.sh" "$out/bin/obriy-launch" \
                --add-flags "--shell-dir $out/share/quickshellua" \
                --set QSUA_IMMUTABLE 1 \
                --set QSUA_SHELL_DIR "$out/share/quickshellua" \
                --set QSUA_BIN "${qsua}/bin/qsua" \
                --set OBRIY_QUICKSHELL_BIN "${pkgs.quickshell}/bin/quickshell" \
                --prefix QML_IMPORT_PATH : "${qsua-fast}/lib/qt-6/qml" \
                --prefix PATH : "${lib.makeBinPath runtimeDeps}"

              # Stable IPC wrapper so compositor keybinds never depend on /nix/store hashes.
              makeWrapper "${pkgs.quickshell}/bin/quickshell" "$out/bin/quickshellua-ctl" \
                --add-flags "ipc -p $out/share/quickshellua/shell.qml"

              runHook postInstall
            '';

            meta = {
              description = "Obriy desktop shell for Hyprland, Sway, and Niri";
              homepage = "https://github.com/un11on/Obriy";
              license = lib.licenses.gpl3Only;
              platforms = systems;
              mainProgram = "quickshellua";
            };
          };
        in
        {
          inherit qsua qsua-fast quickshellua;
          default = quickshellua;
        }
      );

      apps = forAllSystems (
        pkgs:
        let
          p = self.packages.${pkgs.stdenv.hostPlatform.system};
        in
        {
          default = {
            type = "app";
            program = "${p.quickshellua}/bin/quickshellua";
          };
          quickshellua = {
            type = "app";
            program = "${p.quickshellua}/bin/quickshellua";
          };
          quickshellua-ctl = {
            type = "app";
            program = "${p.quickshellua}/bin/quickshellua-ctl";
          };
          qsua = {
            type = "app";
            program = "${p.qsua}/bin/qsua";
          };
        }
      );

      homeManagerModules = rec {
        quickshellua = import ./nix/hm-module.nix self;
        default = quickshellua;
      };

      nixosModules = rec {
        quickshellua = import ./nix/nixos-module.nix;
        default = quickshellua;
      };
    };
}
