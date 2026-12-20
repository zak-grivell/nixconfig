{
  flake.modules.nixos.storage = {config, lib, pkgs, ...}: let
    home = config.users.users.zakgrivell.home;
    resticICloud = pkgs.writeShellScriptBin "restic-icloud-home" ''
      export RESTIC_REPOSITORY=rclone:icloud:Backups/zakpc-home
      export RESTIC_PASSWORD_FILE=${lib.escapeShellArg "${home}/.config/restic/icloud-home-password"}
      export RCLONE_CONFIG=${lib.escapeShellArg "${home}/.config/rclone/rclone.conf"}
      export PATH=${lib.makeBinPath [pkgs.rclone]}:$PATH
      exec ${pkgs.restic}/bin/restic "$@"
    '';
  in {
    environment.systemPackages = [pkgs.rclone resticICloud];

    systemd.services.icloud-home-backup = {
      description = "Back up the zakpc home directory to iCloud Drive";
      wants = ["network-online.target"];
      after = ["network-online.target"];
      serviceConfig = {
        Type = "oneshot";
        User = "zakgrivell";
        UMask = "0077";
      };
      script = ''
        exec ${resticICloud}/bin/restic-icloud-home backup --one-file-system \
          --exclude=/nix/store \
          --exclude=${lib.escapeShellArg "${home}/.cache"} \
          --exclude=${lib.escapeShellArg "${home}/.local/share/Trash"} \
          --exclude=${lib.escapeShellArg "${home}/.gvfs"} \
          --exclude=${lib.escapeShellArg "${home}/.config/rclone"} \
          --exclude=${lib.escapeShellArg "${home}/.config/restic/icloud-home-password"} \
          ${lib.escapeShellArg home}
      '';
    };

    systemd.timers.icloud-home-backup = {
      description = "Run the iCloud home backup daily";
      wantedBy = ["timers.target"];
      timerConfig = {
        OnCalendar = "*-*-* 03:00:00";
        Persistent = true;
      };
    };

    systemd.tmpfiles.rules = [
      "d /srv/nas 0700 zakgrivell users -"
      "d /srv/nas/Sync 0700 zakgrivell users -"
      "d /var/lib/syncthing 0700 zakgrivell users -"
    ];

    services.samba = {
      # Ardia closes its writer and reopens staging files read-only for
      # F_FULLFSYNC. Allow only the flush, never a write, on those handles.
      package = pkgs.samba.overrideAttrs (old: {
        postPatch = (old.postPatch or "") + ''
          substituteInPlace source3/smbd/smb2_flush.c \
            --replace-fail 'status = check_any_access_fsp(fsp, FILE_WRITE_DATA|FILE_APPEND_DATA);' '
            status = check_any_access_fsp(fsp, FILE_WRITE_DATA|FILE_APPEND_DATA);
            if (!NT_STATUS_IS_OK(status) &&
                strequal(lp_const_servicename(SNUM(smbreq->conn)), "Files") &&
                fsp->fsp_name != NULL &&
                fsp->fsp_name->base_name != NULL &&
                strncmp(fsp->fsp_name->base_name, "browser/.ardia-sync-staging-",
                        sizeof("browser/.ardia-sync-staging-") - 1) == 0 &&
                S_ISREG(fsp->fsp_name->st.st_ex_mode) &&
                fsp->fsp_name->st.st_ex_uid == geteuid() &&
                (fsp->fsp_name->st.st_ex_mode & S_IWUSR) != 0) {
                    status = check_any_access_fsp(fsp, FILE_READ_DATA);
            }'
        '';
      });
      enable = true;
      openFirewall = false;
      nmbd.enable = false;
      settings = {
        global = {
          "server min protocol" = "SMB2_02";
          "disable netbios" = "yes";
          "smb ports" = "445";
          "map to guest" = "Never";
        };
        Files = {
          path = config.users.users.zakgrivell.home;
          "read only" = "no";
          "valid users" = "zakgrivell";
          "guest ok" = "no";
          "create mask" = "0600";
          "directory mask" = "0700";
          "vfs objects" = "fruit streams_xattr";
          "fruit:metadata" = "stream";
          # Advertise AAPL FULL_SYNC for Ardia on Apple SMB clients.
          "fruit:time machine" = "yes";
        };
      };
    };

    services.syncthing = {
      enable = true;
      user = "zakgrivell";
      group = "users";
      dataDir = "/var/lib/syncthing";
      guiAddress = "127.0.0.1:8384";
      openDefaultPorts = false;
      overrideDevices = false;
      overrideFolders = false;
      settings.options = {
        listenAddresses = ["tcp://0.0.0.0:22000"];
        globalAnnounceEnabled = false;
        localAnnounceEnabled = false;
        relaysEnabled = false;
        natEnabled = false;
      };
    };

    networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [445 22000];
  };
}
