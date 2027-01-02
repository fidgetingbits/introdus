vim.filetype.add({
  filename = {
    ['zshrc'] = 'zsh',
    ['zshenv'] = 'zsh',
    ['sieve'] = 'sieve',
  },
  pattern = {
    -- Negative priority, so that env.nix and such still go by their extension
    ['env.*'] = { 'sh', { priority = -1 } },
    ['.*zshrc'] = 'zsh',
    ['.*zsh'] = 'zsh',
    ['.*zsh.theme'] = 'zsh',
  },
})
