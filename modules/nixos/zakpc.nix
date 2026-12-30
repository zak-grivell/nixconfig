{inputs, ...}: let
  hardwareConfig = ../../hosts/zakpc/hardware-configuration.nix;
in {
  flake-file.inputs.hermes-agent.url = "github:NousResearch/hermes-agent/v0.23.3";

  flake.modules.nixos.zakpc = {config, lib, pkgs, ...}: {
    imports = [
      inputs.hermes-agent.nixosModules.default
      inputs.home-manager.nixosModules.home-manager
      inputs.stylix.nixosModules.stylix
      inputs.self.modules.generic.appearance
      inputs.self.modules.nixos.desktop
      inputs.self.modules.nixos.remote
      inputs.self.modules.nixos.storage
    ] ++ lib.optional (builtins.pathExists hardwareConfig) hardwareConfig;

    nixpkgs.hostPlatform = "x86_64-linux";
    nixpkgs.config.allowUnfree = true;
    networking.hostName = "zakpc";
    networking.networkmanager.enable = true;
    services.tailscale.useRoutingFeatures = "server";
    time.timeZone = "Europe/London";
    i18n.defaultLocale = "en_GB.UTF-8";

    boot.loader.systemd-boot.enable = lib.mkDefault true;
    boot.loader.efi.canTouchEfiVariables = lib.mkDefault true;
    hardware.cpu.amd.updateMicrocode = lib.mkDefault true;
    hardware.enableRedistributableFirmware = true;
    system.stateVersion = lib.mkDefault "26.05";
    nix.settings.experimental-features = ["nix-command" "flakes"];

    services.hermes-agent = {
      enable = true;
      extraPackages = with pkgs; [git ripgrep jq curl nodejs python3 uv ffmpeg];
      settings.browser.executable_path = lib.getExe pkgs.chromium;
      settings.model = {
        provider = "openai-codex";
        default = "gpt-6-sol";
      };
      settings.discord = {
        require_mention = true;
        history_backfill = false;
      };
    };
    systemd.services.hermes-agent = {
      unitConfig.ConditionPathExists = "/etc/hermes-agent/discord.env";
      serviceConfig = {
        ProtectHome = lib.mkForce true;
        EnvironmentFile = "/etc/hermes-agent/discord.env";
        ExecCondition = pkgs.writeShellScript "hermes-discord-config-check" ''
          if [[ -z ''${DISCORD_BOT_TOKEN:-} || ! ''${DISCORD_ALLOWED_USERS:-} =~ ^[0-9]+(,[0-9]+)*$ ]]; then
            echo 'Set DISCORD_BOT_TOKEN and numeric DISCORD_ALLOWED_USERS in /etc/hermes-agent/discord.env.' >&2
            exit 1
          fi
        '';
      };
    };

    services.sunshine.enable = true;
    systemd.user.services.sunshine.unitConfig.ConditionUser = "zakgrivell";
    networking.firewall.interfaces = lib.genAttrs [config.services.tailscale.interfaceName "enp1s0" "wlp3s0"] (_: {
      allowedTCPPorts = [47984 47989 48010];
      allowedUDPPorts = [47998 47999 48000 48002 48010];
    });

    programs.fish.enable = true;
    users.users.zakgrivell = {
      isNormalUser = true;
      extraGroups = ["wheel" "networkmanager"];
      shell = pkgs.fish;
      linger = true;
    };

    home-manager = {
      extraSpecialArgs = {
        inherit inputs;
        isDarwin = false;
      };
      useGlobalPkgs = true;
      useUserPackages = true;
      backupFileExtension = "backup";
      users.zakgrivell.imports = [
        inputs.self.homeModules.default
        inputs.self.homeModules.linux
      ];
      users.zakgrivell.services.rex.tailscale.enable = true;
      users.zakgrivell.systemd.user.services.past-paper-practice = let
        project = "${config.users.users.zakgrivell.home}/projects/past-papers";
        launch = pkgs.writeShellScript "past-paper-practice-launch" ''
          exec ${lib.getExe pkgs.bubblewrap} \
            --unshare-user --unshare-pid --die-with-parent --new-session \
            --ro-bind /nix/store /nix/store --dev /dev --proc /proc --tmpfs /tmp \
            --ro-bind "${project}/app" /app/app \
            --ro-bind "${project}/data" /app/data \
            --ro-bind "${project}/scripts" /app/scripts \
            --chdir /app \
            ${lib.getExe pkgs.python3} -B scripts/serve.py --port 8765 \
              --allow-host zakpc.tail5f6871.ts.net:8765
        '';
      in {
        Unit.Description = "Past Paper Practice";
        Service = {
          ExecStart = "${launch}";
          Restart = "on-failure";
          RestartSec = 5;
        };
        Install.WantedBy = ["default.target"];
      };
      users.zakgrivell.systemd.user.services.slate-notes = let
        home = config.users.users.zakgrivell.home;
        runtime = "${home}/.local/share/slate-notes";
        subjects = ["comms" "esd" "rtcs" "sims"];
        vault = pkgs.writeText "slate-university-vault.typ" ''
          #import "@local/slate:0.1.0": vault
          #show: body => vault(body, "JetBrainsMono NF", "catppuccin-latte")

          = University Notes

          - #link("./comms/vault.typ")[Communication Systems]
          - #link("./esd/vault.typ")[ESD]
          - #link("./rtcs/vault.typ")[Real-Time Computer Systems]
          - #link("./sims/vault.typ")[Simulation of Engineering Systems]
        '';
        launch = pkgs.writeShellScript "slate-notes-launch" ''
          exec ${lib.getExe pkgs.bubblewrap} \
            --unshare-user --unshare-pid --die-with-parent --new-session \
            --ro-bind /nix/store /nix/store --dev /dev --proc /proc --tmpfs /tmp \
            --ro-bind-try /etc/fonts /etc/fonts \
            --ro-bind /etc/resolv.conf /etc/resolv.conf \
            --setenv SSL_CERT_FILE ${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt \
            --dir /home/slate --setenv HOME /home/slate \
            --setenv XDG_DATA_HOME /data --setenv XDG_CACHE_HOME /cache \
            --ro-bind "${home}/.local/share/typst/packages/local/slate/0.1.0" /data/typst/packages/local/slate/0.1.0 \
            --ro-bind-try "${home}/.cache/typst" /cache/typst \
            --ro-bind "${runtime}" /app \
            --ro-bind ${vault} /vault/vault.typ \
            ${lib.concatMapStringsSep " " (subject: ''--ro-bind "${home}/university/${subject}/notes" "/vault/${subject}"'') subjects} \
            /app/slate-cli preview /vault/vault.typ --port 18443 --no-open
        '';
      in {
        Unit.Description = "Slate university notes";
        Service = {
          ExecStart = "${launch}";
          Restart = "on-failure";
          RestartSec = 5;
        };
        Install.WantedBy = ["default.target"];
      };
    };
  };
}
