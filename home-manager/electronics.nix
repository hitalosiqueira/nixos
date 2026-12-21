{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.electronics;
in
{
  options.electronics = {
    enable = lib.mkEnableOption "electronics learning, circuit simulation, and microcontroller tooling";
  };

  config = lib.mkIf cfg.enable {
    home.packages = with pkgs; [
      # Real-time interactive circuit & Arduino/AVR microcontroller simulator (learning & POCs)
      simulide
      # Schematic capture, PCB design, and SPICE circuit simulation (kicad-small omits multi-GB 3D models)
      kicad-small
      ngspice
      # Visual breadboard-to-schematic layout tool
      fritzing
      # CLI compiler/uploader for Arduino sketches (.ino -> .hex for SimulIDE or real hardware)
      arduino-cli
    ];
  };
}
