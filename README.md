# nixsh

Declarative shell configuration and a terminal tool catalogue for NixOS and foreign
distros. One policy surface renders environment variables, PATH, aliases, per-shell
interactive init, fish universal variables, an optional guarded greeting and optional
distro base layers into fish, bash and zsh configuration. The same flake names the
shells and a catalogue of terminal tools with their package names on Arch/pacman, the
AUR and nixpkgs.

nixsh is one repository in a family of independently usable `nix*` modules, each owning
one concern of a NixOS fleet. This repository owns shells and terminal-native tools.

## What the flake exports

| Output | Value |
|---|---|
| `homeModules.nixsh`, `homeModules.default` | `modules/home.nix` — home-manager backend |
| `nixosModules.nixsh`, `nixosModules.default` | `modules/nixos.nix` — NixOS backend |
| `systemManagerModules.nixsh`, `systemManagerModules.default` | `modules/arch.nix` — foreign-distro / Arch backend |
| `lib.policy` | path to `modules/nixsh.nix` (shell policy only) |
| `lib.catalogue` | the shell catalogue from `lib/shells.nix` |
| `lib.toolsPolicy` | path to `modules/tools.nix` (tool policy only) |
| `lib.toolsCatalogue` | the tool catalogue from `lib/tools.nix` |
| `packages.<system>.crow-cli` | Crow CI CLI derivation |
| `packages.<system>.termpdf` | termpdf derivation |
| `packages.<system>.default` | `crow-cli` |
| `checks.<system>.*` | the checks listed below |
| `formatter.<system>` | `nixfmt-rfc-style` |

`<system>` is `x86_64-linux` or `aarch64-linux`.

The exported modules take `pkgs`, `config` and `lib` from the evaluation that composes
them. The flake's own `packages` and `checks` use its `nixpkgs` input; importing a
module does not add a second nixpkgs to the consumer's closure.

## Backends

The three modules import the same two policy modules, so the option surface is
identical everywhere; the differences are what each backend does with it.

| Backend | Installs shells | Installs tools | Writes nixsh rc files | Renders tool hooks | Renders underlay | Applies `loginShell` |
|---|---|---|---|---|---|---|
| `homeModules.nixsh` | no | no | yes | yes (`nixsh.tools.integrate` only) | yes | no |
| `nixosModules.nixsh` | yes (`environment.systemPackages`, `environment.shells`) | yes (`environment.systemPackages`, force-evaluated) | no | no | no (warns if declared) | yes |
| `systemManagerModules.nixsh` | no; publishes `nixsh.archPackages` | publishes distro names; installs only custom derivations with `arch = null` | no | no | no | no |

### Home-manager backend

`modules/home.nix` writes configuration only and never adds a shell or tool package to
`home.packages`.

- fish: writes `~/.config/fish/conf.d/00-nixsh-session-vars.fish` when
  `nixsh.fish.enable` is true, `~/.config/fish/conf.d/00-nixsh-underlay.fish` when the
  fish underlay renders content, and `~/.config/fish/conf.d/50-nixsh.fish` when
  `nixsh.fish.enable` is true. Within that directory fish sources them in filename
  order: session variables, underlay, then nixsh's own content.
- bash and zsh: when `programs.<shell>.enable` is true, content is appended through
  `programs.<shell>.initExtra`. When it is false, nixsh owns `~/.bashrc` / `~/.zshrc`
  and prepends a source of home-manager's generated `hm-session-vars.sh` (the store
  path, not a profile path).
- The underlay's `layer = "files"` entries are applied by two activation steps: a
  prune step before `checkLinkTargets`, and a link step after `linkGeneration`.
- `nixsh.greeting.configFile` is written under `xdg.configFile` whenever
  `configFile.path` is non-null.
- `nixsh.environment.systemdUserPath` writes
  `systemd.user.sessionVariables.PATH` as the declared directories followed by a
  literal `${PATH}` for environment.d to expand.
- An assertion rejects leftover `programs.fish.{shellInit,interactiveShellInit,shellAliases,functions}`
  content when `nixsh.fish.enable` is true and `programs.fish.enable` is false, because
  home-manager would never render that content.
- Further assertions validate each declared underlay entry: absolute `path`, the
  fields required by its `layer`, no fields belonging to the other layer, and an
  enabled shell for a `layer = "shell"` entry.

### NixOS backend

`modules/nixos.nix` installs the enabled shells into `environment.systemPackages` and
`environment.shells`. It installs selected tools into `environment.systemPackages`
after force-evaluating each resolver; a resolver that no longer evaluates is skipped
with a warning rather than failing the whole system build. Entries with neither a
nixpkgs attribute nor a package resolver are skipped and reported in a warning.
Entries carrying `nixpkgsDesktop` are wrapped with `symlinkJoin` so the declared
`.desktop` file is present.

