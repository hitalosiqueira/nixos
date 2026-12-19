{ lib, ... }:
{
  services.avahi = {
    enable = true;
    nssmdns4 = true;
    openFirewall = lib.mkDefault true;
    settings.publish = {
      disable-publishing = lib.mkDefault false;
      publish-addresses = lib.mkDefault true;
    };
  };

  services.openssh = {
    enable = true;
    openFirewall = lib.mkDefault true;
    hostKeys = [
      {
        path = "/etc/ssh/ssh_host_ed25519_key";
        type = "ed25519";
      }
    ];
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = lib.mkDefault "no";
      AllowAgentForwarding = false;
      AllowTcpForwarding = false;
      PermitTunnel = "no";
      MaxAuthTries = 3;
      LoginGraceTime = 30;
    };
  };
}
