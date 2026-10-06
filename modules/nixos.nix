# SPDX-License-Identifier: MIT OR Apache-2.0
# NixOS backend — here the system IS nix, so installing the shells is correct rather than a
# duplication. environment.systemPackages puts them in /run/current-system/sw/bin, which is the
# system path on this platform; /etc/shells picks them up the usual way.
#
# greeting: the one piece of shell CONFIG this backend renders at all. Every other shell option
# (interactiveInit/aliases/environment/universalVariables -- everything else `nixsh.rcFiles`
# carries) stays unrendered here on purpose: this backend has never turned on NixOS's own
# `programs.<shell>.enable` for the shells it installs, so `programs.<shell>.interactiveShellInit`
# (which IS how NixOS's own fish/zsh modules would consume that content -- verified against
# nixpkgs' `nixos/modules/programs/fish.nix`/`zsh/zsh.nix`, both `config = lib.mkIf cfg.enable
# { ... }` gated, the identical shape as home-manager's own module this repo already routes
# around) has stayed a wider, pre-existing gap this pass does not close. The greeting alone needs
# JUST ENOUGH of that machinery -- one guarded line, not a whole rc file -- to satisfy a real,
# named requirement (a NixOS host must show the same unmistakable-hostname greeting the Arch
# hosts do, since "which box am I on" does not care which config backend rendered the answer), so
# it is turned on here, narrowly, gated on `cfg.greeting.command != ""` itself rather than on
# `cfg.<shell>.enable` alone -- a host that merely wants the shell BINARIES (nixsh's original,
# unconditional NixOS behaviour, still true for every mkHost/mkNixnas consumer that has not
# opted into a greeting) sees no change at all. The tool catalogue below (`nixsh.tools.*`) is the
# identical narrow stance applied to a second surface: it installs the selected tools' BINARIES,
# nothing about their shell hooks or config files -- see modules/tools.nix's own `shellHooks`
# option doc for why that half stays home-manager's job on every backend, this one included.
#
# THE GREETING'S OWN BINARY IS NOT THIS BACKEND'S JOB, unlike the shells' binaries above: `nixsh`
# has no opinion on what `greeting.command` names (see modules/nixsh.nix's own header on that
# option), so there is no `catalogue`-style package-name table to install FROM here -- a consumer
# who sets `nixsh.greeting.command = "fastfetch";` on this backend still has to add
# `pkgs.fastfetch` to their own `environment.systemPackages`, exactly as they already do for
# `nixsh.terminal` (a declaration, not an installer -- same stance, stated there in full).
#
# TOOLS force-evaluate every nixpkgs attribute rather than trusting `hasAttrByPath` alone -- the
# exact fix nixmedia's own modules/nixos.nix backend carries, forced by the same class of bug:
# `hasAttrByPath` only proves the ATTRIBUTE exists, not that it is a usable package. nixpkgs
# converts a renamed package to `<oldName> = throw "renamed to ...";`, which keeps the key present
# and only breaks when the value is actually forced -- exactly what building
# `environment.systemPackages` does. `tryEval` turns that from a hard failure of the WHOLE system
# evaluation into a skip + a warning: lib/tools.nix is a data table, edited far less carefully
# than code, and a single stale mapping in it should not be able to take a host down.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.nixsh;
  catalogue = import ../lib/shells.nix { };
  enabled = lib.filter (s: cfg.${s}.enable) (lib.attrNames catalogue);
  greetingOn = cfg.greeting.command != "";

  # Filter `tools.selected` directly -- NOT `tools.nixosPackages` or `tools.archPackages` -- for
  # the same reason nixmedia's own nixos.nix backend does: neither of those two lists is the
  # platform-neutral "what did this host actually ask for" (archPackages is deliberately Arch's
  # own pacman/AUR split, e.g. timg is withheld from it because it needs an AUR helper on Arch;
  # that distinction means nothing on NixOS, which has no AUR at all).
  #
  # `resolveTool` handles the two function-valued catalogue fields documented in lib/tools.nix.
  # A custom `package` is the Nix-side implementation of an entry whose `nixpkgs` is null; Arch
  # may still name its own distro package for the same entry (termpdf), which this backend never
  # reads. `nixpkgsOverride` is the opt-in lean alternative to an ordinary mapped package. An entry that
  # carries the latter installs THAT derivation instead of the
  # bare `pkgs.<nixpkgs>` lookup -- visidata, today, trimmed of nixpkgs' own 37 propagated optional
  # inputs (see that entry's own note) -- but ONLY when this host has opted in via `nixsh.tools.lean
  # = true;` (see that option's own doc in modules/tools.nix). Default is `lean = false`, so by
  # default this is exactly the original plain lookup for every entry, visidata included: a host
  # that sets nothing keeps the full build it has always had. A host with `lean = false` never even
  # reaches `t ? nixpkgsOverride` -- the `&&` short-circuits -- so an entry can carry the field
  # without it doing anything until the host asks for it.
  resolveTool =
    t:
    if t ? package then
      t.package pkgs
    else if cfg.tools.lean && (t ? nixpkgsOverride) then
      t.nixpkgsOverride pkgs
    else
      lib.getAttrFromPath (lib.splitString "." t.nixpkgs) pkgs;

  toolLabel =
    t:
    if t.nixpkgs != null then
      t.nixpkgs
    else if t.arch != null then
      t.arch
    else
      "custom package";

  # `nixpkgsDesktop`: give the tool the menu entry it is supposed to have on this plane -- see
  # lib/tools.nix's own header for the two defects this exists for (nixpkgs shipping none where
  # Arch ships one, and nixpkgs shipping one that names the wrapper instead of the program).
  #
  # symlinkJoin, NOT overrideAttrs, and the difference is the whole reason this is affordable.
  # `overrideAttrs` to append a `postInstall` invalidates the derivation and rebuilds the package
  # FROM SOURCE -- for neovim, on a host that was only ever going to substitute a binary. A join
  # is a tree of symlinks built in a second: the one entry gets replaced with a real file and
  # every other path still points into the original store output, cache intact.
  #
  # `meta` is carried across explicitly. symlinkJoin does not inherit it, and dropping it would
  # take `meta.mainProgram` with it -- which other modules in this family read to find a package's
  # binary, so losing it breaks consumers a long way from here for no visible reason.
  withDesktop =
    t: pkg:
    if !(t ? nixpkgsDesktop) then
      pkg
    else
      let
        d = t.nixpkgsDesktop;
        text = lib.concatStringsSep "\n" (
          [ "[Desktop Entry]" ] ++ lib.mapAttrsToList (k: v: "${k}=${v}") d.entry
        );
        file = pkgs.writeText d.file "${text}\n";
      in
      pkgs.symlinkJoin {
        name = "${lib.getName pkg}-${lib.getVersion pkg}-desktop";
        paths = [ pkg ];
        # `rm -f` first: when the package already ships the entry, $out holds a SYMLINK to the
        # original file, and writing through it would attempt to modify a read-only store path.
        # When it ships none, this is a no-op and the directory may not exist yet.
        postBuild = ''
          mkdir -p $out/share/applications
          rm -f $out/share/applications/${d.file}
          cp ${file} $out/share/applications/${d.file}
        '';
        inherit (pkg) meta;
      };

  toolsNamed = lib.filter (t: t.nixpkgs != null || t ? package) cfg.tools.selected;
  toolsEvaluated = map (t: {
    inherit t;
    try = builtins.tryEval (builtins.seq (resolveTool t) true);
  }) toolsNamed;
  toolsInstallable = map (r: r.t) (lib.filter (r: r.try.success) toolsEvaluated);
  toolsStaleMappings = map (
    r:
    "nixsh: package resolver \"${toolLabel r.t}\" no longer resolves -- inspect lib/tools.nix and its package source"
  ) (lib.filter (r: !r.try.success) toolsEvaluated);
