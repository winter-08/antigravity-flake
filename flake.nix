{
  description = "Nix flake for Google Antigravity (desktop app and CLI)";

  inputs.nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      inherit (nixpkgs) lib;
      inherit (lib.attrsets) genAttrs hasAttr optionalAttrs;
      inherit (lib.lists) elem;
      inherit (lib.meta) getExe;
      inherit (lib.strings) fileContents getName;
      inherit (lib.trivial) importJSON;

      cliSources = importJSON ./pkgs/antigravity-cli/sources.json;

      supportedSystems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];

      forAllSystems = genAttrs supportedSystems;

      pkgsFor =
        system:
        import nixpkgs {
          inherit system;
          config.allowUnfreePredicate =
            pkg:
            elem (getName pkg) [
              "antigravity-cli"
              "antigravity-cli-musl"
              "antigravity-hub"
            ];
        };
    in
    {
      packages = forAllSystems (
        system:
        let
          pkgs = pkgsFor system;
          antigravity-cli = pkgs.callPackage ./pkgs/antigravity-cli/package.nix { };
          antigravity-hub = pkgs.callPackage ./pkgs/antigravity-hub/package.nix { };
        in
        {
          inherit antigravity-cli antigravity-hub;
          antigravity = antigravity-hub;
          default = antigravity-cli;
        }
        //
          optionalAttrs
            (pkgs.stdenvNoCC.hostPlatform.isLinux && hasAttr "musl" (cliSources.platforms.${system} or { }))
            {
              antigravity-cli-musl = pkgs.callPackage ./pkgs/antigravity-cli/package.nix {
                useMusl = true;
              };
            }
      );

      overlays.default = final: _prev: {
        antigravity-cli = final.callPackage ./pkgs/antigravity-cli/package.nix { };
        antigravity-cli-musl = final.callPackage ./pkgs/antigravity-cli/package.nix {
          useMusl = true;
        };
        antigravity-hub = final.callPackage ./pkgs/antigravity-hub/package.nix { };
      };

      apps = forAllSystems (
        system:
        let
          pkgs = pkgsFor system;
          agy = self.packages.${system}.antigravity-cli;
          hub = self.packages.${system}.antigravity-hub;

          updateCli = pkgs.writeScriptBin "update-antigravity-cli" ''
            #!${getExe pkgs.nushell}
            ${fileContents ./scripts/update-cli.nu}
          '';

          updateHub = pkgs.writeScriptBin "update-antigravity-hub" ''
            #!${getExe pkgs.nushell}
            ${fileContents ./scripts/update-hub.nu}
          '';

          update = pkgs.writeScriptBin "update-antigravity" ''
            #!${getExe pkgs.nushell}
            let cli_ok = try { ^${getExe updateCli}; true } catch { false }
            let hub_ok = try { ^${getExe updateHub}; true } catch { false }
            if not ($cli_ok and $hub_ok) { exit 1 }
          '';
        in
        {
          default = {
            type = "app";
            program = getExe agy;
            meta.description = "Run Antigravity CLI (agy)";
          };

          agy = {
            type = "app";
            program = getExe agy;
            meta.description = "Run Antigravity CLI (agy)";
          };

          antigravity = {
            type = "app";
            program = getExe hub;
            meta.description = "Run Antigravity desktop app";
          };

          antigravity-hub = {
            type = "app";
            program = getExe hub;
            meta.description = "Run Antigravity desktop app";
          };

          update = {
            type = "app";
            program = getExe update;
            meta.description = "Pin the newest Antigravity CLI and desktop app releases";
          };

          update-cli = {
            type = "app";
            program = getExe updateCli;
            meta.description = "Pin the newest Antigravity CLI release in pkgs/antigravity-cli/sources.json";
          };

          update-hub = {
            type = "app";
            program = getExe updateHub;
            meta.description = "Pin the newest Antigravity desktop app release in pkgs/antigravity-hub/sources.json";
          };
        }
      );

      checks = forAllSystems (
        system:
        let
          pkgs = pkgsFor system;
          agy = self.packages.${system}.antigravity-cli;
          hub = self.packages.${system}.antigravity-hub;
        in
        {
          antigravity-cli-version = pkgs.runCommand "antigravity-cli-version-check" { } ''
            ${getExe agy} --version | tee "$out"
          '';

          antigravity-hub = hub;
        }
        // optionalAttrs (hasAttr "antigravity-cli-musl" self.packages.${system}) {
          antigravity-cli-musl-version = pkgs.runCommand "antigravity-cli-musl-version-check" { } ''
            ${getExe self.packages.${system}.antigravity-cli-musl} --version | tee "$out"
          '';
        }
        // optionalAttrs pkgs.stdenvNoCC.hostPlatform.isDarwin {
          codesign-cli = pkgs.runCommand "antigravity-cli-codesign-check" { } ''
            /usr/bin/codesign --verify --strict "${agy}/libexec/agy"
            touch "$out"
          '';

          codesign-hub = pkgs.runCommand "antigravity-hub-codesign-check" { } ''
            /usr/bin/codesign --verify --deep --strict "${hub}/Applications/Antigravity.app"
            touch "$out"
          '';
        }
      );

      formatter = forAllSystems (system: (pkgsFor system).nixfmt);
    };
}
