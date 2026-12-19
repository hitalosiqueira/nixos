{ modulesPath, ... }:

let
  identity = import ../../lib/identity.nix;
in
{
  imports = [
    "${modulesPath}/installer/cd-dvd/installation-cd-minimal.nix"
    ../../modules/remote-access.nix
  ];

  networking.hostName = "nixos-installer";

  services.openssh.settings.PermitRootLogin = "prohibit-password";

  users.users.root.openssh.authorizedKeys.keys = identity.sshKeys;
  users.users.nixos.openssh.authorizedKeys.keys = identity.sshKeys;

  # Faster ISO build than default xz compression.
  isoImage.squashfsCompression = "zstd -Xcompression-level 3";
}