This backend does not render `nixsh.rcFiles`, aliases, interactive init, environment
variables, fish universal variables or the underlay. It renders the greeting only: when
`nixsh.greeting.command` is non-empty and the shell is enabled, it sets that shell's
NixOS `programs.<shell>.interactiveShellInit` to the guarded invocation. For fish it
also disables `programs.fish.generateCompletions` and the documentation man cache; for
zsh it disables `programs.zsh.enableCompletion`.

`nixsh.loginShellUsers` is applied here as `users.users.<name>.shell` at priority 500
when `nixsh.loginShell` is set and the user list is non-empty. An assertion requires
the named login shell to be enabled; otherwise `/etc/passwd` would point at a binary
the system does not install.

### Arch / system-manager backend

`modules/arch.nix` installs only catalogue entries that have a `package` resolver and
`arch = null` (today, Crow). It evaluates each resolver and warns if one fails.
Everything else is published as pacman/AUR lists for the host's reconciler; the module
does not install distro packages itself.

## Options

### Shell policy (`nixsh`)

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixsh.fish.enable` | bool | `false` | Enable declarative fish configuration. |
| `nixsh.fish.interactiveInit` | lines | `""` | Literal fish run at interactive startup. |
| `nixsh.fish.aliases` | attrs of string | `{}` | fish aliases. |
| `nixsh.fish.universalVariables` | attrs of string | `{}` | fish universal (`set -U`) variables, applied idempotently at startup. |
| `nixsh.bash.enable` | bool | `false` | Enable declarative bash configuration. |
| `nixsh.bash.interactiveInit` | lines | `""` | Literal bash run at interactive startup. |
| `nixsh.bash.aliases` | attrs of string | `{}` | bash aliases. |
| `nixsh.zsh.enable` | bool | `false` | Enable declarative zsh configuration. |
| `nixsh.zsh.interactiveInit` | lines | `""` | Literal zsh run at interactive startup. |
| `nixsh.zsh.aliases` | attrs of string | `{}` | zsh aliases. |

Aliases are per-shell by design; only the environment layer is shared and translated
into each shell's syntax.

### Greeting (`nixsh.greeting`)

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixsh.greeting.command` | string | `""` | Command run once per interactive shell; the empty default renders nothing. |
| `nixsh.greeting.configFile.path` | null or string | `null` | Config file path relative to the backend's XDG config directory; `null` writes no file. |
| `nixsh.greeting.configFile.text` | string | `""` | Literal content of that file; nixsh does not parse or validate it. |
| `nixsh.greetingPresets.fastfetch` | attrs (read-only) | `{ command = "fastfetch"; configFile = { path = "fastfetch/config.jsonc"; text = <JSON module list>; }; }` | Ready-made fastfetch greeting in `greeting`'s shape. |

The greeting is wrapped in each shell's own interactive guard at render time, so
non-interactive invocations such as `ssh host 'command'` do not run it. The home-manager
backend writes `configFile` whenever `path` is set; the NixOS backend writes it under
`/etc/xdg/` only when `greeting.command` is also non-empty.

### Underlay (`nixsh.underlay`)

