{
  flake.homeModules.default = { lib, pkgs, ... }: let
    inherit (pkgs.stdenv.hostPlatform) isDarwin isLinux system;
    releasePackage = {
      pname,
      version,
      repo,
      linuxAbi,
      hashes,
      nativeBuildInputs ? [],
      buildInputs ? [],
    }: let
      arch = pkgs.stdenv.hostPlatform.parsed.cpu.name;
      target = if isDarwin then "${arch}-apple-darwin" else "${arch}-unknown-linux-${linuxAbi}";
    in pkgs.stdenv.mkDerivation {
      inherit pname version nativeBuildInputs buildInputs;
      src = pkgs.fetchurl {
        url = "https://github.com/${repo}/releases/download/v${version}/${pname}-${target}.tar.gz";
        sha256 = hashes.${system};
      };
      sourceRoot = ".";
      dontBuild = true;
      dontStrip = true;
      installPhase = ''
        runHook preInstall
        install -Dm755 ${pname} "$out/bin/${pname}"
        runHook postInstall
      '';
      meta.mainProgram = pname;
    };
    leaf = releasePackage {
      pname = "leaf";
      version = "0.20.2";
      repo = "DeepanshuMishraa/leaf";
      linuxAbi = "gnu";
      hashes = {
        aarch64-darwin = "8852e6ef2a172f4290203b6c402bc670dab80b6596f44d9758de23e674cef940";
        x86_64-darwin = "4fb11849313fd82a0661612ed91abfd3204818a0a5da6986584c93bbc952c6a6";
        aarch64-linux = "212c5ca3225751bc0dec2ff12388f63a8059716d2013c97bf439ba28d5fc3e17";
        x86_64-linux = "dd14f12cb081c67979fa31665c5ef301c284f37fcad2381ef1715d5c368db1dd";
      };
      nativeBuildInputs = lib.optionals isLinux [pkgs.autoPatchelfHook];
      buildInputs = lib.optionals isLinux [pkgs.alsa-lib pkgs.stdenv.cc.cc.lib];
    };
    lsdFileManager = releasePackage {
      pname = "lsd";
      version = "0.1.28";
      repo = "vkpdeveloper/lsd";
      linuxAbi = "musl";
      hashes = {
        aarch64-darwin = "a0c28059ec9f75f9a6bcc377067466f63f5c7274b8bba84b983e9ece001c803e";
        x86_64-darwin = "ec0f8d03a02ac4c3d583ec9a2528777ddb80180244ea423535b94edd60a63ff9";
        aarch64-linux = "3f7e08a8820b4c720381e64d0196655fc677dbf8817496fdb4fb18a43ddcaa93";
        x86_64-linux = "dd475f359bba0c91962207ed21a26d8e1b5d5061e65f2172b81cc17e91abeef5";
      };
    };
  in {
    programs = {
      zoxide = { enable = true; enableFishIntegration = true;};
      ripgrep.enable = true;
      fd.enable = true;
      bat.enable = true;
      # atuin = {
      #   enable = true;
      #   enableFishIntegration = true;
      #   flags = [ "--disable-up-arrow" ];
      # };
      
    };

    
    home.packages = with pkgs; [
      tree
      heroku
      nixd # Nix LSP with flake support
      alejandra # Opinionated Nix formatter
    ] ++ [leaf lsdFileManager];
  };
}
