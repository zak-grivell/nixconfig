{appimageTools, fetchurl}: let
  pname = "rex-rune";
  version = "0.23.0";
  src = fetchurl {
    url = "https://github.com/shuv1337/rex-rune/releases/download/v${version}/rex-rune-${version}-x86_64.AppImage";
    sha256 = "461d0b562e4595fff5a93ad63966a8a4d166b39b6975f8a586c8d3b648ea76ae";
  };
  contents = appimageTools.extract {inherit pname version src;};
in
  appimageTools.wrapType2 {
    inherit pname version src;
    extraInstallCommands = ''
      install -Dm644 ${contents}/dev.shuv.rex-rune.desktop "$out/share/applications/dev.shuv.rex-rune.desktop"
      cp -r ${contents}/usr/share/icons "$out/share/"
    '';
  }
