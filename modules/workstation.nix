{ inputs, ... }:
{
  imports = [
    ./common.nix
    inputs.home-manager.nixosModules.home-manager
    inputs.lanzaboote.nixosModules.lanzaboote
    ./workstation/desktop.nix
    ./workstation/hardware.nix
    ./workstation/security.nix
    ./workstation/devices.nix
    ./workstation/syshealth.nix
    ./workstation/anon-vm.nix
  ];
}
