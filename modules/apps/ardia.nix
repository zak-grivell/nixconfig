{inputs, ...}: {
  flake-file.inputs.ardia = {
    url = "github:ardia-browser/ardia?dir=packaging/nix";
    inputs.nixpkgs.follows = "nixpkgs";
  };

  flake.modules.nixos.desktop = {pkgs, ...}: {
    services.gnome.gnome-keyring.enable = true;

    # Ardia uses Polkit for owner verification when disclosing sync recovery keys.
    # The upstream Nix package omits the policy shipped in the Linux tarball.
    environment.systemPackages = [
      (pkgs.writeTextDir "share/polkit-1/actions/dev.ardia.linux.policy" ''
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE policyconfig PUBLIC "-//freedesktop//DTD PolicyKit Policy Configuration 1.0//EN" "http://www.freedesktop.org/standards/PolicyKit/1/policyconfig.dtd">
        <policyconfig>
          <vendor>Ardia</vendor>
          <vendor_url>https://ardia.dev</vendor_url>
          <action id="dev.ardia.linux.reauthenticate">
            <description>Confirm it's you before Ardia shows, changes or exports saved passwords, card numbers or sync recovery kits</description>
            <message>Ardia needs your password to show, change or export saved passwords, card numbers or sync recovery kits.</message>
            <defaults>
              <allow_any>no</allow_any>
              <allow_inactive>no</allow_inactive>
              <allow_active>auth_self</allow_active>
            </defaults>
          </action>
        </policyconfig>
      '')
    ];
  };

  flake.homeModules.linux = {lib, pkgs, ...}: let
    ardia = inputs.ardia.packages.${pkgs.stdenv.hostPlatform.system}.default;
  in {
    home.packages = [ardia];
    home.sessionVariables.BROWSER = "ardia";
    home.activation.ardiaDefaultBrowser = lib.hm.dag.entryAfter ["writeBoundary"] ''
      run ${pkgs.xdg-utils}/bin/xdg-mime default ardia.desktop \
        x-scheme-handler/http x-scheme-handler/https x-scheme-handler/chrome \
        text/html application/xhtml+xml application/x-extension-htm \
        application/x-extension-html application/x-extension-shtml \
        application/x-extension-xhtml application/x-extension-xht
    '';
  };

  flake.modules.darwin.system.homebrew = {
    taps = ["ardia-browser/tap"];
    casks = ["ardia-browser/tap/ardia" "helium-browser" "chatgpt"];
  };
}
