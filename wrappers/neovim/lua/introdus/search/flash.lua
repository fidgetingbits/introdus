return {
  {
    'flash.nvim',
    event = { 'BufReadPost', 'BufNewFile' },
    -- stylua: ignore
    keys = {
      { "s",         mode = { "n", "x", "o" }, function() require('flash').jump() end, desc = "Flash", },
      { "S",         mode = { "n", "x", "o" }, function() require('flash').treesitter() end, desc = "Flash Treesitter", },
      { "v",         mode = { "v"},            function() require('flash').treesitter() end, desc = "Flash Treesitter", },
      { "r",         mode = "o",               function() require('flash').remote() end, desc = "Remote Flash", },
      { "R",         mode = { "o", "x" },      function() require('flash').treesitter_search() end, desc = "Treesitter Search", },

      {
        "<c-s>",
        mode = { "c" },
        function()
          local flash = require('flash')
          flash.toggle()
          local enabled = require('flash.config').modes.search.enabled
          vim.notify('Flash search ' .. (enabled and 'enabled' or 'disabled'))
        end,
        desc = "Toggle Flash Search",
      },
    },
  },
}
