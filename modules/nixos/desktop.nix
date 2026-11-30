{
  flake.modules.nixos.desktop = {pkgs, ...}: {
    services.displayManager.sddm = {
      enable = true;
      wayland.enable = true;
    };
    programs.hyprland.enable = true;
    programs.thunar.enable = true;
    services.gvfs.enable = true;
    console.keyMap = "uk";
    hardware.bluetooth.enable = true;
    services.pipewire = {
      enable = true;
      alsa.enable = true;
      alsa.support32Bit = true;
      pulse.enable = true;
    };
    security.rtkit.enable = true;

    hardware.graphics = {
      enable = true;
      # Add multilib support alongside native x86-64 Mesa for Steam and Proton.
      enable32Bit = true;
    };
    programs.steam.enable = true;
    programs.gamemode.enable = true;

    # Keep the file server and remote sessions reachable while the desktop is idle.
    systemd.sleep.settings.Sleep = {
      AllowSuspend = false;
      AllowHibernation = false;
      AllowSuspendThenHibernate = false;
      AllowHybridSleep = false;
    };

    # SSH clients may forward TERM=xterm-ghostty.
    environment.systemPackages = [pkgs.ghostty.terminfo];
  };

  flake.homeModules.linux = {pkgs, ...}: let
    hyprshell = pkgs.hyprshell.overrideAttrs (old: {
      patches = (old.patches or []) ++ [../../hosts/zakpc/hyprshell-icons.patch];
    });
  in {
    programs.ghostty = {
      enable = true;
      settings.font-family = "JetBrainsMono Nerd Font";
    };

    services.hyprpolkitagent.enable = true;
    services.mako.enable = true;
    programs.rofi.enable = true;

    xdg.configFile."hyprshell/config.ron".text = ''
      (
        version: 4,
        windows: (
          switch: (
            modifier: "alt",
            filter_by: [],
          ),
        ),
      )
    '';

    systemd.user.services.hyprshell = {
      Unit = {
        Description = "Hyprland window switcher";
        PartOf = ["graphical-session.target"];
      };
      Service = {
        ExecStart = "${hyprshell}/bin/hyprshell run";
        Restart = "on-failure";
        RestartSec = 2;
      };
      Install.WantedBy = ["graphical-session.target"];
    };

    wayland.windowManager.hyprland = {
      enable = true;
      package = null;
      portalPackage = null;
      configType = "lua";
      extraConfig = builtins.readFile ../../hosts/zakpc/hyprland.lua;
    };
  };
}
