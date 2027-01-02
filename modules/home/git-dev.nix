# Git settings for development systems. This will enable things like per-folder
# and per project git configurations to enable git-force specific commit
# signing. It relies on ssh key signing only.

# When using auth this expects a yubikey should be used. Touching shouldn't be
# required for most repos that don't actually need auth, but we want it for
# ones we are doing dev on. Solution is to hardcode repos that require auth and
# default to ssh for those only

{
  config,
  osConfig,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.introdus.gitDev;
  home = config.home.homeDirectory;

  forges = {
    # forge name   email prefix
    "codeberg.org" = "noreply";
    "github.com" = "users.noreply";
    "gitlab.com" = "users.noreply";
  };
  forgeEmail = forge: prefix: "${cfg.handle}@${prefix}.${forge}";

  insteadOfList =
    domain: urls:
    urls
    |> lib.map (url: {
      "ssh://git@${domain}/${url}" = {
        insteadOf = "https://${domain}/${url}";
      };
    });

  workRepoNames =
    lib.attrNames cfg.workRepos
    # nixfmt hack
    |> lib.optionals osConfig.hostSpec.isWork;

  workDomain =
    domain:
    lib.optionals (osConfig.hostSpec.isWork && (cfg.workRepos ? ${domain})) cfg.workRepos.${domain};

  # FIXME: This should take an explicit list of work domains instead of deriving from workDomain only, in
  # case it's not a public forge.
  alwaysSshRepos =
    lib.unique ((lib.attrNames cfg.devRepos) ++ workRepoNames)
    # A work domain doesn't have to also be listed in devRepos
    |> lib.map (domain: insteadOfList domain ((cfg.devRepos.${domain} or [ ]) ++ (workDomain domain)))
    |> lib.concatLists
    |> lib.foldl' lib.recursiveUpdate { };
in
{
  options = {
    introdus.gitDev = {
      enable = lib.mkEnableOption "git development settings";
      handle = lib.mkOption {
        default = osConfig.hostSpec.handle;
        example = "wukong";
        type = lib.types.str;
        description = "Git user name, also used to build forge noreply emails";
      };
      sshFolder = lib.mkOption {
        default = "${home}/.ssh";
        example = "/home/wukong/.ssh";
        type = lib.types.str;
        description = "Folder holding the ssh public key used for signing";
      };
      publicKey = lib.mkOption {
        default =
          if osConfig.hostSpec.useYubikey then
            "${config.introdus.gitDev.sshFolder}/id_yubikey.pub"
          else
            "${config.introdus.gitDev.sshFolder}/id_ed25519.pub";
        type = lib.types.str;
        description = "Path to the ssh public key used as the git signing key";
      };
      email = lib.mkOption {
        default = osConfig.hostSpec.email;
        example = {
          git.primary = "wukong@personal-domain.com";
          work = "wukong@work-domain.com";
        };
        # FIXME: Make the type more strict
        type = lib.types.attrsOf lib.types.anything;
        description = "Emails to use: `git.primary` for personal repos and `work` (a string or list) for work repos";
        # FIXME: add a check to ensure primary and work exist in the set
      };

      extraForges = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = {
        };
        example = {
          "gitee.com" = "users.noreply";
        };
        description = "Additional set of forges and emails";
      };

      primaryForge = lib.mkOption {
        type = lib.types.str;
        default = "codeberg.org";
        example = "github.com";
        description = ''
          Forge whose email is used when a repo has remotes on several forges, e.g. one hosted on
          Codeberg and mirrored to GitHub. Work forges still take precedence. Set user.email in the
          repo itself for exceptions.
        '';
      };

      devFolders = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [ "/home/wukong/src" ];
        description = "List of folders to set your private dev git settings";
      };
      devRepos = lib.mkOption {
        default = { };
        example =
          let
            handle = config.introdus.gitDev.handle;
          in
          {
            "github.com" = [
              "${handle}/private1"
              "${handle}/private2"
            ];
          };
        type = lib.types.attrsOf (lib.types.listOf lib.types.str);
        description = "List of git repos to include ssh insteadOf url substitutions for";
      };

      workFolders = lib.mkOption {
        default = [ ];
        example = [ "${home}/work/dev/" ];
        type = lib.types.listOf lib.types.str;
        description = "List of folders to set your work dev git settings";
      };

      workForges = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = {
        };
        example = {
          "gitee.com" = "users.noreply";
        };
        description = "Set of work forges and the full email to use for repos with a remote on them";
      };

      workRepos = lib.mkOption {
        default = { };
        example = {
          "github.com" = [
            "workOrg/private1"
            "workOrg/private2"
          ];
        };
        type = lib.types.attrsOf (lib.types.listOf lib.types.str);
        # FIXME: Test this is still true after changes
        description = ''
          List of work servers to include ssh insteadOf url substitutions for.
          If you want to swap an entire server, leave the repo part an empty string
        '';
      };
      # FIXME: Make this is a list of paths that we check all of for the presence of the specified keys?
      # or just take absolute paths for keys and ditch this option?
      keysPath = lib.mkOption {
        default = "hosts/common/users/super/keys/";
        type = lib.types.str;
        example = "hosts/common/users/wukong/keys/";
        description = "Path, relative to the flake root, of the folder holding devKeys and workKeys";
      };
      devKeys = lib.mkOption {
        default = [ ];
        example = [ "id_foo.pub" ];
        type = lib.types.listOf lib.types.str;
        description = "List of pub keys to allow for mark as verified for git signing on personal projects";
      };
      workKeys = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [ "id_foo.pub" ];
        description = "List of pub keys to allow for mark as verified for git signing on work projects";
      };
      usePrivateEmails = lib.mkOption {
        default = true;
        type = lib.types.bool;
        example = false;
        description = ''
          If true, enables noreply emails to be configured for all major forges.
                  NOTE: The email is built using your handle like:
                  ${config.introdus.gitDev.handle}@users.noreply.codeberg.org
        '';
      };
    };
  };

  config = lib.mkIf cfg.enable {
    programs.git = {

      settings = {
        user = {
          name = cfg.handle; # Default name for all git operations
          email = cfg.email.git.primary; # # Default email for all git operations
          signingkey = "${cfg.publicKey}";
        };
        init.defaultBranch = "main";
        pull.rebase = "true";
        push.autoSetupRemote = true;
        remote.origin.prune = true;
        rebase.autoStash = true;

        # Don't warn on empty git add calls. Because of "git re-commit" automation
        advice.addEmptyPathspec = false;

        url = alwaysSshRepos;

        commit.gpgsign = "true";
        gpg = {
          format = "ssh";
          # See later zsh alias for how we handle yubikey ssh signing with git
          ssh.allowedSignersFile = "${home}/.ssh/allowed_signers";
        };

        alias = {
          wa = "! ${lib.getExe pkgs.introdus.git-worktree-add}";
        };
      };
      includes =
        let
          privateGitConfig = {
            user = {
              name = cfg.handle;
              # FIXME: Change this to private maybe? Otherwise it's redundant with the global setting
              email = cfg.email.git.primary;
            };
          };
          workGitConfig = {
            user = {
              # FIXME: Probably change this to an option
              name = osConfig.hostSpec.userFullName;
              # Takes the first work email out of a possible list
              email = if (lib.isList cfg.email.work) then lib.head cfg.email.work else cfg.email.work;
            };
          };
          mapFolders =
            paths: contents:
            lib.map (f: {
              condition = "gitdir:${f}";
              inherit contents;
            }) paths;
          # Like mapPrivateRemotes, but construct the noreply email from the handle
          mapRemotes =
            let
              mkInclude = name: value: cond: {
                condition = cond;
                contents.user.email = forgeEmail name value;
              };
            in
            remotes:
            remotes
            |> lib.mapAttrsToList (
              name: value: [
                (mkInclude name value "hasconfig:remote.*.url:**/*${name}/**")
                (mkInclude name value "hasconfig:remote.*.url:git@${name}:*/**")
              ]
            )
            |> lib.flatten;

          # Like mapRemotes, but use the email given as the attribute value as-is
          # FIXME: should just change the way the emails are generated and re-use mapRemotes
          mapPrivateRemotes =
            let
              mkInclude = name: value: cond: {
                condition = cond;
                contents.user.email = value;
              };
            in
            remotes:
            remotes
            |> lib.mapAttrsToList (
              name: value: [
                (mkInclude name value "hasconfig:remote.*.url:**/*${name}/**")
                (mkInclude name value "hasconfig:remote.*.url:git@${name}:*/**")
              ]
            )
            |> lib.flatten;
          allForges = forges // cfg.extraForges;
        in
        # Order matters. Last match wins, so we want granular email changes last. hasconfig matches the
        # url of any remote and can't be limited to origin, so the primary forge has to follow the others
        (mapFolders cfg.devFolders privateGitConfig)
        ++ (mapFolders cfg.workFolders workGitConfig)
        ++ (mapRemotes (lib.removeAttrs allForges [ cfg.primaryForge ]))
        ++ (mapRemotes (lib.filterAttrs (name: _: name == cfg.primaryForge) allForges))
        ++ (mapPrivateRemotes cfg.workForges);

      signing = {
        signByDefault = true;
        key = cfg.publicKey;
      };
    };

    programs.zsh = {
      initContent = ''
        # git can't handle ssh-add -L output with a yubikey sk-ssh entry,
        # so we alias git here to force it to use the ssh-agent output
        if [[ -n $SSH_CONNECTION ]]; then
            export GIT_EDITOR="vim"
            TEMP_KEY=$(mktemp)
            ssh-add -L | head -n 1 >"$TEMP_KEY"
            alias git="git -c user.signingKey=$TEMP_KEY"
        fi
      '';
      shellAliases = {
        # git commit
        gcm = "git commit -m";
        gcem = "git commit -e -m";
        gcmcf = "git commit -m 'chore: update flake.lock'";
        gca = "git commit --amend";
        gcan = "git commit --amend --no-edit";
        gcam = "git commit --amend -m";
        gcnv = "git commit --no-verify";

        # git restore
        gr = "git restore";
        gra = "git restore :/";
        grs = "git restore --staged";
        grsa = "git restore --staged :/";

        # git add
        ga = "git add";
        gau = "git add --update";
        # Only add updates to files that are already staged
        gas = "git add --update $(git diff --name-only --cached)";
        # "git add again" - Re-add changes for anything that was already
        # staged. Useful for pre-commit changes, etc
        gaa = "git update-index --again";

        # git status
        gs = "git status --untracked-files=no";
        gsa = "git status";
        gst = "git stash";
        gstp = "git stash pop";

        # git switch
        gsw = "git switch";
        gswc = "git switch -c";
        gco = "git checkout";

        # git branch
        gb = "git branch";
        gbr = "git branch -r";

        # git fetch
        gf = "git fetch";
        gfa = "git fetch --all";
        gfu = "git fetch upstream";
        gfm = "git fetch origin master";

        # git diff
        gds = "git diff --staged";
        gd = "git diff";

        # git push
        gp = "git push";
        gpf = "git push --force-with-lease";

        # git cherry-pick
        gcp = "git cherry-pick";
        gcpc = "git cherry-pick --continue";
        gcps = "git cherry-pick --skip";
        gcpa = "git cherry-pick --abort";
        gcpe = "git cherry-pick --edit";
        gcpn = "git cherry-pick --no-commit";

        # others
        gl = "git log";
        glo = "git log --oneline";
        gln = "git log --name-only";
        glp = "git --no-pager log -c --no-ext-diff --no-color"; # Override fancy diff
        gc = "git clone";
        gcl = "git clone $(wl-paste)"; # clone url from c[l]ipboard (can't use gcc :P)
        gcs = "git clone --depth 1"; # shallow clone
        grst = "git reset --soft ";
        gsr = "git fetch && git rebase"; # "git smart rebase"
        grp = ''f() { local rev=$(git rev-parse "$1"); echo "$rev"; echo "$rev" | wl-copy; }; f'';
      };
    };

    home = {
      packages = lib.attrValues { inherit (pkgs) worktrunk jujutsu; };
      file.".ssh/allowed_signers".text =
        let
          # FIXME: This should integrate cfg.devMails and check cfg.usePrivateEmails
          devEmails = lib.mapAttrsToList forgeEmail (forges // cfg.extraForges);
          # If email.work is set and not set it to "", returns a list of said emails
          workEmail =
            if (cfg.email ? work) then
              if (lib.isList cfg.email.work) then
                cfg.email.work
              else
                lib.flatten [
                  (lib.filter (n: n != "") [ cfg.email.work ])
                ]
            else
              [ ];
          genGitEmailKeys =
            emails: keys:
            lib.concatMapStringsSep "\n" (
              key:
              let
                signers =
                  emails
                  |> lib.filter (s: s != "")
                  # nixfmt hack
                  |> lib.concatStringsSep ",";
                keyContent =
                  "${cfg.keysPath}/${key}"
                  |> lib.custom.relativeToRoot
                  # nixfmt hack
                  |> lib.fileContents;
              in
              ''${signers} namespaces="git" ${keyContent}''
            ) keys;
        in
        ''
          ${genGitEmailKeys devEmails cfg.devKeys}
          ${genGitEmailKeys workEmail cfg.workKeys}
        '';

      sessionVariables = {
        # FIXME: This should add a test for when we have a
        # flag for if neovim is used for git editor and
        # similar
        # Unset rather than "" when neovim is off: git treats an empty GIT_EDITOR as the editor command
        GIT_EDITOR = lib.mkIf config.introdus.neovim.enable osConfig.hostSpec.defaultEditor;
      };
    };
  };

}
