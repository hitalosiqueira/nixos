{ pkgs, ... }:
{

  programs.nixvim = {
    plugins = {
      dap.enable = true;

      dap-go = {
        enable = true;
      };
    };
    extraPlugins = with pkgs.vimPlugins; [
      {
        plugin = vim-test;
        config = ''
          let g:test#basic#start_normal = 1
        '';
      }
    ];
  };

}
