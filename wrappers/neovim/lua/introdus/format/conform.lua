return {
  {
    'conform.nvim',
    lazy = false,
    enabled = nixInfo(false, 'settings', 'devMode'),
    after = function(_)
      local conform = require('conform')

      conform.setup({
        formatters_by_ft = {
          -- Conform will run multiple formatters sequentially
          -- FIXME: switch to use treefmt
          lua = { 'stylua' },
          luau = { 'stylua' },
          kdl = { 'kdlfmt' },
          python = { 'ruff' },
          nix = { 'nixfmt', 'statix' },
          rust = { 'rustfmt' },
          -- IMPORTANT: shellharden is busted on a lot of scripts, so don't add here
          sh = { 'shfmt' },
          zsh = { 'shfmt' },
          json = { 'fixjson', 'prettier' },
          yaml = { 'yamlfmt', 'prettier' },
          toml = { 'taplo' },
          -- Use a sub-list to run only the first available formatter
          -- javascript = { { "prettierd", "prettier" } },
        },
        formatters = {
          kdlfmt = {
            command = 'kdlfmt',
            args = { 'format', '--kdl-version', 'v1', '--stdin' },
            stdin = true,
          },
          statix = {
            command = 'statix',
            args = { 'fix', '--stdin' },
            stdin = true,
          },
        },
        format_on_save = function(bufnr)
          -- Disable with a global or buffer-local variable
          if vim.g.disable_autoformat or vim.b[bufnr].disable_autoformat then
            return
          end
          return { timeout_ms = 500, lsp_format = 'fallback' }
        end,
      })

      vim.api.nvim_create_user_command('FormatDisable', function(args)
        if args.bang then
          -- FormatDisable! will disable formatting just for this buffer
          vim.b.disable_autoformat = true
          vim.notify('Conform buffer auto-format disabled')
        else
          vim.g.disable_autoformat = true
          vim.notify('Conform global auto-format disabled')
        end
      end, {
        desc = 'Disable autoformat-on-save',
        bang = true,
      })
      vim.api.nvim_create_user_command('FormatEnable', function()
        vim.b.disable_autoformat = false
        vim.g.disable_autoformat = false
        vim.notify('Conform auto-format enabled')
      end, {
        desc = 'Re-enable autoformat-on-save',
      })
      vim.api.nvim_create_user_command('FormatToggle', function(args)
        if args.args == 'buffer' then
          vim.b.disable_autoformat = not vim.b.disable_autoformat
          vim.notify(
            'Conform buffer auto-format ' .. (vim.b.disable_autoformat and 'disabled' or 'enabled')
          )
        elseif args.args == 'global' then
          vim.g.disable_autoformat = not vim.g.disable_autoformat
          vim.notify(
            'Conform global auto-format ' .. (vim.g.disable_autoformat and 'disabled' or 'enabled')
          )
        else
          local disable = not (vim.g.disable_autoformat or vim.b.disable_autoformat)
          vim.b.disable_autoformat = disable
          vim.g.disable_autoformat = disable
          vim.notify(
            'Conform auto-format ' .. (vim.g.disable_autoformat and 'disabled' or 'enabled')
          )
        end
      end, {
        nargs = '?',
        complete = function()
          return { 'buffer', 'global' }
        end,
        desc = 'Toggle autoformat-on-save',
      })

      vim.keymap.set({ 'n', 'x' }, '<leader>FF', function()
        conform.format({
          lsp_fallback = true,
          async = false,
          timeout_ms = 1000,
        })
      end, { desc = '[F]ormat [F]ile' })

      vim.keymap.set(
        { 'n', 'x' },
        '<leader>tFb',
        '<cmd>FormatToggle buffer<CR>',
        { desc = '[T]oggle [F]ormatting for buffer' }
      )
      vim.keymap.set(
        { 'n', 'x' },
        '<leader>tFg',
        '<cmd>FormatToggle global<CR>',
        { desc = '[T]oggle [F]ormatting globally' }
      )
      vim.keymap.set({ 'n', 'x' }, '<leader>Ft', vim.cmd.FormatToggle, { desc = '[Format] toggle' })
    end,
  },
}