in
{
  imports = [
    ./nixsh.nix
    ./tools.nix
  ];
  config = lib.mkMerge [
    {
      environment.systemPackages =
        (map (s: pkgs.${catalogue.${s}.nixpkgs}) enabled)
        ++ (lib.unique (map (t: withDesktop t (resolveTool t)) toolsInstallable));
      environment.shells = map (s: pkgs.${catalogue.${s}.nixpkgs}) enabled;

      warnings =
        lib.optional (cfg.tools.unavailableOnNixos != [ ])
          "nixsh: not installed on NixOS via this catalogue: ${lib.concatStringsSep ", " cfg.tools.unavailableOnNixos} (nixpkgs = null in lib/tools.nix -- either no nixpkgs equivalent exists, or the entry deliberately excludes one; see that entry's own note)"
        ++ toolsStaleMappings
        # A WARNING, not an assertion, and the difference is a real case rather than caution:
        # `nixsh.underlay` is a home-manager-backend feature (see its own option doc), but a mixed
        # fleet's SHARED config file is a perfectly reasonable place to declare one, and such a
        # file gets composed on every plane including this one. Failing the build there would
        # punish a correct declaration for being read by a backend that has nothing to do. What is
        # NOT acceptable is silence -- an option that looks live in the source and renders nothing
        # is exactly the class of bug this repo's other assertions exist for -- so it says so.
        ++
          lib.optional (cfg.underlay != { })
            "nixsh: nixsh.underlay is declared (${lib.concatStringsSep ", " (lib.attrNames cfg.underlay)}) but this is the NixOS backend, which does not render it. The underlay is written by the home-manager backend (modules/home.nix), which owns shell rc files and paths under a real $HOME; on NixOS the distro IS nix, so there is no vendor base layer for it to sit under. Declare it in a home-manager tree, or drop it here.";
    }

    # `/etc/xdg/<path>`, mirroring `~/.config/<path>` on the home-manager backend -- see
    # `greeting.configFile.path`'s own option doc in modules/nixsh.nix for why the identical
    # relative path is what makes the two backends interchangeable from a consumer's point of
    # view. Generic: this backend does not know or care whether the file is fastfetch's, or
    # what format it is in.
    (lib.mkIf (greetingOn && cfg.greeting.configFile.path != null) {
      environment.etc."xdg/${cfg.greeting.configFile.path}".text = cfg.greeting.configFile.text;
    })

    (lib.mkIf (greetingOn && cfg.fish.enable) {
      # Only `programs.fish.enable` this backend has ever set -- narrowly, for the greeting's own
      # sake, not a general "NixOS now owns fish config" switch. See this file's own header.
      programs.fish.enable = true;
      programs.fish.interactiveShellInit = cfg.greetingInvocations.fish;

      # generateCompletions defaults to true on `programs.fish.enable`, which is NOT narrow at
      # all: it walks `environment.systemPackages` and builds a completions derivation PER
      # PACKAGE. Measured live wiring this into a real host with a large ops toolchain (~100
      # packages): every one of them gained its own "_fish" completions build, plus `man` (1.9 MiB)
      # and man-db caching pulled in as a further side effect of THAT (fish.nix's own
      # `documentation.man.cache.enable = mkDefault true`) -- tens of new derivations and several
      # MiB of closure for a feature nobody asked for, on a backend whose own header promises
      # "narrowly, for the greeting's own sake". Off, so that promise is actually true rather than
      # merely stated.
      programs.fish.generateCompletions = false;
      documentation.man.cache.enable = false;
      documentation.man.cache.generateAtRuntime = false;
    })

    (lib.mkIf (greetingOn && cfg.zsh.enable) {
      programs.zsh.enable = true;
      programs.zsh.interactiveShellInit = cfg.greetingInvocations.zsh;

      # Same reasoning as `programs.fish.generateCompletions` above, smaller blast radius but the
      # identical class of unrequested default: `enableCompletion` (zsh's own name for it)
      # defaults true and pulls `nix-zsh-completions` into the closure as a side effect nothing
      # about the greeting needed.
      programs.zsh.enableCompletion = false;
    })

    (lib.mkIf (greetingOn && cfg.bash.enable) {
      # No `programs.bash.enable = true` needed -- NixOS defaults it to true already (unlike fish
      # and zsh above), and this backend has no reason to touch that default either way.
      programs.bash.interactiveShellInit = cfg.greetingInvocations.bash;
    })

    # ── The one backend that can APPLY `loginShell` ──────────────────────────────────────────
    # On NixOS a login shell is ordinary declarative config rather than the `chsh` against live
    # /etc/passwd that `loginShellUsers`' own doc rules out elsewhere: the same activation that
    # puts the shell in `environment.systemPackages` and `environment.shells` (both above, always)
    # writes /etc/passwd, and a rollback puts it back. So the objection that kept this option inert
    # -- "system state this module has no business rewriting from under a running session" -- is
    # true of every other backend and simply not true of this one.
    #
    # PRIORITY 500, which is neither `mkDefault` nor a plain definition, and both alternatives are
    # wrong here. NixOS's own users-groups.nix already defines every user's `shell` at mkDefault
    # (1000) from `users.defaultUserShell`, so a second mkDefault collides -- "defined multiple
    # times while it's expected to be unique", which is what a first attempt at this actually hit.
    # A plain definition (100) would win, but would then also outrank a HOST that pins one user's
    # shell for its own reason, forcing it to mkForce out of the way. 500 sits between the two:
    # it beats the platform default, and a host that states a shell directly still beats it.
    #
    # `users.defaultUserShell` is deliberately NOT touched: it would move every unlisted account on
    # the box, including ones no consumer of this module knows about, which is exactly the surprise
    # the empty `loginShellUsers` default exists to prevent.
    (lib.mkIf (cfg.loginShell != null && cfg.loginShellUsers != [ ]) {
      assertions = [
        {
          assertion = cfg.${cfg.loginShell}.enable;
          message = "nixsh.loginShellUsers is set (${lib.concatStringsSep ", " cfg.loginShellUsers}) with nixsh.loginShell = \"${cfg.loginShell}\", but nixsh.${cfg.loginShell}.enable is false. This backend installs only the shells it enables, so /etc/passwd would point at a binary the system never puts on disk and every listed user would lose ssh AND physical-console login -- the exact lockout knowledge/hosts/server/systemd-ordering-cycle-lockout.md records. Set nixsh.${cfg.loginShell}.enable = true, or clear nixsh.loginShellUsers.";
        }
      ];

      users.users = lib.genAttrs cfg.loginShellUsers (_: {
        shell = lib.mkOverride 500 pkgs.${catalogue.${cfg.loginShell}.nixpkgs};
      });
    })
  ];
}
