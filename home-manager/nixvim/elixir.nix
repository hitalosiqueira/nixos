{ pkgs, ... }:
let
  # Mirrors nrg's pkgs/nix/home-manager/neovim/nrg-vim-plugins
  relatedFiles = pkgs.vimUtils.buildVimPlugin {
    name = "vim-related-files";
    src = pkgs.fetchFromGitHub {
      owner = "synchronal";
      repo = "related-files.nvim";
      rev = "14f7123b6081fd77d40519092e18e3b81588dffd";
      hash = "sha256-ztXtSm/PQTaT2woejI6rFfMGouWP/gokIAamTe2AMy4=";
    };
    dependencies = [
      pkgs.vimPlugins.telescope-nvim
      pkgs.vimPlugins.plenary-nvim
    ];
  };
in
{
  extraPackages = [ pkgs.elixir-ls ];
  extraPlugins = [ relatedFiles ];

  plugins.lsp.servers.elixirls = {
    enable = true;
    cmd = [ "${pkgs.elixir-ls}/scripts/language_server.sh" ];
    extraOptions.root_dir.__raw = ''
      function(bufnr, on_dir)
        -- Prefer the nearest mix.exs: nrg is not an umbrella app
        local fname = vim.api.nvim_buf_get_name(bufnr)
        local matches = vim.fs.find({ 'mix.exs' }, { upward = true, limit = 2, path = fname })
        local project_mix_exs, maybe_umbrella_mix_exs = unpack(matches)
        on_dir(vim.fs.dirname(project_mix_exs or maybe_umbrella_mix_exs))
      end
    '';
  };

  plugins.luasnip = {
    enable = true;
    fromSnipmate = [ { paths = ./snippets; } ];
  };

  keymaps = [
    {
      action = "<cmd>Telescope related_files<cr>";
      key = "<leader>sr";
      options.desc = "Find related files";
    }
  ];
}