An underlay takes a distro-provided file or directory as a base layer and places nixsh's
own content on top. The home-manager backend validates declared entries at evaluation
time.

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixsh.underlay` | attrs of submodule | `{}` | Underlay entries, keyed by a name used in generated comments. |
| `nixsh.underlay.<name>.enable` | bool | `true` | Whether the entry applies. |
| `nixsh.underlay.<name>.path` | string (required) | — | Absolute path of the distro base on the target machine. |
| `nixsh.underlay.<name>.layer` | enum: `shell`, `files` (required) | — | How the base is applied. |
| `nixsh.underlay.<name>.package` | null or string | `null` | Pacman package that provides `path`, surfaced through `underlayPackages`. |
| `nixsh.underlay.<name>.shell` | null or enum: `fish`, `bash`, `zsh` | `null` | `layer = "shell"`: which shell sources the base; required there. |
| `nixsh.underlay.<name>.before` | lines | `""` | `layer = "shell"`: literal shell run before the base is sourced. |
| `nixsh.underlay.<name>.into` | null or string | `null` | `layer = "files"`: config directory, relative to the XDG config home; required there. |
| `nixsh.underlay.<name>.ours` | list of string | `[]` | `layer = "files"`: names nixsh declares itself and never takes from the base. |
| `nixsh.underlayPresets.cachyos` | attrs (read-only) | `fish` (`layer = "shell"`, `shell = "fish"`, path `/usr/share/cachyos-fish-config/cachyos-config.fish`, package `cachyos-fish-config`); `zsh` (`layer = "shell"`, `shell = "zsh"`, path `/usr/share/cachyos-zsh-config/cachyos-config.zsh`, package `cachyos-zsh-config`); `micro` (`layer = "files"`, `into = "micro"`, path `/etc/skel/.config/micro`, package `cachyos-micro-settings`, `ours = [ "settings.json" ]`) | Ready-made CachyOS underlay in `underlay`'s shape. |

A `layer = "shell"` base is sourced at runtime before nixsh's own content, guarded by a
shell test that the base is readable. A `layer = "files"` base has its children linked
into `into`; names in `ours`, and any occupied name the linker did not create itself,
are never replaced. Neither layer reads the base at evaluation time.

### Environment, login shell and terminal

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixsh.environment.variables` | attrs of string | `{}` | Environment variables rendered into every enabled shell. |
| `nixsh.environment.path` | list of string | `[]` | Directories prepended to PATH in every enabled shell. |
| `nixsh.environment.systemdUserPath` | bool | `false` | Also give `environment.path` to the systemd user manager (home backend only). |
| `nixsh.loginShell` | null or enum: `fish`, `bash`, `zsh` | `null` | Declares the login shell; `null` leaves it alone. |
| `nixsh.loginShellUsers` | list of string | `[]` | Users whose login shell is set to `loginShell` (NixOS backend only). |
| `nixsh.terminal` | null or string | `null` | Terminal emulator executable name, rendered as `$TERMINAL`. |

### Computed shell values

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixsh.archPackages` | list of string (read-only) | computed | Enabled shells as pacman package names. |
| `nixsh.rcFiles` | attrs of string (read-only) | computed | Generated rc content keyed by home-relative path. |
| `nixsh.greetingInvocations` | attrs of string (read-only) | computed | Greeting command wrapped in each shell's interactive guard. |
| `nixsh.underlaySources` | attrs of string (read-only) | computed | `layer = "shell"` entries rendered per shell. |
| `nixsh.underlayFiles` | list of attrs (read-only, internal) | computed | Resolved `layer = "files"` entries. |
| `nixsh.underlayPackages` | list of string (read-only) | computed | Pacman names of declared underlay packages. |

### Tool catalogue (`nixsh.tools`)

Each group is a list of catalogue keys; the type is a list restricted to that group's
keys, and the default is `[]`.

| Option | Available keys | Purpose |
|---|---|---|
| `nixsh.tools.core` | `bat`, `eza`, `tree`, `fd`, `ripgrep`, `repgrep`, `fzf`, `delta`, `dust`, `duf`, `hexyl`, `file`, `tokei`, `cloc`, `tealdeer`, `bc`, `pigz` | Everyday search, list and view tools. |
| `nixsh.tools.integrate` | `starship`, `atuin`, `direnv`, `zoxide` | Tools that need an rc hook. |
| `nixsh.tools.nav` | `yazi`, `broot`, `superfile`, `ncdu` | File and navigation TUIs. |
| `nixsh.tools.edit` | `helix`, `neovim`, `nano`, `nano-syntax-highlighting`, `emacs-nox`, `micro`, `zellij`, `tmux` | Editors and multiplexers. |
| `nixsh.tools.git` | `git`, `lazygit`, `gitui`, `github-cli`, `git-lfs`, `git-filter-repo`, `git-crypt`, `transcrypt`, `gh-dash` | Git tools and TUIs. |
| `nixsh.tools.system` | `btop`, `bottom`, `s-tui`, `isd`, `lazydocker`, `lsof`, `hwinfo`, `wev` | System and process monitors. |
| `nixsh.tools.network` | `bind`, `bandwhich`, `ethtool`, `trippy`, `gping`, `inetutils`, `nmap`, `tcpdump`, `termscp`, `curl`, `wget`, `rsync` | Network diagnostics and transfer tools. |
| `nixsh.tools.data` | `jq`, `yq`, `jless`, `visidata` | JSON/YAML/CSV tools. |
| `nixsh.tools.media` | `ffmpeg`, `mpv`, `yt-dlp`, `chafa`, `timg`, `tdf`, `pdf-cli`, `termpdf`, `cmus`, `exiftool`, `mediainfo`, `imagemagick` | Terminal-native media tools. |
| `nixsh.tools.archive` | `p7zip`, `unzip`, `zip`, `unar`, `cabextract` | Archive extraction and packing. |
| `nixsh.tools.integrity` | `mp3val`, `flac`, `shntool`, `hashdeep`, `rhash`, `par2cmdline` | Content-integrity tools. |
| `nixsh.tools.comms` | `aerc`, `gomuks`, `newsboat` | Terminal communication clients. |
| `nixsh.tools.record` | `vhs`, `asciinema` | Terminal session recording. |
| `nixsh.tools.misc` | `crow`, `navi`, `serpl`, `glow`, `slumber`, `gum`, `bash-completion`, `man-db`, `man-pages` | Everything else. |

Other tool-catalogue options:

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixsh.tools.lean` | bool | `false` | Let the NixOS backend use an entry's `nixpkgsOverride` where one exists instead of the plain nixpkgs attribute. |
| `nixsh.tools.selected` | list of attrs (read-only, internal) | computed | Resolved catalogue entries for all selected keys. |
| `nixsh.tools.archPackages` | list of string (read-only) | computed | Selected official-repo pacman names. |
| `nixsh.tools.aurPackages` | list of string (read-only) | computed | Selected AUR names, kept out of the pacman transaction. |
| `nixsh.tools.nixosPackages` | list of string (read-only) | computed | Selected nixpkgs attribute names as declared intent. |
| `nixsh.tools.unavailableOnNixos` | list of string (read-only) | computed | Selected entries with no nixpkgs attribute and no custom resolver. |
| `nixsh.tools.shellHooks` | attrs of lines (read-only) | computed | Rendered hooks for selected `integrate` tools, keyed per shell. |

