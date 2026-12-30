### Dotfiles

Personal dotfiles, symlinked into place by [dotter](https://github.com/SuperCuber/dotter).

## Fresh machine setup

One-time pre-reqs (manual):

1. Install Homebrew
2. Set up GitHub SSH
3. Install/update Xcode CLI tools: `xcode-select --install`
4. Install dotter: `brew install dotter`

Then clone this repo, pick this machine's profile once, and deploy:

```sh
echo 'packages = ["work"]' > .dotter/local.toml   # or ["personal"]
dotter deploy -v
```

`.dotter/local.toml` is untracked and selects exactly one profile.

That's it — you do **not** need a separate `brew install` step. `dotter deploy`
symlinks every config and runs the hooks automatically:

- **pre_deploy** — copies app-rewritten files (Claude / Gemini / Zed settings, nvim
  lockfile) back into the repo and removes them so the symlinks win on redeploy.
  Any other pre-existing file at a managed path (e.g. a work-script `~/.gitconfig`)
  is moved to `<file>.pre-dotter.bak`; an existing standalone `~/.gitconfig` is
  first copied to `~/.gitconfig.local`, which the repo `.gitconfig` includes last,
  so machine-specific values (work email) keep applying.
- **post_deploy** — mirrors skills into `~/.agents`, wires `~/.zshrc.local` into
  `~/.zshrc` once that file exists, runs `brew bundle` (installs everything
  in `Brewfile`), moves any `~/.local/bin` or `~/.bun/bin` executables
  shadowed by Homebrew aside to `~/.local/state/dotfiles/shadowed-bins/`, and
  runs `mise install` (installs global runtimes from `mise/config.toml`). A
  failed `brew bundle` or `mise install` fails the deploy.

`pre_deploy` needs `jq` to merge JSON (macOS 15+ ships it).

## Profiles (work / personal)

Everything outside `profiles/` is shared. `profiles/<name>/` holds what only that
machine gets, and `.dotter/global.toml` maps it under `[work.files]` /
`[personal.files]`:

- `profiles/work/skills/` — work-only Claude skills (Linear).
- `profiles/work/9to5rc` — work shell config.
- `claude/CLAUDE.md`, `.gemini/GEMINI.md`, and the two `AGENTS.md` files are templates: the handoffs
  section renders only for the work profile. They deploy as copies, so edit the
  repo file, not `~/.claude/CLAUDE.md`.
- Machine-specific git values (e.g. the work email) live in the untracked
  `~/.gitconfig.local` on every machine.

**Claude settings** are generated, not symlinked: `claude/settings.base.json`
(shared) deep-merged with `profiles/<name>/claude/settings.json` (overlay).
`profiles/<name>/claude/owns.json` lists the settings paths that profile owns.
On each deploy, `scripts/claude-settings.sh split` routes edits made to the live
`~/.claude/settings.json` back: a path the active profile owns goes to its overlay,
a path another profile owns is dropped, and anything else goes to the shared base.
New keys default to shared, and the deploy prints them. If one is profile-specific,
add its path to `owns.json` and move it into the overlay.

To add a profile, create `profiles/<name>/claude/{owns.json,settings.json}` and a
`[<name>]` section in `global.toml`, and add it to `PROFILES` in `scripts/test-deploy.sh`.

`profiles/work/` is gitignored, so work-only config never reaches this public repo.
Back it up separately, for example by running `git init` inside it and pushing to a
private repo. On a new work machine, clone that backup to `profiles/work/` before the
first deploy; without it, `scripts/active-profile.sh` reports that no profile was found.
A personal machine does not need it, and `scripts/test-deploy.sh` skips profiles whose
directory is absent.

## Machine-specific, not in this repo

- `/usr/local/bin/aicodemetricsd` (work tool): the Claude hooks in
  `.claude/settings.json` call it and report an error per hook until it exists.
- Keychain item `pioneerworks-ai-gateway`: read by `apiKeyHelper` to authenticate Claude.
- `docker compose` (used by the `docker-compose` alias) needs the plugin dir
  from `brew info docker-compose` added to `~/.docker/config.json`.

## Rex on macOS

[Download Rex](https://www.superlogical.com/rex/download) separately and drag it to
`/Applications`. Dotter links `rex/init.lua` to `~/.config/rex/init.lua` for both
profiles. Run zsh directly in Rex, not inside tmux: Rex owns the splits and tabs.
It puts `rex` on PATH inside its terminals. To use it from other terminals too:

```sh
mkdir -p ~/.local/bin
ln -s '/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex' ~/.local/bin/rex
```

Press **Ctrl-A**, release, then **Shift-A** once to apply vertical tabs, Hack Nerd
Font Mono 12, a blinking block cursor and Option as Alt. These preferences live in
Rex.app. After editing the Lua file, run `rex config check && rex config reload`.

| After Ctrl-A | Action |
| --- | --- |
| `c`, `n`, `1`–`9`, backtick | New, next, numbered or first tab |
| `t h` / `t l` | Previous / next tab |
| `Ctrl-A` / `Ctrl-Z` | Toggle the last two tabs in this session |
| `,` / `$` | Rename tab / rename session |
| `\|` / `-` | Split right / down |
| `h j k l` / `H J K L` | Focus / resize by 10% of the split, not 10 cells |
| `z`, Up, Down | Toggle zoom |
| `[` / `e` | Vi copy mode / backward search (type `Error` manually) |
| `Ctrl-C` / `Ctrl-V` | Copy the selection / paste from the Mac clipboard |
| `p` | Native command palette |
| `o` | Rexessions fuzzy session picker with previews |
| `s` | Built-in session switcher |
| `r`, `?` | Reload config, shortcut hints |
| `a` / `Ctrl-L` | Send Ctrl-A / Ctrl-L to the shell |

Without the prefix, Ctrl-H/J/K/L move between panes and Ctrl-\\ goes back to
the last pane in the tab. Vim and Neovim receive these keys directly. In copy
mode use `v` to select, **Ctrl-V** for a rectangle (`V` selects lines), and `y`
to copy. Rex manages scrollback by size (about 64 MiB) and uses its own tab UI
instead of the tmux status bar. Warp and tmux remain available independently.

### Optional session picker

Install [Rexessions](https://github.com/omerxx/rexessions) separately on each Mac
(`fzf` and `jq` are in the Brewfile). Without it, Ctrl-A then `o` opens the built-in
switcher, just like Ctrl-A then `s`.

```sh
git clone https://github.com/omerxx/rexessions.git ~/.local/share/rexessions
git -C ~/.local/share/rexessions checkout --detach 204500b4af38b8087c0c66fd1a519c90cbd9a4a8
rex config check && rex config reload
```

Rexessions lists local sessions only. Type to filter, Ctrl-P/N to move, Ctrl-/ to
toggle the preview, Ctrl-U/D to scroll it, Escape to cancel, Enter to switch.
Switching with Enter requires **Remote Control** in Rex Settings, which permits
other CLI-driven app actions too. The built-in switcher doesn't need it.

## Testing a deploy

`scripts/test-deploy.sh` runs the whole flow for each profile against a throwaway `HOME` and a
copy of the repo, with `brew` stubbed, and checks the result. Run it before pushing.

## Verifying a new machine with an agent

After the first `dotter deploy`, open Claude Code in this repo and paste this prompt.
It checks that the behaviors above hold on the real machine. The agent should report
what failed and why, and should not fix anything without asking.

```text
Verify this dotfiles setup on this machine. Read README.md first. Do not edit the
repo or my home directory; report results as a pass/fail list.

1. Profile: .dotter/local.toml exists, is untracked, and selects exactly one profile
   (`scripts/active-profile.sh`). Tell me which profile.
2. Run `scripts/test-deploy.sh`. It is sandboxed and safe. Every check must pass.
3. Links: every target from `scripts/mappings.sh .dotter/global.toml <profile>` exists.
   Non-template targets are symlinks into this repo (directories hold one symlink per
   repo file); template targets (CLAUDE.md, GEMINI.md, the two AGENTS.md) are regular files.
   List anything dangling or still a plain file at a managed path.
4. Isolation: on `personal`, nothing work-only is deployed (no ~/.9to5rc, no
   pr-it or update-pr-* skills, and no `homebase`,
   `aicodemetricsd`, `apiKeyHelper` or `ai-gateway` in ~/.claude/settings.json or
   ~/.claude/CLAUDE.md). On `work`, those are all present.
5. Claude settings: ~/.claude/settings.json is a regular file equal to
   `jq -S -s '.[0]*.[1]'` of claude/settings.base.json and the profile overlay,
   apart from keys Claude Code added since the last deploy. Show me that diff.
6. Capture: `git status` and `git diff` show nothing unexpected. Run
   `scripts/claude-settings.sh split <profile>` in a sandbox copy (not live) to show
   where any extra live keys would be routed, and list the ones that would land in
   the shared base so I can decide if they belong in the profile's owns.json.
7. Brew: `brew bundle check --file=~/Brewfile` and list anything missing.
8. Shell: `zsh -n ~/.zshrc ~/.zshrc.local`, and ~/.zshrc sources ~/.zshrc.local.
9. Git: `git config --get user.email` returns the expected address for this machine,
   and ~/.gitconfig.local exists if this is the work machine.
10. Known manual items from "Machine-specific, not in this repo" (aicodemetricsd,
    Keychain item, docker compose plugin): report which are present.
```

## Shell (`~/.zshrc`)

`~/.zshrc` is intentionally **not** managed by dotter — the work setup script
owns it and can regenerate it freely. Personal zsh config lives in
`~/.zshrc.local`. `post_deploy` appends a loader line to `~/.zshrc` when it
exists. If you run `dotter deploy` before the work script has created
`~/.zshrc`, just re-run `dotter deploy` afterward to wire it in.
