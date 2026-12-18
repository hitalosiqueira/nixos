{ modulesPath, ... }:

let
  sshKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKELPSMioMhwEoL77/T05CJEaN+ShSnmGv8nBTl6kTTU hsiqueira10@gmail.com";
in
{
  imports = [
    "${modulesPath}/installer/cd-dvd/installation-cd-minimal.nix"
  ];

  networking.hostName = "nixos-installer";

  services.avahi = {
    enable = true;
    nssmdns4 = true;
    openFirewall = true;
    publish = {
      enable = true;
      addresses = true;
    };
  };

  services.openssh = {
    enable = true;
    openFirewall = true;
    settings = {
      PermitRootLogin = "prohibit-password";
      PasswordAuthentication = false;
    };
  };

  users.users.root.openssh.authorizedKeys.keys = [ sshKey ];
  users.users.nixos.openssh.authorizedKeys.keys = [ sshKey ];

  # Faster ISO build than default xz compression.
  isoImage.squashfsCompression = "zstd -Xcompression-level 3";
}
