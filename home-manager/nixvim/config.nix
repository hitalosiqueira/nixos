{ lib, pkgs, ... }:
{
  config = lib.mkMerge [
    {
      extraPackages = with pkgs; [
        nixfmt
        ripgrep
        fd
      ];

      colorschemes = {
        catppuccin = {
          enable = true;
          autoLoad = true;
          settings = {
            transparent_background = true;
          };
        };
      };

      plugins = {
        commentary.enable = true;
        fidget.enable = true;
        fugitive.enable = true;
        tmux-navigator.enable = true;
        gitsigns = {
          enable = true;
          settings = {
            current_line_blame = true;
          };
        };
        nvim-surround.enable = true;
        telescope.enable = true;
        undotree.enable = true;
        web-devicons.enable = true;
        which-key.enable = true;
      };

      opts = {
        relativenumber = true;
        incsearch = true;
        swapfile = false;
        backup = false;
        wrap = false;
        smartindent = true;
        tabstop = 2;
        softtabstop = 2;
        shiftwidth = 2;
        expandtab = true;
        hlsearch = false;
        termguicolors = true;
        background = "dark";
        signcolumn = "yes";
        scrolloff = 8;
        colorcolumn = "80";
        undofile = true;
      };

      extraConfigLua = ''
        vim.opt.undodir = os.getenv("HOME") .. "/.vim/undodir"
      '';

      extraPlugins = with pkgs.vimPlugins; [
        vim-gnupg
        vim-repeat
        vim-rhubarb
        vim-unimpaired
        mini-icons
      ];
    }
    (import ./autocmds.nix)
    (import ./completions.nix)
    (import ./keymaps.nix)
    (import ./lsp.nix)
    (import ./treesitter.nix)
    (import ./vim-test.nix { inherit pkgs; })
  ];
}
