{ lib, pkgs, ... }:
let
  tablet = import ./lib/mk-android-cli.nix {
    inherit pkgs lib;
    name = "tablet";
    label = "Galaxy Tab S7+";
    defaultTsHost = "tab-s7-de-hitalo";
    configDirName = "tablet";
    envPrefix = "TABLET";
    screenshotPrefix = "tab-s7-plus";
    syncFolderName = "tablet";
    syncFolderLabel = "Galaxy Tab S7+";
    usbSerial = "R52R90BMA4B";
    excludeUsbSerials = [ "48191FDAS001CQ" ];
    enableWebcam = false;
    desktopEntryName = "Mirror Galaxy Tab S7+";
    desktopIcon = "tablet";
  };
in
{
  home.packages = [ tablet.cli ];

  xdg.desktopEntries.tablet-mirror = tablet.desktopEntry;

  xdg.dataFile."zsh/site-functions/_tablet".text = tablet.zshCompletion;
}
