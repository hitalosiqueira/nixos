{ lib, pkgs, ... }:
{
  config = lib.mkMerge [
    {
      extraPackages = with pkgs; [
        nixfmt
        shfmt
        prettierd
        prettier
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
        conform-nvim = {
          enable = true;
          settings = {
            format_on_save = {
              timeout_ms = 2000;
              lsp_format = "fallback";
            };
            formatters_by_ft =
              let
                prettier = {
                  __unkeyed-1 = "prettierd";
                  __unkeyed-2 = "prettier";
                  stop_after_first = true;
                };
              in
              {
                nix = [ "nixfmt" ];
                python = [ "ruff_format" ];
                go = [ "gofmt" ];
                rust = [ "rustfmt" ];
                sh = [ "shfmt" ];
                bash = [ "shfmt" ];
                javascript = prettier;
                javascriptreact = prettier;
                typescript = prettier;
                typescriptreact = prettier;
                json = prettier;
                jsonc = prettier;
                yaml = prettier;
                markdown = prettier;
                css = prettier;
                html = prettier;
              };
          };
        };
        diffview.enable = true;
        fidget.enable = true;
        flash.enable = true;
        fugitive.enable = true;
        indent-blankline = {
          enable = true;
          settings.scope.enabled = true;
        };
        oil = {
          enable = true;
          settings = {
            default_file_explorer = true;
            view_options.show_hidden = true;
          };
        };
        todo-comments.enable = true;
        trouble.enable = true;
        tmux-navigator.enable = true;
        gitsigns = {
          enable = true;
          settings = {
            current_line_blame = true;
          };
        };
        lualine = {
          enable = true;
          settings.options.theme = "catppuccin";
        };
        nvim-autopairs.enable = true;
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

      extraPlugins = with pkgs.vimPlugins; [
        vim-gnupg
        vim-repeat
        vim-rhubarb
        vim-unimpaired
      ];
    }
    (import ./autocmds.nix)
    (import ./completions.nix)
    (import ./elixir.nix { inherit pkgs; })
    (import ./keymaps.nix)
    (import ./lsp.nix)
    (import ./obsidian.nix { inherit pkgs; })
    (import ./treesitter.nix)
    (import ./vim-test.nix { inherit pkgs; })
  ];
}