`nixsh.tools.lean` affects only the NixOS backend's package resolution. The Arch backend
never reads `nixpkgsOverride`; the home-manager backend installs no tool packages.

## Usage

NixOS:

```nix
{
  imports = [ inputs.nixsh.nixosModules.default ];

  nixsh.fish.enable = true;
  nixsh.environment.variables.EDITOR = "hx";
  nixsh.environment.path = [ "/opt/example/bin" ];
  nixsh.tools.core = [ "ripgrep" "fzf" "eza" ];
  nixsh.tools.integrate = [ "starship" "direnv" ];

  nixsh.loginShell = "fish";
  nixsh.loginShellUsers = [ "alice" ];
}
```

home-manager:

```nix
{
  imports = [ inputs.nixsh.homeModules.default ];

  nixsh.zsh.enable = true;
  nixsh.environment.variables.EDITOR = "hx";
  nixsh.tools.edit = [ "helix" "tmux" ];
  nixsh.tools.integrate = [ "zoxide" ];
  nixsh.greeting = config.nixsh.greetingPresets.fastfetch;
}
```

Foreign distro with a system-manager reconciler such as nixarch:

```nix
{
  imports = [ inputs.nixsh.systemManagerModules.default ];

  nixarch.packages.pacman =
    config.nixsh.archPackages
    ++ config.nixsh.tools.archPackages
    ++ config.nixsh.underlayPackages;
  nixarch.packages.aur = config.nixsh.tools.aurPackages;
}
```

Using the CachyOS underlay preset with one per-host refinement:

```nix
{
  imports = [ inputs.nixsh.homeModules.default ];

  nixsh.fish.enable = true;
  nixsh.underlay = lib.mkMerge [
    config.nixsh.underlayPresets.cachyos
    { fish.before = "set -gx NIXSH_UNDERLAY 1"; }
  ];
}
```

## Integration with the nix* family

- Flake inputs: `nixpkgs` (`nixpkgs-unstable`) only. nixsh takes no other family
  repository as a flake input.
- No sibling `nix*` repository was found listing nixsh as a flake input at the time of
  this survey. There is no flake input edge in either direction.
- Integration is by exported module and by computed values. `systemManagerModules`
  publishes `nixsh.archPackages`, `nixsh.tools.archPackages`, `nixsh.tools.aurPackages`
  and `nixsh.underlayPackages` for a host reconciler to assign; the `lib.*Policy` and
  `lib.*Catalogue` outputs expose the same policy and data to consumers that want to
  wire them themselves.

## Checks and tests

`checks.<system>` contains seven outputs:

