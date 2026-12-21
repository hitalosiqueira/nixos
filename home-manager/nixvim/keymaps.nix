{
  globals = {
    mapleader = " ";
    maplocalleader = " ";
  };

  plugins.lsp.keymaps = {
    lspBuf = {
      "gD" = "declaration";
      "gd" = "definition";
      "gi" = "implementation";
      "gr" = "references";
      "K" = "hover";
      "<leader>k" = "signature_help";
      "<leader>ca" = "code_action";
      "<leader>rn" = "rename";
    };
  };

  keymaps = [
    {
      action.__raw = "vim.diagnostic.goto_prev";
      key = "[d";
      options.desc = "Previous diagnostic";
    }
    {
      action.__raw = "vim.diagnostic.goto_next";
      key = "]d";
      options.desc = "Next diagnostic";
    }
    {
      action = ":Oil<cr>";
      key = "-";
      options.desc = "Open parent directory (Oil)";
    }
    {
      action = ":Trouble diagnostics toggle<cr>";
      key = "<leader>xx";
      options.desc = "Workspace diagnostics (Trouble)";
    }
    {
      action = ":Trouble diagnostics toggle filter.buf=0<cr>";
      key = "<leader>xd";
      options.desc = "Buffer diagnostics (Trouble)";
    }
    {
      action = ":Trouble todo toggle<cr>";
      key = "<leader>xt";
      options.desc = "TODO comments (Trouble)";
    }
    {
      action.__raw = "function() require('flash').jump() end";
      key = "<leader>j";
      mode = [
        "n"
        "x"
        "o"
      ];
      options.desc = "Flash jump";
    }
    {
      action.__raw = "function() require('flash').treesitter() end";
      key = "<leader>J";
      mode = [
        "n"
        "x"
        "o"
      ];
      options.desc = "Flash Treesitter";
    }
    {
      action = ":DiffviewOpen<cr>";
      key = "<leader>gd";
      options.desc = "Open Git diffview";
    }
    {
      action = ":DiffviewFileHistory %<cr>";
      key = "<leader>gh";
      options.desc = "File Git history (Diffview)";
    }
    {
      action.__raw = "function() require('conform').format({ async = true, lsp_format = 'fallback' }) end";
      key = "<leader>f";
      options.desc = "Format buffer";
    }
    {
      action = ":w<cr>:TestSuite";
      key = "<leader>ts";
      options.desc = "Test suite";
    }
    {
      action = ":w<cr>:TestLast";
      key = "<leader>tr";
      options.desc = "Repeat last test run";
    }
    {
      action = ":w<cr>:TestNearest";
      key = "<leader>tt";
      options.desc = "Test nearest";
    }
    {
      action = ":w<cr>:TestFile";
      key = "<leader>tf";
      options.desc = "Test file";
    }
    {
      action = ":TmuxNavigateLeft<cr>";
      key = "<c-h>";
      options.desc = "Navigate left";
    }
    {
      action = ":TmuxNavigateRight<cr>";
      key = "<c-l>";
      options.desc = "Navigate right";
    }
    {
      action = ":TmuxNavigateUp<cr>";
      key = "<c-k>";
      options.desc = "Navigate up";
    }
    {
      action = ":TmuxNavigateDown<cr>";
      key = "<c-j>";
      options.desc = "Navigate down";
    }
    {
      action = ":Telescope find_files<cr>";
      key = "<leader>sf";
      options.desc = "Search files";
    }
    {
      action = ":Telescope grep_string<cr>";
      key = "<leader>a";
      options.desc = "Grep string under cursor";
    }
    {
      action = ":Telescope live_grep<cr>";
      key = "<leader>sw";
      options.desc = "Search text or pattern";
    }
    {
      action = ":Telescope buffers<cr>";
      key = "<leader>sb";
      options.desc = "Search buffers";
    }
    {
      action = ":Telescope help_tags<cr>";
      key = "<leader>sh";
      options.desc = "Search help";
    }
    {
      action = ":Telescope oldfiles<cr>";
      key = "<leader>so";
      options.desc = "Search recent files";
    }
    {
      action = ":Telescope commands<cr>";
      key = "<leader>sc";
      options.desc = "Search commands";
    }
    {
      action = ":TodoTelescope<cr>";
      key = "<leader>st";
      options.desc = "Search TODO comments";
    }
    {
      action.__raw = "function() _G.hsiq_obsidian_cmd('quick_switch') end";
      key = "<leader>oo";
      options.desc = "Obsidian quick switch";
    }
    {
      action.__raw = "function() _G.hsiq_obsidian_cmd('search') end";
      key = "<leader>os";
      options.desc = "Obsidian search vault";
    }
    {
      action.__raw = "function() _G.hsiq_obsidian_cmd('new') end";
      key = "<leader>on";
      options.desc = "Obsidian new note";
    }
    {
      action.__raw = "function() _G.hsiq_obsidian_cmd('today') end";
      key = "<leader>od";
      options.desc = "Obsidian today's daily note";
    }
    {
      action.__raw = "function() _G.hsiq_obsidian_cmd('backlinks') end";
      key = "<leader>ob";
      options.desc = "Obsidian backlinks";
    }
    {
      action.__raw = "function() _G.hsiq_obsidian_cmd('template') end";
      key = "<leader>ot";
      options.desc = "Obsidian insert template";
    }
    {
      action = "<C-u>zz";
      key = "<C-u>";
      options = {
        silent = false;
      };
    }
    {
      action = "<C-d>zz";
      key = "<C-d>";
      options = {
        silent = false;
      };
    }
    {
      action = "${"[[\"_dP]]"}";
      key = "<leader>p";
      options = {
        silent = false;
      };
      mode = "x";
    }
    {
      action = "${"[[\"+Y]]"}";
      key = "<leader>Y";
      options = {
        silent = false;
      };
    }
    {
      action = "${"[[\"+y]]"}";
      key = "<leader>y";
      options = {
        silent = false;
      };
    }
  ];
}
