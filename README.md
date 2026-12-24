### Dotfiles

Personal dotfiles, symlinked into place by [dotter](https://github.com/SuperCuber/dotter).

## Fresh machine setup

One-time pre-reqs (manual):

1. Install Homebrew
2. Set up GitHub SSH
3. Install/update Xcode CLI tools: `xcode-select --install`
4. Install dotter: `brew install dotter`

Then clone this repo and deploy:

```sh
dotter deploy -v
```

That's it — you do **not** need a separate `brew install` step. `dotter deploy`
symlinks every config and runs the hooks automatically:

- **pre_deploy** — copies app-rewritten files (Claude / Zed settings, nvim
  lockfile) back into the repo and removes them so the symlinks win on redeploy.
  Any other pre-existing file at a managed path (e.g. a work-script `~/.gitconfig`)
  is moved to `<file>.pre-dotter.bak`; an existing standalone `~/.gitconfig` is
  first copied to `~/.gitconfig.local`, which the repo `.gitconfig` includes last,
  so machine-specific values (work email) keep applying.
- **post_deploy** — mirrors skills into `~/.agents`, wires `~/.zshrc.local` into
  `~/.zshrc` once that file exists, then runs `brew bundle` (installs everything
  in `Brewfile`). A failed `brew bundle` fails the deploy.

`pre_deploy` needs `jq` to merge JSON (macOS 15+ ships it).

## Machine-specific, not in this repo

- The Claude CLI (installs to `~/.local/bin`) and the `codex` CLI, which the
  enabled `codex@openai-codex` plugin needs. Neither is installed by this repo.

- `/usr/local/bin/aicodemetricsd` (work tool): the Claude hooks in
  `.claude/settings.json` call it and report an error per hook until it exists.
- Keychain item `pioneerworks-ai-gateway`: read by `apiKeyHelper` to authenticate Claude.
- `docker compose` (used by the `docker-compose` alias) needs the plugin dir
  from `brew info docker-compose` added to `~/.docker/config.json`.

## Testing a deploy

`scripts/test-deploy.sh` runs the whole flow against a throwaway `HOME` and a
copy of the repo, with `brew` stubbed, and checks the result. Run it before pushing.

## Shell (`~/.zshrc`)

`~/.zshrc` is intentionally **not** managed by dotter — the work setup script
owns it and can regenerate it freely. Personal zsh config lives in
`~/.zshrc.local`. `post_deploy` appends a loader line to `~/.zshrc` when it
exists. If you run `dotter deploy` before the work script has created
`~/.zshrc`, just re-run `dotter deploy` afterward to wire it in.
