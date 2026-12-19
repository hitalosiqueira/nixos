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
      nixd = {
        enable = true;
        settings = {
          formatting.command = [ "nixfmt" ];
        };
      };
    };
  };
}
