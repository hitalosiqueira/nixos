{
  plugins.obsidian = {
    enable = true;
    settings = {
      legacy_commands = false;
      workspaces = [
        {
          name = "notes";
          path = "~/Sync/notes";
        }
      ];
      notes_subdir = "00-Inbox";
      new_notes_location = "notes_subdir";
      daily_notes = {
        folder = "Daily";
        date_format = "%Y-%m-%d";
        template = "Daily.md";
      };
      templates = {
        folder = "Templates";
        date_format = "%Y-%m-%d";
        time_format = "%H:%M";
      };
      completion = {
        min_chars = 2;
      };
      picker.name = "telescope.nvim";
      frontmatter.enabled = false;
    };
  };
}
