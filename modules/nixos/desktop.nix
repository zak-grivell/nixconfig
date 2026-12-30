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
    services.udev.packages = [(pkgs.writeTextFile {
      name = "magic-mouse-access";
      destination = "/etc/udev/rules.d/70-magic-mouse.rules";
      text = ''
        SUBSYSTEM=="input", KERNEL=="event*", ATTRS{uniq}=="b8:f1:2a:10:34:fc", TAG+="uaccess"
      '';
    })];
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
    home.packages = [pkgs.playerctl (import ../../hosts/zakpc/control-centre.nix {inherit pkgs;})];
    services.mako = {
      enable = true;
      settings = {
        default-timeout = 120000;
        ignore-timeout = true;
        "mode=do-not-disturb".invisible = true;
      };
    };
    programs.rofi.enable = true;

    xdg.configFile."hyprshell/config.ron".text = ''
      (
        version: 4,
        windows: (
          switch: (
            modifier: "super",
            filter_by: [],
          ),
        ),
      )
    '';

    systemd.user.services.control-centre-display = {
      Unit = {
        Description = "Display dimming and night light";
        PartOf = ["graphical-session.target"];
      };
      Service.ExecStart = "${pkgs.hyprsunset}/bin/hyprsunset -i";
      Install.WantedBy = ["graphical-session.target"];
    };

    systemd.user.services.magic-scroll = {
      Unit = {
        Description = "Magic Mouse momentum scrolling";
        PartOf = ["graphical-session.target"];
      };
      Service = {
        ExecStart = "${pkgs.python3.withPackages (p: [p.evdev])}/bin/python3 ${../../hosts/zakpc/magic-scroll.py}";
        Restart = "on-failure";
        RestartSec = 2;
      };
      Install.WantedBy = ["graphical-session.target"];
    };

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
