{
  description = "Nix flake for Google Antigravity (desktop app and CLI)";

  inputs.nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      inherit (nixpkgs) lib;
      inherit (lib.attrsets) genAttrs optionalAttrs;
      inherit (lib.lists) elem;
      inherit (lib.meta) getExe;
      inherit (lib.strings) fileContents getName;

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
        // optionalAttrs pkgs.stdenvNoCC.hostPlatform.isLinux {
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

          updateCli = pkgs.writeShellApplication {
            name = "update-antigravity-cli";
            runtimeInputs = [
              pkgs.curl
              pkgs.jq
              pkgs.nix
            ];
            text = fileContents ./scripts/update-cli.sh;
          };

          updateHub = pkgs.writeShellApplication {
            name = "update-antigravity-hub";
            runtimeInputs = [
              pkgs.curl
              pkgs.jq
              pkgs.yq-go
            ];
            text = fileContents ./scripts/update-hub.sh;
          };

          update = pkgs.writeShellApplication {
            name = "update-antigravity";
            runtimeInputs = [
              updateCli
              updateHub
            ];
            text = fileContents ./scripts/update.sh;
          };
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

      formatter = forAllSystems (system: (pkgsFor system).nixfmt);
    };
}
