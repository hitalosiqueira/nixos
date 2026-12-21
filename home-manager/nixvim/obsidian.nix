{ pkgs, ... }:
{
  extraPlugins = [
    pkgs.vimPlugins.obsidian-nvim
  ];

  extraConfigLua = ''
    local obsidian_vault = vim.fn.expand("~/Sync/notes")
    local obsidian_loaded = false

    if vim.fn.isdirectory(obsidian_vault) == 1 then
      require("obsidian").setup({
        legacy_commands = false,
        workspaces = {
          {
            name = "notes",
            path = obsidian_vault,
          },
        },
        notes_subdir = "00-Inbox",
        new_notes_location = "notes_subdir",
        daily_notes = {
          folder = "Daily",
          date_format = "%Y-%m-%d",
          template = "Daily.md",
        },
        templates = {
          folder = "Templates",
          date_format = "%Y-%m-%d",
          time_format = "%H:%M",
        },
        completion = {
          min_chars = 2,
        },
        picker = {
          name = "telescope.nvim",
        },
        frontmatter = {
          enabled = false,
        },
      })
      obsidian_loaded = true
    end

    _G.hsiq_obsidian_cmd = function(subcmd)
      if not obsidian_loaded then
        vim.notify("Obsidian vault not found at " .. obsidian_vault, vim.log.levels.WARN)
        return
      end
      vim.cmd("Obsidian " .. subcmd)
    end
  '';
}
