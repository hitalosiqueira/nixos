{
  plugins.lsp = {
    enable = true;

    servers = {
      gopls.enable = true;
      bashls.enable = true;
      jsonls.enable = true;
      lua_ls.enable = true;
      marksman.enable = true;
      yamlls.enable = true;
      basedpyright.enable = true;
      ruff.enable = true;
      ts_ls.enable = true;
      dockerls.enable = true;
      rust_analyzer = {
        enable = true;
        installCargo = false;
        installRustc = false;
      };
      nixd = {
        enable = true;
        settings = {
          formatting.command = [ "nixfmt" ];
        };
      };
    };
  };
}
