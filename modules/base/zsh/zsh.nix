{
  flake.modules.nixos.cli =
    {
      config,
      lib,
      pkgs,
      username,
      ...
    }:
    {
      programs.zsh = {
        enable = true;
        # Home Manager runs compinit after it sets the user's fpath. A second
        # run here sees another fpath, so each one rebuilds the dump of the other.
        enableGlobalCompInit = false;
      };
      users.defaultUserShell = pkgs.zsh;

      home-manager.users.${username} = {
        programs.atuin = {
          enable = true;
          enableZshIntegration = true;
          settings = {
            # Keep age secret keys out of the history. zsh gets the same rule below.
            history_filter = [
              "SOPS_AGE_KEY"
              "AGE-SECRET-KEY-"
            ];
            # This file replaces the one that atuin writes on its first run,
            # which sets this value.
            enter_accept = true;
          };
        };

        programs.lsd = {
          enable = true;
          enableZshIntegration = true;
          settings = {
            date = "relative";
            ignore-globs = [ ".git" ];
            total-size = true;
            sorting.dir-grouping = "first";
          };
        };

        programs.zoxide = {
          enable = true;
          enableZshIntegration = true;
          # `cd` jumps to the best match when the path does not exist. `cdi` opens a picker.
          options = [
            "--cmd"
            "cd"
          ];
        };

        programs.yazi = {
          enable = true;
          enableZshIntegration = true;
          settings.mgr.show_hidden = true;
          keymap.mgr.prepend_keymap = [
            {
              on = "u";
              run = "shell 'gdu' --block";
              desc = "Disk usage (gdu)";
            }
          ];
        };

        programs.zsh = {
          enable = true;
          enableCompletion = true;
          autosuggestion.enable = true;
          syntaxHighlighting.enable = true;
          defaultKeymap = "viins";
          shellAliases = {
            cat = "bat";
            ll = lib.mkForce "lsd -lah";
            lld = "ll -L";
            htop = "btop";
            ncdu = "gdu";
            vi = "nvim";
            vim = "nvim";
            neofetch = "fastfetch";
            sshl = ''awk 'tolower($1) == "host" { for (i = 2; i <= NF; i++) if ($i !~ /[*?!]/) print $i }' ~/.ssh/config'';

            ar = "omp --from-agy";
            gittime = ''git commit --amend --date="$(date -Iseconds)" --no-edit'';
            switch = "just --justfile ${config.programs.nh.flake}/justfile switch";
            # Reuses the gh login so GitHub API calls are authenticated without storing the token.
            # The pin updaters move omp, orca, and exrpd to their newest releases before the lock update.
            update = "cd ${config.programs.nh.flake} && ${lib.getExe pkgs.omp-pin-release} && ${lib.getExe pkgs.orca-pin-release} && ${lib.getExe pkgs.exrpd-pin-release} && NIX_CONFIG=\"$(gh auth token 2>/dev/null | sed 's/^/access-tokens = github.com=/')\" nix flake update";

            # The commit takes the pin files whole, so it refuses to start when
            # they have changes of yours.
            update-git = ''
              git -C ${config.programs.nh.flake} diff --quiet HEAD -- flake.nix omp/natives.json orca/release.json exrpd/releases.json || \
                { echo "update-git: commit or stash your changes to flake.nix, omp/natives.json, orca/release.json, and exrpd/releases.json first" >&2; false; } && \
              update && \
              if ! git diff --quiet flake.lock flake.nix omp/natives.json orca/release.json exrpd/releases.json; then
                git add flake.lock flake.nix omp/natives.json orca/release.json exrpd/releases.json && \
                git commit flake.lock flake.nix omp/natives.json orca/release.json exrpd/releases.json -m "chore: update flake.lock"
              fi
            '';
          };
          history = {
            size = 10000;
            path = "$HOME/.zsh_history";
            ignorePatterns = [
              "*SOPS_AGE_KEY*"
              "*AGE-SECRET-KEY-*"
            ];
          };

          plugins = [
            {
              name = "powerlevel10k";
              src = pkgs.zsh-powerlevel10k;
              file = "share/zsh-powerlevel10k/powerlevel10k.zsh-theme";
            }
          ];
          initContent = lib.mkMerge [
            # Autoloadable completion functions (_kubie, _sops); must be in
            # fpath before compinit runs.
            (lib.mkOrder 400 ''
              fpath+=(~/.zsh/completions)
            '')
            (lib.mkBefore ''
              if [[ -r "''${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-''${(%):-%n}.zsh" ]]; then
                source "''${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-''${(%):-%n}.zsh"
              fi
            '')
            ''
              KEYTIMEOUT=1

              autoload -Uz select-quoted select-bracketed edit-command-line
              zle -N select-quoted
              zle -N select-bracketed
              zle -N edit-command-line
              for m in visual viopp; do
                for c in {a,i}{\',\",\`}; do bindkey -M $m $c select-quoted; done
                for c in {a,i}''${(s..)^:-'()[]{}<>bB'}; do bindkey -M $m $c select-bracketed; done
              done
              bindkey -M vicmd '^V' edit-command-line
            ''
            ''
              export BAST_NO_TELEMETRY=1

              [[ -f ~/.p10k.zsh ]] && source ~/.p10k.zsh

              if (( $+commands[gh] )); then
                gh() {
                  command gh "$@"
                  local gh_status=$?
                  if [[ "$1" == "auth" ]]; then
                    (( $+functions[p10k_refresh_gh_user] )) && p10k_refresh_gh_user
                  fi
                  return $gh_status
                }
              fi

              for f in ~/.zsh/completions/*.zsh(N); do source "$f"; done
              [[ -f ~/.zshrc.local ]] && source ~/.zshrc.local

              gith() {
                printf "\033[1mgit aliases:\033[0m\n"
                printf "  \033[33mmost\033[0m    most changed files in the last year\n"
                printf "  \033[33mwho\033[0m     top contributors by commit count\n"
                printf "  \033[33mbug\033[0m     files most associated with bug fixes\n"
                printf "  \033[33mcom\033[0m     commit activity by month\n"
                printf "  \033[33mhotfix\033[0m  hotfix/revert commits from the last year\n"
              }

              copy() { if (( $# == 0 )); then wl-copy; else command cat -- "$@" | wl-copy; fi; }

              zip() { command zip -r "$@" -x "*/node_modules/*" -x "*/.direnv/*"; }

              go() {
                if [[ "$1" == "test" ]]; then
                  shift; command gotest "$@"
                else
                  command go "$@"
                fi
              }

              browser() {
                case "$1" in
                  chrome) echo chrome > ~/.cache/browser-mode ;;
                  brave)  echo brave  > ~/.cache/browser-mode ;;
                  auto)   rm -f ~/.cache/browser-mode ;;
                  status|"")
                    if [[ -r ~/.cache/browser-mode ]]; then
                      echo "mode: $(cat ~/.cache/browser-mode)"
                    else
                      echo "mode: auto"
                    fi
                    ;;
                  *) echo "usage: browser [chrome|brave|auto|status]" ;;
                esac
              }
            ''
          ];
        };

        home.file.".p10k.zsh".source = ./p10k.zsh;
        home.file.".zsh/completions".source = ./completions;
      };
    };
}
