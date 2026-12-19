{
  inputs,
  modulesPath,
  pkgs,
  ...
}:

let
  identity = import ../../lib/identity.nix;
  nixosBootstrap = pkgs.writeShellApplication {
    name = "nixos-bootstrap";
    runtimeInputs = [
      pkgs.git
      pkgs.jq
      pkgs.rsync
      pkgs.parted
      pkgs.util-linux
      pkgs.restic
      pkgs.rclone
      pkgs.sops
      pkgs.age
      pkgs.sbctl
      inputs.disko.packages.${pkgs.stdenv.hostPlatform.system}.disko
    ];
    text = ''
      export BOOTSTRAP_LIB="${../../scripts/lib/scaffold.sh}"
      exec bash ${../../scripts/bootstrap.sh} "$@"
    '';
  };
in
{
  imports = [
    "${modulesPath}/installer/cd-dvd/installation-cd-minimal.nix"
    ../../modules/remote-access.nix
  ];

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  networking.hostName = "nixos-installer";

  services.openssh.settings.PermitRootLogin = "prohibit-password";

  users.users.root.openssh.authorizedKeys.keys = identity.sshKeys;
  users.users.nixos.openssh.authorizedKeys.keys = identity.sshKeys;

  environment.systemPackages = [
    pkgs.git
    pkgs.jq
    pkgs.rsync
    pkgs.parted
    pkgs.restic
    pkgs.rclone
    pkgs.sops
    pkgs.age
    pkgs.sbctl
    inputs.disko.packages.${pkgs.stdenv.hostPlatform.system}.disko
    nixosBootstrap
  ];

  # Faster ISO build than default xz compression.
  isoImage.squashfsCompression = "zstd -Xcompression-level 3";
}
