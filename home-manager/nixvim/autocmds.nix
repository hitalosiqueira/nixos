{
  autoCmd = [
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
    {
      event = [ "FileType" ];
      pattern = [ "markdown" ];
      callback = {
        __raw = ''
          function()
            vim.opt_local.conceallevel = 2
            vim.opt_local.wrap = true
            vim.opt_local.linebreak = true
          end
        '';
      };
    }
  ];
}
