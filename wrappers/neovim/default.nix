inputs:
{
  config,
  options,
  wlib,
  lib,
  pkgs,
  ...
}:
let
  configSource = config.nvim-lib.mkConfigSource ./.;
in
{
  imports = [ wlib.wrapperModules.neovim ];
  options = {
    settings = {
      devMode = lib.mkOption {
        type = lib.types.bool;
        default = false;
        example = false;
        description = ''
          Enables additional development plugins.

          Setting this flag also implicitly will use an impure and hot reloadable
          config via `unwrappedConfig`. If you don't want that, set `hotReload`
          to `false`.
        '';
      };

      terminalMode = lib.mkOption {
        type = lib.types.bool;
        default = false;
        example = false;
        description = ''
          Enable features for using neovim as your terminal and terminal multiplexer.

          For gui environments this is best paired when using neovide instead
          of ghostty/kitty/wezterm/etc.
        '';
      };

      hotReload = lib.mkOption {
        type = lib.types.bool;
        default = config.settings.devMode;
        example = false;
        description = ''
          When enabled, neovim will use a mutable impure config path.

          This allows hot reloading of some settings. Defaults to the value of
          `devMode`, but exists so it can be forced off independently of
          `devMode`.

          When disabled, an immutable pure config in the `/nix/store` will be used.
        '';
      };

      # Have neovim use immutable config from /nix/store
      wrappedConfig = lib.mkOption {
        type = lib.types.either wlib.types.stringable lib.types.luaInline;
        default = "${configSource}";
        description = "Set of lua config files loaded into the /nix/store.";
      };

      # Have neovim use raw config folder for faster prototyping
      unwrappedConfig = lib.mkOption {
        type = lib.types.nullOr (lib.types.either wlib.types.stringable lib.types.luaInline);
        default = null;
        example = ''lib.generators.mkLuaInline "vim.uv.os_homedir() .. '/dev/nix/neovim'"'';
        description = ''
          Set an impure config path to load your config from. This can also be lua, but isn't explicitly required.

          This value is used when hotReload is true.'';
      };

      baseConfig = lib.mkOption {
        type = wlib.types.stringable;
        default = "${configSource}";
        defaultText = lib.literalExpression ''"''${introdus}/wrappers/neovim" (pure, in /nix/store)'';
        example = "/home/user/dev/introdus/wrappers/neovim";
        description = ''
          The introdus lua config (the folder holding `lua/introdus`,
          `plugin/`, `after/` and `snippets/`).

          The introdus wrapper loads this itself, before the `init.lua` of
          `settings.config_directory` runs (see `specs.introdus`), so a
          wrapper extending introdus does not need to set or load it. Point
          it at an impure path to hot reload the introdus config.
        '';
      };

      mapleader = lib.mkOption {
        type = lib.types.str;
        default = " ";
        description = ''
          Value of `vim.g.mapleader`. Introdus sets it before it registers its
          lze specs, because `<leader>` in a `keys` mapping is expanded when the
          mapping is created.
        '';
      };

      maplocalleader = lib.mkOption {
        type = lib.types.str;
        default = config.settings.mapleader;
        defaultText = lib.literalExpression "config.settings.mapleader";
        description = "Value of `vim.g.maplocalleader`.";
      };

      defaultCommand = lib.mkOption {
        type = lib.types.str;
        default = "luaeval('Snacks.dashboard()')";
        example = "execute('enew')";
        description = ''
          A default expression to be run when invoking bare nvim/vim/vi command
          while already nested inside a neovim terminal. The expression will be
          passed through lib.escapeShellArg.
        '';
      };

      defaultTerminalOpenStyle = lib.mkOption {
        type = lib.types.str;
        default = "split";
        example = "vsplit";
        description = "What orientation to open a file in when running vi in a nested terminal";
      };

      neovide = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Enable a neovide wrapper around the generated nvim binary.
        '';
      };

      guifont = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = "Font to set from external nix config";
      };

      # extraSpecs = lib.mkOption {
      #   type = lib.types.attrsOf lib.types.any;
      #   default = { };
      #   description = "Extra specs to integrate";
      # };

      # Inform lua which top level specs are enabled
      cats = lib.mkOption {
        readOnly = true;
        type = lib.types.attrsOf lib.types.bool;
        default = lib.mapAttrs (_: v: v.enable) config.specs;
      };
    };

    nvim-lib = {
      pluginInputs = lib.mkOption {
        type = lib.types.listOf (lib.types.attrsOf wlib.types.stringable);
        default = [ ];
        description = ''
          List of input sets that may provide `plugins-*` inputs for plugins not
          in nixpkgs. Definitions are merged, so an extending wrapper only adds
          its own inputs; introdus adds its own in `config`.
        '';
      };
      neovimPlugins = lib.mkOption {
        readOnly = true;
        type = lib.types.attrsOf wlib.types.stringable;
        # Makes plugins autobuilt from our inputs available with
        # `config.nvim-lib.neovimPlugins.<name_without_prefix>`
        default = config.nvim-lib.pluginsFromPrefix "plugins-" (
          lib.mergeAttrsList config.nvim-lib.pluginInputs
        );
      };

      mkConfigSource = lib.mkOption {
        type = lib.types.raw;
        readOnly = true;
        default =
          root:
          lib.fileset.toSource {
            inherit root;
            fileset = lib.fileset.unions (
              lib.filter lib.pathExists (
                map (p: root + "/${p}") [
                  "init.lua"
                  "lua"
                  "after"
                  "plugin"
                  "snippets"
                ]
              )
            );
          };
      };

      # This is from the official template and allows you to build plugins
      # that aren't in nixpkgs yet.
      pluginsFromPrefix = lib.mkOption {
        type = lib.types.raw;
        readOnly = true;
        default =
          prefix: inputs:
          lib.pipe inputs [
            lib.attrNames
            (lib.filter (s: lib.hasPrefix prefix s))
            (map (
              input:
              let
                name = lib.removePrefix prefix input;
              in
              {
                inherit name;
                value = config.nvim-lib.mkPlugin name inputs.${input};
              }
            ))
            lib.listToAttrs
          ];
      };
    };
  };

  config = {
    nvim-lib.pluginInputs = [ inputs ];

    # Build a neovide wrapper
    hosts.neovide.nvim-host.enable = config.settings.neovide;
    # noice complains due to this:
    # https://github.com/neovide/neovide/blob/ba8c41f4/website/docs/command-line-reference.md?plain=1#L225
    hosts.neovide.nvim-host.flags."--no-startup-message-capture" = true;

    settings.config_directory =
      assert lib.assertMsg (
        !config.settings.hotReload || config.settings.unwrappedConfig != null
      ) "settings.hotReload (defaults to settings.devMode) needs settings.unwrappedConfig to be set";
      if config.settings.hotReload then
        config.settings.unwrappedConfig
      else
        config.settings.wrappedConfig;

    settings.aliases = [
      "vi"
      "vim"
    ];

    # If run nested inside a neovim terminal, deal with it appropriately. --remote will pass args
    # to ':drop', but if no argument was specified it will error, so just run some default expression.
    # Otherwise, pass all the args through --remote. If not in nvim, just run as normal.
    runShell = [
      # bash
      ''
        # If we are nested in nvim already, and didn't provide arguments, run
        # some sane default.
        # If neovide is trying to run us, don't bother using rpc
        if ! ps -o ppid,comm -p $PPID | grep -q neovide && [[ $NVIM ]]; then
          if [ $# -eq 0 ]; then
            set -- --server $NVIM --remote-expr ${lib.escapeShellArg config.settings.defaultCommand}
          else
            set -- --server $NVIM --remote "$@"
          fi
        fi

        # This won't be set by neovide, but some terminal stuff expects it (checkhealth, etc)
        export TERM=xterm-256color
      ''
    ];

    # NOTE: Specs are enabled by default
    specs = {

      # The introdus lua config itself. It runs before the INIT_MAIN spec (the
      # init.lua of settings.config_directory), so a wrapper that extends
      # introdus gets nixInfo, lze, string.relpath and all introdus plugin
      # specs already set up, and only adds its own on top.
      #
      # lazy = true installs it under pack/*/opt, so neovim doesn't also
      # source its plugin/ as a start package. Instead the config below
      # prepends it to the runtimepath, ahead of settings.config_directory,
      # so introdus plugin/*.lua run first and the extending config's
      # plugin/*.lua can override them.
      introdus = {
        data = config.settings.baseConfig;
        pname = "introdus";
        lazy = true;
        before = [ "INIT_MAIN" ];
        info.dir = "${config.settings.baseConfig}";
        config =
          # lua
          ''
            local info = ...
            vim.opt.runtimepath:prepend(info.dir)
            require('introdus')
          '';
      };

      core = {
        data = lib.attrValues {
          inherit (pkgs.vimPlugins)
            lze
            lzextras
            mini-icons
            nvim-web-devicons
            plenary-nvim
            vim-repeat
            ;
        };

        runtimePkgs = lib.attrValues {
          inherit (pkgs)
            fd
            ripgrep
            tree-sitter
            universal-ctags
            ;
        };
      };

      lsp = {
        enable = config.settings.devMode;
        data = lib.attrValues {
          inherit (pkgs.vimPlugins)
            lazydev-nvim
            SchemaStore-nvim # json schemas
            nvim-lspconfig
            ;
        };

        mainInfo.nixdExtras = {
          get_configs =
            lib.generators.mkLuaInline
              # lua
              ''
                function(type, path)
                    return [[import ${./nixd.nix} "${pkgs.stdenv.hostPlatform.system}" "]] .. type .. [[" ]] .. (path or "./.")
                end
              '';
        };

        runtimePkgs = lib.attrValues {
          inherit (pkgs)
            bash-language-server
            ctags-lsp # fallback lsp
            just-lsp
            lua-language-server # lua_ls
            luau-lsp
            marksman # markdown
            nixd
            nix-doc
            pyright
            ruff # python
            taplo # toml
            typos-lsp
            vscode-json-languageserver # jsonls
            ;
        };
      };

      search = {
        after = [ "core" ];
        lazy = true;
        data =
          lib.attrValues {
            inherit (pkgs.unstable.vimPlugins)
              telescope-nvim
              telescope-fzf-native-nvim
              telescope-ui-select-nvim
              telescope-zoxide
              ;
          }
          ++ lib.optionals config.settings.devMode (
            lib.attrValues {
              inherit (config.nvim-lib.neovimPlugins)
                telescope-luasnip
                flash
                ;
            }
          );
        runtimePkgs = lib.attrValues {
          inherit (pkgs)
            zoxide
            ;
        };
      };

      ui = {
        after = [ "core" ];
        lazy = true;
        data =
          lib.attrValues {
            inherit (pkgs.vimPlugins)
              # catppuccin-nvim
              hardtime-nvim
              lualine-nvim
              neo-tree-nvim
              noice-nvim
              nvim-notify
              smart-splits-nvim
              tabby-nvim
              todo-comments-nvim
              trouble-nvim
              which-key-nvim
              ;
            inherit (config.nvim-lib.neovimPlugins)

              zen-mode # Using fork to fix a terminal mode error
              ;
          }
          ++ [
            (pkgs.vimPlugins.snacks-nvim.overrideAttrs (oldAttrs: {
              patches = (oldAttrs.patches or [ ]) ++ [
                # Prevent a crash related to github
                (pkgs.fetchpatch {
                  url = "https://github.com/fidgetingbits/snacks.nvim/commit/72b8677b18304eedf047f3c8c34ede09e3ae15ad.patch";
                  hash = "sha256-csqREyWXSjc7LRImSz/ETffZhaA7518zEFhllBKWbIA=";
                })

                # Prevent checkhealth from spamming errors for snacks features that aren't installed
                (pkgs.fetchpatch {
                  url = "https://github.com/fidgetingbits/snacks.nvim/commit/c65c76427d62640d30263d2cc3f3817d4d8747d3.patch";
                  hash = "sha256-lE6Pv2KRSm3s0gaILwGXrGftfw7ZzCL5jS6EZRGGZcw=";
                })
              ];
            }))
          ]
          ++ lib.optionals config.settings.neovide (
            lib.attrValues {
              inherit (config.nvim-lib.neovimPlugins)
                # Only in neovide because quitting closes the outer window
                confirm-quit
                ;
            }
          )
          ++ lib.optionals config.settings.terminalMode (
            lib.attrValues {
              inherit (pkgs.vimPlugins)
                toggleterm-nvim
                ;
              inherit (config.nvim-lib.neovimPlugins)
                telescope-toggleterm
                ;
            }
          );

        runtimePkgs = lib.attrValues {
          inherit (pkgs)
            chafa
            ;
        };
      };

      git = {
        after = [ "core" ];
        enable = config.settings.devMode;
        lazy = true;
        data = lib.attrValues {
          inherit (pkgs.vimPlugins)
            gitsigns-nvim
            neogit
            ;
        };
      };

      format = {
        after = [ "core" ];
        enable = config.settings.devMode;
        lazy = true;
        data = lib.attrValues {
          inherit (pkgs.vimPlugins)
            conform-nvim
            ;
        };
        runtimePkgs = lib.attrValues {
          inherit (pkgs)
            fixjson
            kdlfmt
            shfmt
            shellharden
            nixfmt
            statix
            treefmt
            rustfmt
            ruff
            yamlfmt
            prettier
            stylua
            ;
        };
      };

      kdl = {
        after = [ "format" ];
        enable = config.settings.devMode;
        lazy = true;
        data = lib.attrValues {
          inherit (pkgs.vimPlugins)
            kdl-vim
            ;
        };
      };

      markdown = {
        after = [ "core" ];
        lazy = true;
        data = lib.attrValues {
          inherit (pkgs.vimPlugins)
            vim-markdown-toc
            markdown-preview-nvim
            render-markdown-nvim
            obsidian-nvim
            ;
        };
      };

      ai = {
        after = [ "ui" ];
        enable = config.settings.devMode;
        lazy = true;
        data = lib.attrValues {
          inherit (pkgs.vimPlugins)
            codecompanion-nvim
            ;
        };
      };

      completion =
        let
          inherit (config.nvim-lib.neovimPlugins) blink-lib;
          blink-cmp = pkgs.callPackage ./blink-cmp.nix {
            src = inputs.plugins-blink-cmp;
            inherit blink-lib;
          };
        in
        {
          after = [ "core" ];
          lazy = true;
          data = [
            # Not lazy, since its plugin/ folder sets the LSP capabilities, which
            # has to happen before any language server starts
            {
              data = blink-cmp;
              lazy = false;
            }
            # Depends on the nixpkgs blink.cmp (v1) otherwise
            (pkgs.vimPlugins.blink-cmp-conventional-commits.overrideAttrs {
              dependencies = [
                blink-cmp
                blink-lib
              ];
            })
          ]
          ++ lib.attrValues {
            inherit (pkgs.vimPlugins)
              blink-cmp-spell
              colorful-menu-nvim # provide additional info for completion suggestions
              luasnip
              ;
          }
          ++ lib.optionals config.settings.devMode (
            lib.attrValues {

              inherit (pkgs.vimPlugins)
                friendly-snippets
                vim-snippets
                ;
            }
          );
        };

      editing =
        let
          # One nvim-treesitter (from pkgs.unstable) for every grammar, so devMode
          # doesn't pull in a second nvim-treesitter from pkgs alongside it
          treesitter = pkgs.unstable.vimPlugins.nvim-treesitter.withPlugins (
            plugins:
            with plugins;
            [
              bash
              html
              json
              json5
              just
              markdown
              nix
              python
              query # treesitter scm queries
              toml
              yaml
              zsh
            ]
            ++ lib.optionals config.settings.devMode [
              asm
              c
              cmake
              cpp
              git_config
              gitcommit
              gitignore
              go
              java
              javascript
              jinja
              jq
              kconfig
              kdl
              lua
              nasm
              regex
              rust
            ]
          );
        in
        {
          after = [ "core" ];
          lazy = true;
          data =
            lib.attrValues {
              inherit (pkgs.vimPlugins)
                comment-nvim
                cutlass-nvim
                indent-blankline-nvim
                mini-ai
                mini-surround
                vim-easy-align
                nvim-treesitter-context
                ;
              inherit (config.nvim-lib.neovimPlugins)
                nvim-toggler
                nvim-better-n
                resession
                pick-resession
                treesitter-textobjects # New enough to not use old nvim-treesitter
                ;
            }
            ++ [ treesitter ]
            ++ (lib.attrValues {
              inherit (pkgs.vimPlugins)
                nvim-ts-autotag
                ;
            });

        };
    };

    # https://birdeehub.github.io/nix-wrapper-modules/neovim.html#tips-and-tricks
    specMods = _: {
      options.runtimePkgs = options.runtimePkgs // {
        description = ''
          A runtimePkgs spec field to put packages on the PATH.
          If the spec is disabled, these packages are not included.
        '';
      };

      options.mainInfo = lib.mkOption {
        type = wlib.types.attrsRecursive;
        default = { };
        description = "an optional mainInfo spec field to add to the main info plugin instead of the spec specific one";
      };
    };
    runtimePkgs = config.specCollect (acc: v: acc ++ (v.runtimePkgs or [ ])) [ ];

    info = lib.mkMerge (
      config.specCollect (acc: v: acc ++ lib.optional (v.mainInfo or { } != { }) v.mainInfo) [ ]
    );
  };
}
