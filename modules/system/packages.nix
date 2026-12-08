{ pkgs, ... }:

# General desktop applications.

let
  # nixpkgs RPCS3 uses RPCN protocol 30; the server requires protocol 32.
  rpcs3Source = pkgs.fetchurl {
    url = "https://github.com/RPCS3/rpcs3-binaries-linux/releases/download/build-38eba804f4d2c68e3564d3b78d9d5487f94f4d72/rpcs3-v0.0.42-20053-38eba804_linux64.AppImage";
    hash = "sha256-iU37J+M0QIY383aJV6Yv7LlPwXcuy7ZjgLJlkjDt7no=";
  };
  # Upstream uses DwarFS, which appimageTools.extract does not support.
  # Stock dwarfs, so it comes from the binary cache: any override changes its
  # hash and forces a long source build on every nixpkgs update.
  rpcs3Contents = pkgs.runCommand "rpcs3-0.0.42-20053-extracted" {
    nativeBuildInputs = [ pkgs.dwarfs ];
  } ''
    mkdir -p "$out"
    dwarfsextract -i ${rpcs3Source} -o "$out" --image-offset auto
  '';
  rpcs3 = pkgs.appimageTools.wrapAppImage {
    pname = "rpcs3";
    version = "0.0.42-20053";
    src = rpcs3Contents;
    extraBuildCommands = ''
      mkdir -p "$out/usr/share"
      ln -s ${rpcs3Contents}/usr/share/rpcs3 "$out/usr/share/rpcs3"
    '';
    extraInstallCommands = ''
      mkdir -p "$out/share"
      cp -r ${rpcs3Contents}/usr/share/{applications,icons} "$out/share/"
      substituteInPlace "$out/share/applications/rpcs3.desktop" \
        --replace-fail "Exec=rpcs3" "Exec=$out/bin/rpcs3"
    '';
  };
in
{
  # binfmt registration means a chmod +x AppImage in ~/Applications just works,
  # and stays writable so Helium's zsync auto-update keeps functioning.
  programs.appimage.enable = true;
  programs.appimage.binfmt = true;
  # Helium (Chromium) dlopens libva.so.2 for hardware video decode but doesn't
  # bundle it, and its AppRun rewrites LD_LIBRARY_PATH so env relaying is
  # unreliable. Bake libva into the sandbox instead — it finds the radeonsi
  # driver under /run/opengl-driver/lib/dri itself, no LIBVA_* needed.
  # CurseForge (Electron) dlopens libnotify for notifications.
  programs.appimage.package = pkgs.appimage-run.override {
    extraPkgs = pkgs: [ pkgs.libva pkgs.libnotify ];
  };

  # Steam runs in an FHS env and enables 32-bit graphics libs automatically.
  programs.steam.enable = true;
  # Proton-GE carries media codec and anti-cheat fixes that land in upstream
  # Proton much later. Selected per-game in the compatibility settings.
  programs.steam.extraCompatPackages = [ pkgs.proton-ge-bin ];

  # Dolphin's udev rules grant access to the GameCube controller adapter.
  # Corsair's web software needs WebHID/WebUSB access to Corsair devices.
  # uaccess must be tagged before 73-seat-late.rules, so not in extraRules (99).
  services.udev.packages = [
    pkgs.dolphin-emu
    (pkgs.writeTextDir "lib/udev/rules.d/70-corsair-uaccess.rules" ''
      SUBSYSTEM=="hidraw", ATTRS{idVendor}=="1b1c", TAG+="uaccess"
      SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="1b1c", TAG+="uaccess"
    '')
  ];

  # xpad lacks XPAD_XBOX360_VENDOR(0x1b1c), so Corsair XInput interfaces
  # (ff/5d/01, e.g. Novablade Pro wired 2b1f and receiver 2b2b) go unbound.
  # Feed each one's PID to new_id; the write fails harmlessly once known.
  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_interface", ATTR{bInterfaceClass}=="ff", ATTR{bInterfaceSubClass}=="5d", ATTR{bInterfaceProtocol}=="01", ATTRS{idVendor}=="1b1c", RUN+="${pkgs.bash}/bin/sh -c '${pkgs.kmod}/bin/modprobe xpad; echo 1b1c $attr{idProduct} ff > /sys/bus/usb/drivers/xpad/new_id || true'"
  '';

  environment.systemPackages = with pkgs; [
    ghostty            # terminal
    # glib checks xdg-terminal-exec before falling back to a hardcoded terminal
    # list. Ghostty is selected via ~/.config/xdg-terminals.list (home.nix).
    xdg-terminal-exec
    networkmanagerapplet # nm-applet tray + nm-connection-editor (replaces nmtui)
    iw                 # wifi diagnostics: `iw reg get`, `iw phy` channel/band list
    hyprlock           # lock screen (parallel password + fingerprint auth)
    # chat. No TTS: its --enable-speech-dispatcher spawn fails (speechd is off in
    # desktop.nix) and dumps a SIGTRAP core every launch.
    (discord.override { withTTS = false; })
    proton-authenticator # TOTP manager (ships its own desktop entry + icons)
    mpv                # video
    ffmpeg             # video/audio transcoding CLI
    imv                # image viewer
    viu                # terminal image preview
    gimp               # image editing
    localsend          # cross-device file sharing (firewall ports opened in core.nix)
    transmission_4-gtk # torrent client (GTK4, follows libadwaita theme)
    bluetuith          # TUI bluetooth manager (waybar on-click)
    btop               # TUI system monitor (waybar on-click)
    xarchiver          # archive GUI for thunar
    gamescope          # gaming compositor
    rpcs3              # PlayStation 3 emulator
    dolphin-emu        # GameCube/Wii emulator
    mangohud           # in-game frame/CPU/GPU/VRAM overlay: `MANGOHUD=1 %command%`
    fastfetch          # system info (config vendored via home-manager)

    # Wayland/Qt integration + MTP for phones over gvfs.
    qt6.qtwayland
    libmtp
    android-tools
  ];

  # Ghostty's D-Bus-activated service, started with the session so the first
  # window skips the ~1-3 s GTK cold start (stays resident: ghostty config).
  systemd.packages = [ pkgs.ghostty ];
  systemd.user.services."app-com.mitchellh.ghostty" = {
    wantedBy = [ "graphical-session.target" ];
    # NixOS would otherwise pin PATH to coreutils & co. for ghostty's shells.
    enableDefaultPath = false;
    # A short XDG_DATA_DIRS keeps GTK's per-launch icon scan small. The wrapper
    # adds its own dirs back.
    environment.XDG_DATA_DIRS = "/etc/profiles/per-user/%u/share:/run/current-system/sw/share";
  };
}
