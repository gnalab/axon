# JetBrains Rider and WebStorm: IDEs on desktops.
# Settings: ~/.ideavimrc.
# Windows: jetbrains-rider, jetbrains-webstorm; their Welcome windows float.
{ inputs, lib, ... }:
{
  flake.modules.nixos.dev =
    { config, pkgs, ... }:
    let
      withPlugins = inputs.nix-jetbrains-plugins.lib.buildIdeWithPlugins pkgs;
      # the 1xx band: its analyzers' quick fixes are built against the Roslyn Rider bundles (5.0);
      # later bands need a newer one, and Rider fails to load them
      dotnet = pkgs.dotnetCorePackages.sdk_10_0_1xx;
      # read on top of the IDE's bundled options, in place of nixpkgs' empty file
      vmOptions = pkgs.writeText "jetbrains.vmoptions" "-Didea.trust.all.projects=true\n";
      common = [
        "nix-idea"
        "dev.kdl"
        "org.toml.lang"
        "com.chrisrm.idea.MaterialThemeUI"
        "IdeaVIM"
        "org.mvnsearch.plugins.justPlugin"
        "com.intellij.cmake"
      ];
    in
    lib.mkIf (config.axon.host.class == "desktop") {
      # accepted: nixpkgs marks it insecure (nixpkgs#590447); drop once a fixed Rider lands
      nixpkgs.config.permittedInsecurePackages = [
        "rider-2026.2.4"
        "rider-with-plugins-2026.2.4"
      ];

      # installed globally, so Rider loads projects however it's started
      environment.systemPackages = [
        dotnet
        # Rider's debugger for Android wants a library only Android has; nixpkgs' rider ignores it too,
        # but addPlugins doesn't take that along
        ((withPlugins pkgs.rider common).overrideAttrs {
          autoPatchelfIgnoreMissingDeps = [ "liblog.so" ];
        })
        (withPlugins pkgs.webstorm common)
      ];
      environment.sessionVariables = {
        DOTNET_ROOT = "${dotnet}/share/dotnet";
        RIDER_VM_OPTIONS = vmOptions;
        WEBIDE_VM_OPTIONS = vmOptions;
      };
    };
}
