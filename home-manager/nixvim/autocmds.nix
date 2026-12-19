{
  autoCmd = [
    {
      event = [ "BufWritePre" ];
      callback = {
        __raw = "function() vim.lsp.buf.format({ async = false, timeout_ms = 2000 }) end";
      };
    }
    {
      event = [
        "BufReadPre"
        "BufNewFile"
      ];
      pattern = [
        "/tmp/*"
        "/dev/shm/*"
        "/run/secrets/*"
        "*sops*"
        "*.age"
        "*.gpg"
        "*.asc"
      ];
      callback = {
        __raw = ''
          function()
            vim.opt_local.undofile = false
            vim.opt_local.swapfile = false
            vim.opt_local.backup = false
            vim.opt_local.writebackup = false
            vim.opt.shada = ""
          end
        '';
      };
    }
  ];
}
