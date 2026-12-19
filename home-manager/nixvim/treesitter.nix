{
  plugins = {
    treesitter = {
      enable = true;
      settings.highlight.enable = true;
      settings.ensure_installed = [
        "bash"
        "dockerfile"
        "go"
        "javascript"
        "json"
        "lua"
        "markdown"
        "nix"
        "python"
        "rust"
        "typescript"
        "yaml"
      ];
    };
    treesitter-context.enable = true;
  };
}
