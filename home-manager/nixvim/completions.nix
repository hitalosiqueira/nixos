{
  plugins = {
    cmp = {
      enable = true;
      settings = {
        sources = [
          { name = "nvim_lsp"; }
          { name = "luasnip"; }
          { name = "path"; }
        ];
        mapping = {
          __raw = ''
            (function()
              local luasnip = require("luasnip")

              local function tab_mapping(direction, select_fn)
                return cmp.mapping(function(fallback)
                  if cmp.visible() then
                    select_fn()
                  elseif luasnip.locally_jumpable(direction) then
                    luasnip.jump(direction)
                  else
                    fallback()
                  end
                end, { "i", "s" })
              end

              return {
                ['<C-Space>'] = cmp.mapping.complete(),
                ['<C-d>'] = cmp.mapping.scroll_docs(-4),
                ['<C-e>'] = cmp.mapping.close(),
                ['<C-f>'] = cmp.mapping.scroll_docs(4),

                ['<CR>'] = cmp.mapping(function(fallback)
                  if cmp.visible() then
                    if luasnip.expandable() then
                      luasnip.expand()
                    else
                      cmp.confirm({ select = true })
                    end
                  else
                    fallback()
                  end
                end),

                ["<Tab>"] = tab_mapping(1, cmp.select_next_item),
                ["<S-Tab>"] = tab_mapping(-1, cmp.select_prev_item),
              }
            end)()
          '';
        };
      };
    };
  };
}
