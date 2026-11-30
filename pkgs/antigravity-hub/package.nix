{
  lib,
  stdenv,
  fetchurl,
  alsa-lib,
  at-spi2-atk,
  at-spi2-core,
  atk,
  autoPatchelfHook,
  cairo,
  cups,
  dbus,
  dpkg,
  expat,
  glib,
  glibc,
  gsettings-desktop-schemas,
  gtk3,
  libGL,
  libgbm,
  libnotify,
  libpulseaudio,
  libsecret,
  libx11,
  libxcb,
  libxcomposite,
  libxdamage,
  libxext,
  libxfixes,
  libxkbcommon,
  libxrandr,
  makeShellWrapper,
  nspr,
  nss,
  pango,
  patchelf,
  pipewire,
  systemdLibs,
  unzip,
  wrapGAppsHook3,
  commandLineArgs ? "",
  extraRuntimeInputs ? [ ],
}:
let
  inherit (lib.attrsets) attrNames optionalAttrs;
  inherit (lib.lists) optional optionals singleton;
  inherit (lib.strings) escapeShellArg makeBinPath optionalString;
  inherit (lib.trivial) importJSON;

  sources = importJSON ./sources.json;
  inherit (sources) version;

  system = stdenv.hostPlatform.system;
  isLinux = stdenv.hostPlatform.isLinux;
  isDarwin = stdenv.hostPlatform.isDarwin;

  asset = sources.platforms.${system} or (throw "antigravity-hub: unsupported system ${system}");

  runtimePath = makeBinPath extraRuntimeInputs;
in
stdenv.mkDerivation (
  {
    pname = "antigravity-hub";
    inherit version;

    strictDeps = true;
    __structuredAttrs = true;

    src = fetchurl {
      inherit (asset) url hash;
    };

    dontConfigure = true;
    dontBuild = true;
    # Preserves macOS code signatures inside Antigravity.app.
    dontFixup = isDarwin;
    # Wrapper is created in postFixup on Linux to include Wayland and user flags.
    dontWrapGApps = true;

    nativeBuildInputs =
      optionals isLinux [
        autoPatchelfHook
        dpkg
        makeShellWrapper
        wrapGAppsHook3
      ]
      ++ optionals isDarwin [
        makeShellWrapper
        unzip
      ];

    buildInputs = optionals isLinux [
      alsa-lib
      at-spi2-atk
      at-spi2-core
      atk
      cairo
      cups
      dbus
      expat
      glib
      glibc
      gsettings-desktop-schemas
      gtk3
      libgbm
      libx11
      libxcb
      libxcomposite
      libxdamage
      libxext
      libxfixes
      libxkbcommon
      libxrandr
      nspr
      nss
      pango
      systemdLibs
    ];

    # Loaded via dlopen() by Electron, so autoPatchelfHook cannot discover them.
    runtimeDependencies = optionals isLinux (
      map lib.getLib [
        libnotify
        libpulseaudio
        libsecret
        pipewire
      ]
    );

    # Bundled ANGLE libraries dlopen() libGL, and hosts running envfs
    # (/lib -> /usr/lib) need an explicit glibc DT_RUNPATH on patched ELFs.
    appendRunpaths = optionals isLinux [
      "${lib.getLib libGL}/lib"
      "${lib.getLib glibc}/lib"
    ];

    installPhase =
      if isDarwin then
        /* bash */ ''
          runHook preInstall

          mkdir -p "$out/Applications/Antigravity.app" "$out/bin"
          cp -a . "$out/Applications/Antigravity.app"

          wrapperArgs=()
          ${optionalString (extraRuntimeInputs != [ ]) ''wrapperArgs+=(--suffix PATH : "${runtimePath}")''}
          ${optionalString (
            commandLineArgs != ""
          ) "wrapperArgs+=(--add-flags ${escapeShellArg commandLineArgs})"}
          makeShellWrapper "$out/Applications/Antigravity.app/Contents/MacOS/Antigravity" "$out/bin/antigravity" \
            "''${wrapperArgs[@]}"

          runHook postInstall
        ''
      else
        /* bash */ ''
          runHook preInstall

          mkdir -p "$out/share/antigravity" "$out/share/applications" "$out/share/icons"
          cp -a opt/Antigravity/. "$out/share/antigravity/"
          cp -a usr/share/icons/. "$out/share/icons/"

          install -Dm644 usr/share/applications/antigravity.desktop \
            "$out/share/applications/antigravity.desktop"
          substituteInPlace "$out/share/applications/antigravity.desktop" \
            --replace-fail "/opt/Antigravity/antigravity" "antigravity"

          runHook postInstall
        '';

    # wrapGAppsHook3 uses makeBinaryWrapper, which cannot expand shell variables
    # in --add-flags, so we use makeShellWrapper here.
    postFixup = optionalString isLinux /* bash */ ''
      wrapperArgs=("''${gappsWrapperArgs[@]}")
      ${optionalString (extraRuntimeInputs != [ ]) ''wrapperArgs+=(--suffix PATH : "${runtimePath}")''}
      wrapperArgs+=(--add-flags "\''${NIXOS_OZONE_WL:+\''${WAYLAND_DISPLAY:+--ozone-platform-hint=auto --enable-features=WaylandWindowDecorations}}")
      ${optionalString (
        commandLineArgs != ""
      ) "wrapperArgs+=(--add-flags ${escapeShellArg commandLineArgs})"}
      makeShellWrapper "$out/share/antigravity/antigravity" "$out/bin/antigravity" \
        "''${wrapperArgs[@]}"
    '';

    nativeInstallCheckInputs = optional isLinux patchelf;
    doInstallCheck = true;

    installCheckPhase =
      if isDarwin then
        /* bash */ ''
          runHook preInstallCheck

          test -x "$out/Applications/Antigravity.app/Contents/MacOS/Antigravity"
          test -x "$out/bin/antigravity"
          grep -q "<string>${version}</string>" "$out/Applications/Antigravity.app/Contents/Info.plist"

          runHook postInstallCheck
        ''
      else
        /* bash */ ''
          runHook preInstallCheck

          test -x "$out/bin/antigravity"
          rpath=$(patchelf --print-rpath "$out/share/antigravity/antigravity")
          case ":$rpath:" in
            *":${lib.getLib glibc}/lib:"*) ;;
            *)
              echo "antigravity-hub: missing ${lib.getLib glibc}/lib in DT_RUNPATH ($rpath)" >&2
              exit 1
              ;;
          esac
          case ":$rpath:" in
            *":${lib.getLib libGL}/lib:"*) ;;
            *)
              echo "antigravity-hub: missing ${lib.getLib libGL}/lib in DT_RUNPATH ($rpath)" >&2
              exit 1
              ;;
          esac

          runHook postInstallCheck
        '';

    passthru = {
      inherit sources;
      inherit (sources) buildId;
    };

    meta = {
      description = "Google Antigravity desktop application for managing autonomous agents";
      homepage = "https://antigravity.google/product/antigravity-2";
      downloadPage = "https://antigravity.google/download";
      changelog = "https://antigravity.google/docs/changelog";
      license = lib.licenses.unfree;
      sourceProvenance = singleton lib.sourceTypes.binaryNativeCode;
      platforms = attrNames sources.platforms;
      mainProgram = "antigravity";
    };
  }
  // optionalAttrs isLinux {
    unpackPhase = /* bash */ ''
      runHook preUnpack
      dpkg-deb -x "$src" .
      runHook postUnpack
    '';
  }
)
