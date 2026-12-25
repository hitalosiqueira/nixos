{ lib, pkgs, ... }:
let
  phone = import ./lib/mk-android-cli.nix {
    inherit pkgs lib;
    name = "phone";
    label = "Pixel 9 Pro XL";
    defaultTsHost = "pixel-9-pro-xl";
    configDirName = "phone";
    envPrefix = "PHONE";
    screenshotPrefix = "pixel";
    syncFolderName = "pixel";
    syncFolderLabel = "Pixel 9 Pro XL";
    usbSerial = "48191FDAS001CQ";
    enableWebcam = true;
    desktopEntryName = "Mirror Pixel 9 Pro XL";
    desktopIcon = "phone";
  };
in
{
  home.packages = [ phone.cli ];

  xdg.desktopEntries.phone-mirror = phone.desktopEntry;

  xdg.dataFile."zsh/site-functions/_phone".text = phone.zshCompletion;
}
