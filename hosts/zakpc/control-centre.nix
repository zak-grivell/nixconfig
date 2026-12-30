{pkgs}: pkgs.writeShellApplication {
  name = "control-centre";
  runtimeInputs = with pkgs; [
    (python3.withPackages (p: [p.pygobject3]))
    networkmanager bluez blueman wireplumber mako playerctl pavucontrol grim
  ];
  text = ''
    export GI_TYPELIB_PATH="${pkgs.lib.makeSearchPath "lib/girepository-1.0" [pkgs.gtk3 pkgs.gtk-layer-shell pkgs.gobject-introspection pkgs.gdk-pixbuf pkgs.pango.out pkgs.atk pkgs.harfbuzz pkgs.cairo pkgs.glib.out]}"
    export XDG_DATA_DIRS="${pkgs.adwaita-icon-theme}/share:''${XDG_DATA_DIRS:-/usr/share}"
    exec python3 ${./control-centre.py} "$@"
  '';
}
