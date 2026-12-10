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

            gittime = ''git commit --amend --date="$(date -Iseconds)" --no-edit'';
            switch = "just --justfile ${config.programs.nh.flake}/justfile switch";
            # Reuses the gh login so GitHub API calls are authenticated without storing the token.
            # omp-pin-release moves omp to its newest release before the lock update.
            update = "cd ${config.programs.nh.flake} && ${lib.getExe pkgs.omp-pin-release} && NIX_CONFIG=\"$(gh auth token 2>/dev/null | sed 's/^/access-tokens = github.com=/')\" nix flake update";

            # The commit takes flake.nix and omp/natives.json whole, so it
            # refuses to start when they have changes of yours.
            update-git = ''
              git -C ${config.programs.nh.flake} diff --quiet HEAD -- flake.nix omp/natives.json || \
                { echo "update-git: commit or stash your changes to flake.nix and omp/natives.json first" >&2; false; } && \
              update && \
              if ! git diff --quiet flake.lock flake.nix omp/natives.json; then
                git add flake.lock flake.nix omp/natives.json && \
                git commit flake.lock flake.nix omp/natives.json -m "chore: update flake.lock"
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

              copy() { command cat "$1" | wl-copy; }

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

              ar() {
                if (( $# == 0 )); then
                  command atuin resume
                  return
                fi

                local -A harnesses=(
                  agy antigravity
                  antigravity antigravity
                  claude claude-code
                  claude-code claude-code
                  codex codex
                  copilot copilot
                  grok grok
                  hermes hermes
                  kiro kiro
                  opencode opencode
                  pi pi
                  omp omp
                  vibe vibe
                )
                local target="" id="" arg next norm
                local -a atuin_args=()
                local i=1

                while (( i <= $# )); do
                  arg="$argv[i]"
                  next=""
                  (( i < $# )) && next="$argv[i+1]"

                  case "$arg" in
                    -h|--help)
                      print -- "usage: ar <target> <command-or-id> [atuin-flags]"
                      print -- "       ar <command-or-id> <target> [atuin-flags]"
                      return 0
                      ;;
                    --print|--as-is|--fork|--switch|--branch=*)
                      atuin_args+=("$arg")
                      ;;
                    --branch)
                      if [[ -z "$next" ]]; then
                        print -u2 -- "ar: --branch requires a value"
                        return 2
                      fi
                      atuin_args+=(--branch "$next")
                      (( i++ ))
                      ;;
                    --in=*|--in)
                      if [[ "$arg" == --in=* ]]; then
                        arg="''${arg#*=}"
                      else
                        if [[ -z "$next" ]]; then
                          print -u2 -- "ar: --in requires a value"
                          return 2
                        fi
                        arg="$next"
                        (( i++ ))
                      fi
                      norm="''${harnesses[(e)$arg]}"
                      if [[ -z "$norm" ]]; then
                        print -u2 -- "ar: unknown target: $arg"
                        return 2
                      fi
                      if [[ -n "$target" ]]; then
                        print -u2 -- "ar: multiple targets: $target, $norm"
                        return 2
                      fi
                      target="$norm"
                      ;;
                    --conversation=*|--resume=*|--session=*)
                      if [[ -n "$id" ]]; then
                        print -u2 -- "ar: multiple session ids"
                        return 2
                      fi
                      id="''${arg#*=}"
                      ;;
                    --conversation|--resume|--session|-r|resume)
                      if [[ -z "$next" ]]; then
                        print -u2 -- "ar: $arg requires a session id"
                        return 2
                      fi
                      if [[ -n "$id" ]]; then
                        print -u2 -- "ar: multiple session ids"
                        return 2
                      fi
                      id="$next"
                      (( i++ ))
                      ;;
                    -*)
                      print -u2 -- "ar: unknown option: $arg"
                      return 2
                      ;;
                    *)
                      norm="''${harnesses[(e)$arg]}"
                      if [[ -n "$norm" ]]; then
                        case "$next" in
                          --conversation|--conversation=*|--resume|--resume=*|--session|--session=*|-r|resume)
                            ;;
                          *)
                            if [[ -n "$target" ]]; then
                              print -u2 -- "ar: multiple targets: $target, $norm"
                              return 2
                            fi
                            target="$norm"
                            ;;
                        esac
                      else
                        if [[ -n "$id" ]]; then
                          print -u2 -- "ar: unexpected argument: $arg"
                          return 2
                        fi
                        id="$arg"
                      fi
                      ;;
                  esac
                  (( i++ ))
                done

                if [[ "$id" == *.jsonl ]]; then
                  id="''${id:t}"
                  id="''${id%.jsonl}"
                  id="''${id#*_}"
                fi

                if [[ -z "$target" || -z "$id" ]]; then
                  print -u2 -- "usage: ar <target> <command-or-id> [atuin-flags]"
                  print -u2 -- "       ar <command-or-id> <target> [atuin-flags]"
                  return 2
                fi

                command atuin resume --in "$target" "''${atuin_args[@]}" -- "$id"
              }
            ''
          ];
        };

        home.file.".p10k.zsh".source = ./p10k.zsh;
        home.file.".zsh/completions".source = ./completions;
      };
    };
}
