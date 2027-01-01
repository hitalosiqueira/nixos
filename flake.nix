{
  description = "Multi-host declarative NixOS configuration (workstations, Vaultwarden server, installer ISO, and NixVim)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    nixvim = {
      url = "github:nix-community/nixvim/nixos-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    home-manager = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    plasma-manager = {
      url = "github:nix-community/plasma-manager";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };

    antigravity-nix = {
      url = "github:jacopone/antigravity-nix";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-utils.inputs.systems.follows = "nixvim/systems";
    };
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    deploy-rs = {
      url = "github:serokell/deploy-rs";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    lanzaboote = {
      url = "github:nix-community/lanzaboote";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      ...
    }@inputs:
    let
      identity = import ./lib/identity.nix;
      system = "x86_64-linux";
      supportedSystems = [
        system
        "aarch64-linux"
        "aarch64-darwin"
      ];
      forAllSystems = nixpkgs.lib.genAttrs supportedSystems;
      pkgs = import nixpkgs { inherit system; };
      nixvimConfig = ./home-manager/nixvim/config.nix;

      mkHost =
        modules:
        nixpkgs.lib.nixosSystem {
          inherit system modules;
          specialArgs = { inherit inputs; };
        };

      hostDirs = nixpkgs.lib.filterAttrs (
        name: type: type == "directory" && name != "installer" && name != "anon-vm"
      ) (builtins.readDir ./hosts);
    in
    {
      homeModules = {
        nixvim = import ./home-manager/nixvim {
          inherit (inputs) nixvim nixpkgs;
        };
        tmux = import ./home-manager/tmux;
        kitty = import ./home-manager/kitty;
        shell = import ./home-manager/shell;
        git = import ./home-manager/git;
      };

      nixosConfigurations = nixpkgs.lib.mapAttrs (name: _: mkHost [ ./hosts/${name} ]) hostDirs;

      deploy.nodes.vault = {
        hostname = "vault";
        sshUser = identity.username;
        user = "root";
        autoRollback = true;
        magicRollback = true;
        profiles.system = {
          path = inputs.deploy-rs.lib.${system}.activate.nixos self.nixosConfigurations.vault;
        };
      };

      apps.${system} = {
        bootstrap-remote = {
          type = "app";
          meta.description = "Provision a remote NixOS workstation over SSH via nixos-anywhere + disko";
          program = "${
            pkgs.writeShellApplication {
              name = "bootstrap-remote";
              runtimeInputs = with pkgs; [
                git
                openssh
                coreutils
              ];
              text = ''
                export BOOTSTRAP_LIB="${./scripts/lib/scaffold.sh}"
                exec bash ${./scripts/bootstrap-remote.sh} "$@"
              '';
            }
          }/bin/bootstrap-remote";
        };

        test-vm = {
          type = "app";
          meta.description = "Test NixOS workstation bootstrap inside a local QEMU/KVM VM";
          program = "${
            pkgs.writeShellApplication {
              name = "test-vm";
              runtimeInputs = with pkgs; [
                qemu_kvm
                openssh
                rsync
                gnutar
                coreutils
                git
              ];
              text = ''
                export OVMF_CODE_FD="${pkgs.OVMF.fd}/FV/OVMF_CODE.fd"
                export OVMF_VARS_FD="${pkgs.OVMF.fd}/FV/OVMF_VARS.fd"
                exec bash ${./scripts/test-vm.sh} "$@"
              '';
            }
          }/bin/test-vm";
        };

        steamdeck-setup = {
          type = "app";
          meta.description = "Provision a SteamOS Steam Deck over SSH (Tailscale, SSH, Syncthing, Flatpaks, Ludusavi harvest, CLI)";
          program = "${
            pkgs.writeShellApplication {
              name = "steamdeck-setup";
              runtimeInputs = with pkgs; [
                openssh
                coreutils
                patchelf
              ];
              text = ''
                export AUTHORIZED_KEYS_FILE="${
                  pkgs.writeText "steamdeck-authorized-keys" (
                    nixpkgs.lib.concatStringsSep "\n" identity.sshKeys + "\n"
                  )
                }"
                exec bash ${./scripts/steamdeck-setup.sh} "$@"
              '';
            }
          }/bin/steamdeck-setup";
        };
      };

      devShells.${system} = {
        default = pkgs.mkShell {
          packages = with pkgs; [
            nixfmt
            statix
            deadnix
            shellcheck
            actionlint
            gitleaks
            sops
            age
            ssh-to-age
            deploy-rs
          ];
          shellHook = ''
            if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
              git config core.hooksPath .githooks
            fi
          '';
        };

        go = pkgs.mkShell {
          packages = [
            pkgs.go
            pkgs.gopls
            pkgs.delve
          ];
        };

        python = pkgs.mkShell {
          packages = with pkgs; [
            python3
            uv
            ruff
            basedpyright
          ];
        };

        node = pkgs.mkShell {
          packages = with pkgs; [
            nodejs
            pnpm
            typescript
            typescript-language-server
          ];
        };

        rust = pkgs.mkShell {
          packages = with pkgs; [
            rustc
            cargo
            clippy
            rustfmt
            rust-analyzer
          ];
        };
      };

      formatter = forAllSystems (sys: nixpkgs.legacyPackages.${sys}.nixfmt-tree);

      templates = {
        go = {
          path = ./templates/go;
          description = "Go development environment (go, gopls, delve) with direnv";
        };
        python = {
          path = ./templates/python;
          description = "Python development environment (python3, uv, ruff, basedpyright) with direnv";
        };
        node = {
          path = ./templates/node;
          description = "Node.js/TypeScript development environment (nodejs, pnpm, typescript, typescript-language-server) with direnv";
        };
        rust = {
          path = ./templates/rust;
          description = "Rust development environment (rustc, cargo, clippy, rustfmt, rust-analyzer) with direnv";
        };
      };

      checks.${system} = {
        formatting =
          pkgs.runCommand "check-formatting"
            {
              nativeBuildInputs = [ pkgs.nixfmt ];
            }
            ''
              find ${./.} -name '*.nix' -exec nixfmt --check {} +
              touch $out
            '';

        statix =
          let
            statixConfig = pkgs.writeText "statix.toml" ''
              disabled = ["repeated_keys"]
              ignore = ["hosts/*/hardware-configuration.nix"]
            '';
          in
          pkgs.runCommand "check-statix"
            {
              nativeBuildInputs = [ pkgs.statix ];
            }
            ''
              statix check --config ${statixConfig} ${./.}
              touch $out
            '';

        deadnix =
          pkgs.runCommand "check-deadnix"
            {
              nativeBuildInputs = [ pkgs.deadnix ];
            }
            ''
              find ${./.} -name '*.nix' ! -name 'hardware-configuration.nix' -exec deadnix --fail {} +
              touch $out
            '';

        shellcheck =
          pkgs.runCommand "check-shellcheck"
            {
              nativeBuildInputs = [ pkgs.shellcheck ];
            }
            ''
              find ${./scripts} -type f -name '*.sh' -exec shellcheck {} +
              shellcheck ${./home-manager/tmux/sessionizer.sh}
              shellcheck ${./home-manager/dev-env/setup.sh}
              shellcheck ${./.githooks/pre-commit}
              touch $out
            '';

        actionlint =
          pkgs.runCommand "check-actionlint"
            {
              nativeBuildInputs = [ pkgs.actionlint ];
            }
            ''
              actionlint ${./.github/workflows}/*.yml
              touch $out
            '';

        nixvim-smoke =
          pkgs.runCommand "check-nixvim-smoke"
            {
              nativeBuildInputs = [ self.packages.${system}.nixvim ];
            }
            ''
              # 1. Without ~/Sync/notes (portable work laptop scenario)
              HOME="$(mktemp -d)"
              export HOME
              printf '# Hello\n' > "$HOME/test.md"
              nvim --headless "$HOME/test.md" \
                "+lua assert(vim.g.mapleader == ' ', 'mapleader not loaded')" \
                "+lua assert(pcall(require, 'flash'), 'flash.nvim failed to load')" \
                "+lua assert(pcall(require, 'todo-comments'), 'todo-comments.nvim failed to load')" \
                "+lua assert(pcall(require, 'ibl'), 'indent-blankline.nvim failed to load')" \
                "+lua local n = require('lualine.utils.notices'); n.show_notices(); local msg = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n'); vim.cmd('bwipeout!'); assert(#msg == 0, 'lualine notices: ' .. msg)" \
                "+lua assert(type(_G.hsiq_obsidian_cmd) == 'function', 'obsidian guard missing')" \
                "+lua assert(vim.v.errmsg == ''', 'vim errmsg without vault: ' .. vim.v.errmsg)" \
                +qa

              # 2. With ~/Sync/notes (hsiq workstation scenario)
              mkdir -p "$HOME/Sync/notes/00-Inbox" "$HOME/Sync/notes/Daily" "$HOME/Sync/notes/Templates"
              nvim --headless \
                "+lua assert(vim.fn.exists(':Obsidian') == 2, ':Obsidian command not registered when vault exists')" \
                "+lua assert(vim.v.errmsg == ''', 'vim errmsg with vault: ' .. vim.v.errmsg)" \
                +qa
              touch $out
            '';

        tmux-kitty-smoke =
          pkgs.runCommand "check-tmux-kitty-smoke"
            {
              nativeBuildInputs = [
                self.packages.${system}.tmux
                self.packages.${system}.kitty
              ];
            }
            ''
              HOME="$(mktemp -d)"
              export HOME

              tmux-sessionizer --help | grep -q -- '--agy'
              ts --help | grep -q -- 'TMUX_SESSIONIZER_DIRS'
              ta --help | grep -q -- '--list-agy'
              kitty-sync-config --help | grep -q -- '--install'

              # Fixture for --list-projects (leaf git repo, container dir, missing dir)
              mkdir -p "$HOME/Projects/alpha" "$HOME/Projects/beta" "$HOME/leaf-repo/.git"
              projects="$(TMUX_SESSIONIZER_DIRS="$HOME/Projects:$HOME/leaf-repo:$HOME/does-not-exist" tmux-sessionizer --list-projects)"
              printf '%s\n' "$projects" | grep -q "$HOME/Projects/alpha"
              printf '%s\n' "$projects" | grep -q "$HOME/Projects/beta"
              printf '%s\n' "$projects" | grep -q "$HOME/leaf-repo"

              # Verify standalone tmux.conf parses cleanly and registers keybindings
              TMUX_TMPDIR="$(mktemp -d)"
              export TMUX_TMPDIR
              tmux -L smoke-test new-session -d -s smoke "sleep 30"
              keys="$(tmux -L smoke-test list-keys -T prefix)"
              printf '%s\n' "$keys" | grep -Eq 'bind-key +-T prefix +f '
              printf '%s\n' "$keys" | grep -Eq 'bind-key +-T prefix +a '
              printf '%s\n' "$keys" | grep -Eq 'bind-key +-T prefix +A '
              printf '%s\n' "$keys" | grep -Eq 'bind-key +-T prefix +r '
              tmux -L smoke-test show-options -g status-right | grep -q -- '--status-badge'

              # Verify --status-badge is empty with 0 agy windows and renders agy:1 when tagged
              TMUX_SOCK="$TMUX_TMPDIR/tmux-$(id -u)/smoke-test"
              test -z "$(TMUX="$TMUX_SOCK,0,0" tmux-sessionizer --status-badge)"
              tmux -L smoke-test set-window-option -t smoke:1 @agy_conv_id "test-conv-1"
              TMUX="$TMUX_SOCK,0,0" tmux-sessionizer --status-badge | grep -q 'agy:1'
              tmux -L smoke-test kill-server

              # Verify kitty wrapper passes through --version and +subcommands without injecting --config
              kitty --version | grep -q 'kitty'

              # Verify self-contained kitty config export (no /nix/store references)
              kitty_out="$(kitty-sync-config --print)"
              printf '%s\n' "$kitty_out" | grep -q 'JetBrainsMono Nerd Font Mono'
              printf '%s\n' "$kitty_out" | grep -q 'macos_option_as_alt yes'
              printf '%s\n' "$kitty_out" | grep -qi '#1e1e2e'
              if printf '%s\n' "$kitty_out" | grep -q '/nix/store'; then
                echo "Unexpected /nix/store reference in standalone kitty.conf" >&2
                exit 1
              fi

              touch $out
            '';

        dev-env-smoke =
          pkgs.runCommand "check-dev-env-smoke"
            {
              nativeBuildInputs = [
                self.packages.${system}.dev-env
                pkgs.git
                pkgs.zsh
              ];
            }
            ''
              HOME="$(mktemp -d)"
              export HOME
              export XDG_CONFIG_HOME="$HOME/.config"

              # Seed simulated corporate work laptop dotfiles
              printf 'export WORK_VAR=preserved\n' > "$HOME/.zshrc"
              git config --global user.name "Work User"
              git config --global user.email "work@company.example"
              git config --global user.signingkey "ssh-ed25519 WORKKEY"

              help_out="$(dev-env-setup --help)"
              printf '%s\n' "$help_out" | grep -q -- '--caps-to-ctrl'
              dry_out="$(dev-env-setup --dry-run --no-fonts)"
              printf '%s\n' "$dry_out" | grep -q 'dry-run'

              # Run twice to verify full idempotency
              dev-env-setup --no-fonts
              dev-env-setup --no-fonts

              # Verify ~/.zshrc hook is idempotent and preserves corporate content
              grep -Fxq 'export WORK_VAR=preserved' "$HOME/.zshrc"
              hook_count="$(grep -Fc '# >>> hsiq-dev-env >>>' "$HOME/.zshrc")"
              test "$hook_count" -eq 1
              test -f "$HOME/.zshrc.local"

              # Verify Zsh init script syntax
              zsh -n "${self.packages.${system}.shell}/share/hsiq-shell/init.zsh"

              # Verify Git UX include works WITHOUT touching work identity or signing
              test "$(git config --global user.email)" = "work@company.example"
              test "$(git config --global user.signingkey)" = "ssh-ed25519 WORKKEY"
              test "$(git config merge.conflictStyle)" = "zdiff3"
              test "$(git config core.pager)" = "delta"
              if grep -Eiq 'email|signingkey' "$XDG_CONFIG_HOME/hsiq-dev/gitconfig"; then
                echo "Portable gitconfig must not contain identity or signing keys" >&2
                exit 1
              fi

              # Verify Atuin is strictly local-only (never points to personal vault)
              grep -Fq 'auto_sync = false' "$XDG_CONFIG_HOME/atuin/config.toml"
              if grep -Fq 'vault.tail04b7a1.ts.net' "$XDG_CONFIG_HOME/atuin/config.toml"; then
                echo "Portable atuin config must not reference personal vault sync" >&2
                exit 1
              fi

              # Verify all Catppuccin configs exist and contain zero /nix/store references
              for cfg in \
                "$XDG_CONFIG_HOME/kitty/kitty.conf" \
                "$XDG_CONFIG_HOME/bat/config" \
                "$XDG_CONFIG_HOME/bat/themes/Catppuccin Mocha.tmTheme" \
                "$XDG_CONFIG_HOME/btop/btop.conf" \
                "$XDG_CONFIG_HOME/btop/themes/catppuccin_mocha.theme" \
                "$XDG_CONFIG_HOME/yazi/theme.toml" \
                "$XDG_CONFIG_HOME/lazygit/config.yml" \
                "$XDG_CONFIG_HOME/hsiq-dev/gitconfig" \
                "$XDG_CONFIG_HOME/hsiq-dev/gitignore"; do
                test -f "$cfg"
                if grep -Fq '/nix/store' "$cfg"; then
                  echo "Unexpected /nix/store reference in $cfg" >&2
                  exit 1
                fi
              done

              unset NIX_SSL_CERT_FILE SSL_CERT_FILE
              status_out="$(dev-env-setup --status)"
              printf '%s\n' "$status_out" | grep -q 'git include:      active'
              printf '%s\n' "$status_out" | grep -q 'git user.email:   work@company.example'
              printf '%s\n' "$status_out" | grep -q 'core CLI tools:   all present on PATH'
              printf '%s\n' "$status_out" | grep -q 'TLS certs:        ok'
              warn_out="$(NIX_SSL_CERT_FILE=/nonexistent/ca.pem dev-env-setup --status)"
              printf '%s\n' "$warn_out" | grep -q 'TLS certs:        WARN'

              # Simulate work Mac where ~/.zshrc is a read-only symlink sourcing ~/.zshrc.mine
              HOME2="$(mktemp -d)"
              RO_DIR="$(mktemp -d)"
              printf 'source ~/.zshrc.mine\n' > "$RO_DIR/zshrc"
              chmod 0444 "$RO_DIR/zshrc"
              ln -s "$RO_DIR/zshrc" "$HOME2/.zshrc"
              HOME="$HOME2" XDG_CONFIG_HOME="$HOME2/.config" dev-env-setup --no-fonts
              grep -Fq '# >>> hsiq-dev-env >>>' "$HOME2/.zshrc.mine"
              status2_out="$(HOME="$HOME2" XDG_CONFIG_HOME="$HOME2/.config" dev-env-setup --status)"
              printf '%s\n' "$status2_out" | grep -q 'zshrc hook:       installed'

              touch $out
            '';

        cli-scripts =
          let
            hsiqCfg = self.nixosConfigurations.hsiq.config;
            findPkg =
              name: pkgsList:
              nixpkgs.lib.findFirst (
                p: (p.pname or p.name or "") == name
              ) (throw "Package ${name} not found") pkgsList;
            syshealthPkg = findPkg "syshealth" hsiqCfg.environment.systemPackages;
            batteryModePkg = findPkg "battery-mode" hsiqCfg.environment.systemPackages;
            usbPkg = findPkg "usb" hsiqCfg.environment.systemPackages;
            anonVmPkg = findPkg "anon-vm" hsiqCfg.environment.systemPackages;
            hmPackages = hsiqCfg.home-manager.users.${identity.username}.home.packages;
            deckPkg = findPkg "deck" hmPackages;
            displaysPkg = findPkg "displays" hmPackages;
            phonePkg = findPkg "phone" hmPackages;
            tabletPkg = findPkg "tablet" hmPackages;
            iptvPkg = findPkg "iptv" hmPackages;
            mediaPkg = findPkg "media" hmPackages;
            projectorPkg = findPkg "projector" hmPackages;
            notePkg = findPkg "note" hmPackages;
            kdeconnectSyncPkg = findPkg "kdeconnect-sync-peers" hmPackages;
            tmuxSessionizerPkg = findPkg "tmux-sessionizer-bundle" hmPackages;
            kittySyncPkg = findPkg "kitty-sync-config" hmPackages;
          in
          pkgs.runCommand "check-cli-scripts"
            {
              nativeBuildInputs = [
                syshealthPkg
                batteryModePkg
                usbPkg
                anonVmPkg
                deckPkg
                displaysPkg
                phonePkg
                tabletPkg
                iptvPkg
                mediaPkg
                projectorPkg
                notePkg
                kdeconnectSyncPkg
                tmuxSessionizerPkg
                kittySyncPkg
              ];
            }
            ''
              syshealth --help | grep -q -- '--vault'
              syshealth --help | grep -q -- '--phone'
              syshealth --help | grep -q -- '--tablet'
              syshealth --help | grep -q -- '--all'
              battery-mode --help | grep -q 'conservation'
              usb --help | grep -q 'blocked'
              anon-vm --help | grep -q -- '--headless'
              anon-vm --help | grep -q -- '--offline'
              anon-vm --help | grep -q -- '--share'
              deck --help | grep -q 'stream'
              deck --help | grep -q 'second-screen'
              deck --help | grep -q 'emu'
              deck --help | grep -q 'clean'
              deck --help | grep -q 'update'
              deck stream --help | grep -q -- '--no-gamemode'
              deck sunshine --help | grep -q 'enable'
              deck second-screen --help | grep -q -- '--res'
              deck emu --help | grep -q 'push-bios'
              deck sync-pair --help | grep -q -- '--vault-only'
              deck clean --help | grep -q -- '--dry-run'
              deck update --help | grep -q -- '--skip-flatpaks'
              displays --help | grep -q 'extend'
              phone --help | grep -q 'webcam'
              phone --help | grep -q 'sync-pair'
              tablet --help | grep -q 'mirror'
              tablet --help | grep -q 'sync-pair'
              iptv --help | grep -q 'channel'
              iptv --help | grep -q 'sync-pair'
              media --help | grep -q 'push'
              media --help | grep -q 'yt'
              media --help | grep -q 'playlist'
              media --help | grep -q 'iptv'
              projector --help | grep -q 'movie'
              projector --help | grep -q 'launch'
              projector --help | grep -q 'input'
              note --help | grep -q 'idea'
              note --help | grep -q 'learn'
              note --help | grep -q 'weekly'
              note --help | grep -q 'chores'
              note --help | grep -q 'sync-pair'
              note --help | grep -q 'sync-unpair'
              note --help | grep -q 'sync-status'
              kdeconnect-sync-peers --help | grep -q 'Tailscale'
              tmux-sessionizer --help | grep -q -- '--agy'
              ts --help | grep -q -- '--list-projects'
              ta --help | grep -q -- '--list-agy'
              kitty-sync-config --help | grep -q -- '--install'
              touch $out
            '';

        sops =
          pkgs.runCommand "check-sops"
            {
              nativeBuildInputs = [ (pkgs.python3.withPackages (ps: [ ps.pyyaml ])) ];
            }
            ''
              python3 - ${./secrets} <<'EOF'
              import pathlib, sys, yaml

              secrets_dir = pathlib.Path(sys.argv[1])
              files = sorted(secrets_dir.glob("*.yaml"))
              assert files, f"No secret YAML files found in {secrets_dir}"

              def check_encrypted(obj, path):
                  if isinstance(obj, dict):
                      for k, v in obj.items():
                          if str(k).endswith("_unencrypted"):
                              continue
                          check_encrypted(v, f"{path}.{k}")
                  elif isinstance(obj, list):
                      for i, v in enumerate(obj):
                          check_encrypted(v, f"{path}[{i}]")
                  else:
                      if not (isinstance(obj, str) and obj.startswith("ENC[")):
                          raise SystemExit(f"Unencrypted secret value at {path}")

              for path in files:
                  data = yaml.safe_load(path.read_text())
                  if not isinstance(data, dict) or "sops" not in data:
                      raise SystemExit(f"{path.name}: missing top-level 'sops' metadata")
                  sops_meta = data["sops"]
                  if not isinstance(sops_meta.get("age"), list) or not sops_meta["age"]:
                      raise SystemExit(f"{path.name}: missing sops.age recipients")
                  if not str(sops_meta.get("mac", "")).startswith("ENC["):
                      raise SystemExit(f"{path.name}: missing encrypted sops.mac")
                  for k, v in data.items():
                      if k == "sops":
                          continue
                      check_encrypted(v, f"{path.name}:{k}")
              EOF
              touch $out
            '';

        skills =
          let
            hmHomeFiles =
              self.nixosConfigurations.hsiq.config.home-manager.users.${identity.username}.home.file;
            hmHomeFileNames = builtins.toJSON (builtins.attrNames hmHomeFiles);
          in
          pkgs.runCommand "check-skills"
            {
              nativeBuildInputs = [ (pkgs.python3.withPackages (ps: [ ps.pyyaml ])) ];
            }
            ''
              python3 - ${./.agents/skills} ${./home-manager/skills} ${./AGENTS.md} ${./home-manager/GEMINI.md} ${pkgs.writeText "hm-home-files.json" hmHomeFileNames} <<'EOF'
              import json, pathlib, re, sys, yaml

              workspace_dir = pathlib.Path(sys.argv[1])
              global_dir = pathlib.Path(sys.argv[2])
              workspace_rules = pathlib.Path(sys.argv[3])
              global_rules = pathlib.Path(sys.argv[4])
              hm_files = set(json.loads(pathlib.Path(sys.argv[5]).read_text()))

              name_re = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
              max_rule_bytes = 24000

              def validate_rule_file(path: pathlib.Path, hm_target: str | None = None) -> None:
                  raw = path.read_bytes()
                  if not raw.strip():
                      raise SystemExit(f"{path}: rule file is empty")
                  if len(raw) > max_rule_bytes:
                      raise SystemExit(f"{path}: {len(raw)} bytes exceeds Antigravity {max_rule_bytes}-byte cap")
                  if hm_target and hm_target not in hm_files:
                      raise SystemExit(f"{path}: {hm_target} not wired in Home Manager home.file")

              def validate_skill_dir(root: pathlib.Path, require_hm_file: bool) -> None:
                  skill_files = sorted(root.glob("*/SKILL.md"))
                  assert skill_files, f"No SKILL.md files found under {root}"
                  for path in skill_files:
                      text = path.read_text(encoding="utf-8")
                      parts = text.split("---\n", 2)
                      if len(parts) < 3 or parts[0] != "":
                          raise SystemExit(f"{path}: missing YAML frontmatter delimited by '---'")
                      frontmatter = yaml.safe_load(parts[1])
                      body = parts[2].strip()
                      if not isinstance(frontmatter, dict):
                          raise SystemExit(f"{path}: YAML frontmatter must be a mapping")
                      name = frontmatter.get("name")
                      desc = frontmatter.get("description")
                      if not isinstance(name, str) or not name_re.match(name):
                          raise SystemExit(f"{path}: invalid skill name {name!r}")
                      if name != path.parent.name:
                          raise SystemExit(f"{path}: frontmatter name {name!r} != dir {path.parent.name!r}")
                      if not isinstance(desc, str) or not desc.strip():
                          raise SystemExit(f"{path}: missing or empty description")
                      if not body:
                          raise SystemExit(f"{path}: empty markdown body")
                      if require_hm_file:
                          expected = f".gemini/config/skills/{name}/SKILL.md"
                          if expected not in hm_files:
                              raise SystemExit(f"{path}: {expected} not wired in Home Manager home.file")

              validate_rule_file(workspace_rules)
              validate_rule_file(global_rules, hm_target=".gemini/config/GEMINI.md")
              validate_skill_dir(workspace_dir, require_hm_file=False)
              validate_skill_dir(global_dir, require_hm_file=True)
              EOF
              touch $out
            '';

        bitron-gate-tests =
          let
            testPython = pkgs.python3.withPackages (ps: [
              ps.aioesphomeapi
              ps.aiohttp
              ps.pytest
              ps.pytest-aiohttp
              ps.pytest-asyncio
            ]);
          in
          pkgs.runCommand "check-bitron-gate-tests"
            {
              nativeBuildInputs = [
                testPython
                pkgs.ruff
              ];
            }
            ''
              ruff check ${./modules/bitron-gate}
              PYTHONPATH=${./modules/bitron-gate} pytest -q -o cache_dir=/tmp/pytest-cache ${./modules/bitron-gate/test_server.py}
              touch $out
            '';

        plasma-shortcuts =
          let
            plasmaCfg =
              self.nixosConfigurations.hsiq.config.home-manager.users.${identity.username}.programs.plasma;
            payload = builtins.toJSON {
              inherit (plasmaCfg) shortcuts;
              hotkeys = nixpkgs.lib.mapAttrs (_: v: v.key) plasmaCfg.hotkeys.commands;
              modifierOnly = plasmaCfg.configFile.kwinrc.ModifierOnlyShortcuts or { };
            };
          in
          pkgs.runCommand "check-plasma-shortcuts"
            {
              nativeBuildInputs = [ pkgs.python3 ];
            }
            ''
              python3 - ${pkgs.writeText "plasma-shortcuts.json" payload} <<'EOF'
              import json, pathlib, sys
              from collections import defaultdict

              data = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
              shortcuts = data["shortcuts"]
              hotkeys = data["hotkeys"]
              modifier_only = data["modifierOnly"]

              def normalize_combo(combo: str) -> str:
                  parts = [p.strip() for p in combo.split("+") if p.strip()]
                  if not parts:
                      return ""
                  mods = sorted(p.lower() for p in parts[:-1])
                  key = parts[-1].lower()
                  return "+".join(mods + [key])

              def to_list(val) -> list[str]:
                  if val is None:
                      return []
                  if isinstance(val, str):
                      return [val] if val.strip() else []
                  if isinstance(val, list):
                      return [v for v in val if isinstance(v, str) and v.strip()]
                  return []

              bindings = defaultdict(list)

              for component, actions in shortcuts.items():
                  for action, raw in actions.items():
                      for combo in to_list(raw):
                          norm = normalize_combo(combo)
                          if norm:
                              bindings[norm].append(f"[{component}] {action} ({combo})")

              for name, combo in hotkeys.items():
                  for c in to_list(combo):
                      norm = normalize_combo(c)
                      if norm:
                          bindings[norm].append(f"[hotkeys] {name} ({c})")

              conflicts = {k: v for k, v in bindings.items() if len(v) > 1}
              if conflicts:
                  lines = ["Conflicting Plasma shortcuts detected:"]
                  for k, owners in sorted(conflicts.items()):
                      lines.append(f"  {k}:")
                      for o in owners:
                          lines.append(f"    - {o}")
                  raise SystemExit("\n".join(lines))

              kwin = shortcuts.get("kwin", {})
              if to_list(kwin.get("Window Quick Tile Down")):
                  raise SystemExit("kwin: 'Window Quick Tile Down' is invalid; use 'Window Quick Tile Bottom'")
              if not to_list(kwin.get("Window Quick Tile Bottom")):
                  raise SystemExit("kwin: 'Window Quick Tile Bottom' must be bound")

              required_unbinds = [
                  ("KDE Keyboard Layout Switcher", "Switch to Next Keyboard Layout"),
                  ("KDE Keyboard Layout Switcher", "Switch to Last-Used Keyboard Layout"),
                  ("kwin", "Show Desktop"),
                  ("kwin", "view_actual_size"),
                  ("plasmashell", "show-on-mouse-pos"),
                  ("plasmashell", "manage activities"),
                  ("plasmashell", "activate application launcher"),
                  ("org_kde_powerdevil", "powerProfile"),
                  ("powerdevil", "powerProfile"),
              ] + [("plasmashell", f"activate task manager entry {i}") for i in range(1, 11)]

              for comp, act in required_unbinds:
                  comp_map = shortcuts.get(comp, {})
                  if act not in comp_map or to_list(comp_map[act]):
                      raise SystemExit(f"Expected [{comp}] {act!r} to be explicitly unbound")

              meta_tap = modifier_only.get("Meta")
              if isinstance(meta_tap, dict):
                  meta_tap = meta_tap.get("value")
              if meta_tap != "":
                  raise SystemExit(f"Expected kwinrc.ModifierOnlyShortcuts.Meta to be explicitly empty, got {meta_tap!r}")
              EOF
              touch $out
            '';
      }
      // inputs.deploy-rs.lib.${system}.deployChecks self.deploy;

      packages = forAllSystems (
        sys:
        let
          sysPkgs = import nixpkgs { system = sys; };
          nixvimPkg = inputs.nixvim.legacyPackages.${sys}.makeNixvimWithModule {
            module = [
              { nixpkgs.source = nixpkgs; }
              nixvimConfig
            ];
          };
          tmuxPkg =
            (import ./home-manager/tmux/config.nix {
              pkgs = sysPkgs;
              inherit (nixpkgs) lib;
            }).package;
          kittyShared = import ./home-manager/kitty/config.nix {
            pkgs = sysPkgs;
            inherit (nixpkgs) lib;
          };
          shellShared = import ./home-manager/shell/config.nix {
            pkgs = sysPkgs;
            inherit (nixpkgs) lib;
          };
          # nrg's home-manager profile owns these on macOS; shipping them here would shadow it
          devEnvShell = import ./home-manager/shell/config.nix {
            pkgs = sysPkgs;
            inherit (nixpkgs) lib;
            excludePackages = nixpkgs.lib.optionals sysPkgs.stdenv.isDarwin (
              with sysPkgs;
              [
                direnv
                dust
                fzf
                ripgrep
              ]
            );
          };
          gitShared = import ./home-manager/git/config.nix {
            pkgs = sysPkgs;
            inherit (nixpkgs) lib;
          };
          devEnvSetup = import ./home-manager/dev-env {
            pkgs = sysPkgs;
            inherit shellShared gitShared kittyShared;
          };
          devEnvPkg = sysPkgs.buildEnv {
            name = "hsiq-dev-env";
            paths = [
              nixvimPkg
              tmuxPkg
              kittyShared.package
              devEnvShell.package
              devEnvSetup
            ];
          };
        in
        {
          nixvim = nixvimPkg;
          tmux = tmuxPkg;
          kitty = kittyShared.package;
          shell = shellShared.package;
          dev-env = devEnvPkg;
        }
        // nixpkgs.lib.optionalAttrs (sys == system) {
          installer-iso = (mkHost [ ./hosts/installer ]).config.system.build.isoImage;
          vault-test = import ./tests/vault.nix { inherit pkgs inputs; };
          vault-media-test = import ./tests/vault-media.nix { inherit pkgs inputs; };
          workstation-test = import ./tests/workstation.nix { inherit pkgs inputs; };
          workstation-backup-test = import ./tests/workstation-backup.nix { inherit pkgs inputs; };
          anon-vm-test = import ./tests/anon-vm.nix { inherit pkgs inputs; };
        }
      );
    };
}