| Check | Kind | What it verifies |
|---|---|---|
| `tools-eval` | evaluation | Evaluates `modules/tools.nix` with `lib.evalModules`: group selection, the pacman/AUR split, nixpkgs names, `shellHooks` rendering, the `lean` default and its non-effect on selection, `unavailableOnNixos`, and the 95-entry full-selection fixture. |
| `underlay-eval` | evaluation | Evaluates `modules/nixsh.nix`: per-shell rendering, the runtime readability guard, path escaping, the files layer's resolution, preset merging with per-host refinements, and `underlayPackages`. |
| `systemd-user-path-eval` | evaluation | Evaluates `modules/nixsh.nix` plus `modules/home.nix` with home-manager option stubs: the literal `${PATH}` suffix, prepend order, and that the option writes nothing when off or when the path list is empty. |
| `desktop-entry` | build | Evaluates a real NixOS system with `neovim`, `zellij` and `helix` selected, then reads the installed `.desktop` files: neovim's corrected entry, zellij's added entry, and helix left untouched. |
| `crow-cli` | build | Runs the Crow CLI with a fixture workflow and checks its version and `lint --strict` result. |
| `crow-cli-backends` | evaluation | Evaluates the Arch and NixOS backends with Crow selected and asserts that each installs the custom `crow-cli` derivation, with no pacman/AUR name. |
| `termpdf` | build | The `packages.<system>.termpdf` derivation; building it runs its `installCheck` for the three installed binaries. |

The evaluation checks return `pkgs.emptyFile` on success and throw with the failed
assertion names on failure.

Run the flake checks with:

```console
$ nix flake check
```

The experiments under `experiments/` are run by hand and are not part of
`nix flake check`:

- `render-smoke-test.nix` renders all three shells from one declaration and checks the
  shared environment layer in each shell's syntax.
- `validate-nixpkgs-names.nix` force-evaluates every non-null nixpkgs attribute in
  `lib/tools.nix` against a package set.
- `verify-package-names.sh` reproduces the full Arch/AUR/nixpkgs verification against
  the catalogue.
- `underlay-ours-wins.sh` runs a real fish and zsh in isolated homes to check that a
  base sourced first loses name collisions to nixsh's later content.
- `underlay-files-merge.sh` exercises the files-layer activation logic and drives micro
  through a pty.
- `session-vars-render.nix` evaluates `modules/home.nix` against a real home-manager
  and checks whether the session variables reach each shell.

CI is defined in `.ci/ccid.toml` and `.ci/jobs.json`. Forgejo runs
`.ci/run-cached.sh` through the pinned ccid runner: the `verify` job selects the
`native` and `list` checks on pushes to the default branch, on pull requests and on
manual dispatch, and the `heavy` job selects `all-systems` on manual dispatch only.

## Repository layout

| Path | Purpose |
|---|---|
| `flake.nix` | Flake outputs: modules, libraries, packages, checks and formatter. |
| `lib/shells.nix` | The shell catalogue: fish, bash and zsh with per-shell export and PATH syntax and rc paths. |
| `lib/tools.nix` | The tool catalogue: one entry per selectable tool with Arch, AUR and nixpkgs names, optional overrides and desktop entries. |
| `modules/nixsh.nix` | Shell policy: per-shell config, greeting, underlay, environment, login shell and terminal declarations. |
| `modules/tools.nix` | Tool policy: selection groups, resolved package lists and shell hooks. |
| `modules/home.nix` | home-manager backend. |
| `modules/nixos.nix` | NixOS backend. |
| `modules/arch.nix` | Foreign-distro / system-manager backend. |
| `packages/crow-cli.nix` | Crow CI CLI derivation. |
| `packages/termpdf.nix` | termpdf derivation. |
| `checks/` | The seven `checks.<system>` outputs. |
| `experiments/` | Manually run rendering and verification scripts described above. |
| `studies/` | Write-ups of findings that changed the catalogue or the underlay. |
| `site/`, `wrangler.toml` | Static project site served as Cloudflare Worker assets. |
| `.ci/`, `.forgejo/workflows/` | CI job selection and Forgejo workflow adapters. |
| `LICENSE-MIT`, `LICENSE-APACHE` | Licence texts. |

## Adoption

Existing rc files may already be owned by a vendor package or by hand editing. Back up
before the first activation. When nixsh owns `~/.bashrc` or `~/.zshrc`, it replaces the
file; when `programs.<shell>.enable` is true, it appends through `initExtra` instead.

For a `layer = "files"` underlay, the linker never replaces an occupied name it did not
create. On an account created before the distro package was installed, a stale
`/etc/skel` copy can therefore occupy the destination and prevent the link on the first
switch. Inspect the destination, remove the unedited distro copy if that is what it is,
and the next switch links it.

## Licence

Outbound licence is `MIT OR Apache-2.0`. See `LICENSE-MIT` and `LICENSE-APACHE`; every source file carries `SPDX-License-Identifier: MIT OR Apache-2.0`.
