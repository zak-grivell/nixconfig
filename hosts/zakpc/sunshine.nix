{pkgs, ...}: let
  pointer = pkgs.stdenv.mkDerivation {
    name = "sunshine-sway-pointer";
    dontUnpack = true;
    nativeBuildInputs = [pkgs.wayland-scanner];
    buildInputs = with pkgs; [wayland libxtst libx11 libxi libxcb libxkbcommon xorgproto];
    buildPhase = ''
      xml=${pkgs.wlr-protocols}/share/wlr-protocols/unstable/wlr-virtual-pointer-unstable-v1.xml
      wayland-scanner client-header "$xml" pointer.h
      wayland-scanner private-code "$xml" pointer.c
      xml=${pkgs.wvkbd.src}/proto/virtual-keyboard-unstable-v1.xml
      wayland-scanner client-header "$xml" keyboard.h
      wayland-scanner private-code "$xml" keyboard.c
      $CC -shared -fPIC -Wall -I. ${./sunshine-pointer.c} pointer.c keyboard.c -o pointer.so -lwayland-client -lX11 -lX11-xcb -lxkbcommon -lxkbcommon-x11 -ldl
    '';
    installPhase = "install -Dm755 pointer.so $out/lib/pointer.so";
  };
  resize = pkgs.writeShellScript "sunshine-resize" ''
    set -eu
    mode=1920x1080@60Hz
    if [[ $1 == start ]]; then
      width=$SUNSHINE_CLIENT_WIDTH
      height=$SUNSHINE_CLIENT_HEIGHT
      fps=$SUNSHINE_CLIENT_FPS
      for n in "$width" "$height" "$fps"; do
        [[ $n =~ ^[1-9][0-9]{0,4}$ ]] || exit 1
      done
      mode="''${width}x''${height}@''${fps}Hz"
    fi
    exec ${pkgs.sway}/bin/swaymsg output HEADLESS-1 mode "$mode"
  '';
  commands = builtins.toJSON [{
    do = "${resize} start";
    undo = "${resize} stop";
  }];
in {
  xdg.configFile."sunshine/headless.conf".source = ./sunshine-headless.conf;
  xdg.configFile."systemd/user/sunshine.service.d/desktop.conf".text = ''
    [Service]
    Environment=LD_PRELOAD=${pointer}/lib/pointer.so
    ExecStart=
    ExecStart=/run/current-system/sw/bin/sunshine 'global_prep_cmd=${commands}'
  '';
}
