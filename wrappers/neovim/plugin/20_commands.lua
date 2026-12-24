-- Reloads /plugin files for now only
vim.api.nvim_create_user_command('ReloadConfig', function()
  -- Reload both the introdus config (settings.baseConfig) and the extending
  -- config (settings.config_directory). With the introdus spec, these are
  -- separate folders.
  local folders = {
    nixInfo(nil, 'settings', 'baseConfig'),
    nixInfo(nil, 'settings', 'config_directory'),
  }
  -- NOTE: lze plugin specs aren't idempotent on re-load() and spam
  -- 'attempted to add <foo> twice', so only plugin/ and ftplugin/ are reloaded.
  -- dofile(config_folder .. '/init.lua')

  -- Reload some critical runtime files
  local function source_files(path)
    local files = vim.fn.glob(path, false, true)
    for _, file in ipairs(files) do
      local ok, err = pcall(vim.cmd, 'silent! source ' .. file)
      if not ok then
        print('Error sourcing ' .. file .. ': ' .. err)
      end
      -- print('Loaded ' .. file)
    end
  end
  local seen = {}
  for _, config_folder in ipairs(folders) do
    if type(config_folder) == 'string' and not seen[config_folder] then
      seen[config_folder] = true
      source_files(config_folder .. '/plugin/**/*.vim')
      source_files(config_folder .. '/plugin/**/*.lua')
      source_files(config_folder .. '/ftplugin/**/*.vim')
      source_files(config_folder .. '/ftplugin/**/*.lua')
    end
  end

  -- Force re-detection of filetype for the current buffer
  vim.cmd('filetype detect')

  vim.cmd('ReloadSnippets')

  print('Configuration reloaded!')
end, {})
