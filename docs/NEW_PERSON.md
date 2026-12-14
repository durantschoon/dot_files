# Using these dotfiles when you are not their owner

This repo is one person's setup, and it says so in a few tracked files: the
owner's name and email in `.gitconfig`, their signing key, their SSH key file
name, their machines. This page is for anyone else: a friend trying the setup, or a second
account on the owner's own Mac. It takes you from nothing to a working account
that is **yours**, without access to any of the owner's private repos.

You enter your details once, in step 3. Nothing in the repo is edited for
that, so you can keep pulling updates.

## 1. What you need first

- An account on macOS (the path this page walks through) or Linux.
- `git`. On macOS, `xcode-select --install` provides it.
- On macOS, Homebrew (<https://brew.sh>), unless another account on the same
  Mac already has it. In that case you use theirs and cannot install into it;
  step 5 says what happens then.
- A GitHub account, if you want to push anything.

## 2. Clone, without the submodules

```sh
git clone https://github.com/durantschoon/dot_files.git ~/dot_files
```

- The repo must be at `~/dot_files`.
- Use the `https` URL. It needs no key.
- Do not add `--recurse-submodules`, and do not run `git submodule update` or
  `make submodule-update`. The four submodules (`claude`, `private`,
  `espanso/private`, `remindme/private`) are the owner's private repos. They
  stay as empty directories and everything below works without them.

## 3. Say who you are

```sh
~/dot_files/bin/setup-identity
```

It asks five questions. Enter keeps the answer shown in brackets.

| Question | What to answer | Where it goes |
|---|---|---|
| Name and email | As your commits should show them | `~/.config/git/identity.conf` |
| SSH key for GitHub | Enter for `~/.ssh/id_ed25519`. It is created if missing; `ssh-keygen` asks you for a passphrase | `Host github.com` in `~/.ssh/config` |
| Signing commits | `none`, `ssh` (that same key) or `gpg:KEYID` | `~/.config/git/identity.conf` |
| Who may log in to this account over SSH | `none`, `owner`, or the path of a public key of yours | `~/.config/dot_files/ssh-hub.pub` |
| GitHub user name | Only if you forked the repo; empty skips | This clone's remotes: `origin` is your fork, `upstream` the owner's repo |

Run it before `make all`. `make all` checks: in an account that has not run
it, and is not recognizably the owner's, it stops before changing anything
and points here. Two of the answers are the reason:

- **Without it, you commit as the owner.** The tracked `.gitconfig` sets the
  owner's name and email and turns on signing with the owner's key, so your
  commits would carry that name and then fail to sign.
- **`make all` authorizes one public key to log in to your account over SSH.**
  Unless you answer the fourth question, that key is the owner's
  (`system/keys/minius.pub`). `none` is the offered default.

Check or change it at any time:

```sh
~/dot_files/bin/setup-identity --show
~/dot_files/bin/setup-identity          # again; your answers are the defaults
```

For a script, every question has an option: `setup-identity --yes --name "Alex
Doe" --email alex@example.org --signing none --inbound none`.

## 4. Tell GitHub about your key

The script ends by printing your public key. Paste it at
<https://github.com/settings/keys> (New SSH key). If you chose `ssh` signing,
add the same key there a second time with key type "Signing Key". Then:

```sh
ssh -T git@github.com        # "Hi <you>! You've successfully authenticated"
```

## 5. Install

macOS, without Guix:

```sh
cd ~/dot_files && make all
```

This links the shell, tmux, prompt, editor and agent configuration into your
home directory and installs the tools it does not find.

- **You own Homebrew:** missing packages are installed with `brew install`.
- **Another account owns Homebrew:** you can run everything it has, and
  `make all` installs nothing into it. Tools with their own installer
  (`claude`, `agy`, `grok`, `uv`, `herdr`) are downloaded into your
  `~/.local/bin`. Anything else that is missing is listed at the end with the
  one `brew install …` command for the Homebrew owner to run; run `make all`
  again afterwards. `make brew-summary` repeats the list.
- **You are not an administrator:** the Remote Login switch is skipped. It is
  a setting of the whole Mac.

Open a new terminal when it finishes.

On Linux the main path is Guix Home (`make apply-guix-packages`); see the README's
"Installation" and `docs/LINUX_SEED.md`. Step 3 works the same there: git
reads `~/.config/git/identity.conf` on every platform.

## 6. Accounts you sign in to yourself

None of these come from the repo. Each tool asks the first time you run it,
and you only need the ones you use.

| Tool | Account |
|---|---|
| `git push`, `gh` | GitHub (step 4) |
| `claude` | Anthropic |
| `agy` | Google |
| `codex` | OpenAI |
| `grok` | xAI |

## 7. Quieten two login messages

A new shell prints two reminders that are about the owner's setup:

```sh
cp ~/dot_files/.secrets.env.example ~/.secrets.env && chmod 600 ~/.secrets.env
echo 'export RADICLE_WARN=0' >> ~/.secrets.env
```

`~/.secrets.env` is yours and is not tracked. The first line stops "unset
secrets" (the example's one required value can stay a placeholder); the second
stops the Radicle node reminder.

## What you do not get without the private repos

| Missing | What it means for you |
|---|---|
| `claude/` | `~/.claude/CLAUDE.md` is a link to a file that is not there, so Claude Code has no global instructions from this repo. The shared skills that `AGENTS.md` mentions (`worktree-start`, `worktree-ship` and the rest) are not installed. Write your own `~/.claude/CLAUDE.md` if you want one; remove the link first. |
| `private/` | `mr` knows only the public repos, and `~/.ssh/private-hosts` is not installed. |
| `espanso/private/` | No private text expansions. |
| `remindme/private/` | `remindme` has no sheets. Point it at a directory of your own with `export REMINDME_DIR=…` in `~/.secrets.env`. |

## Still the owner's, and safe to ignore

- **`.mrconfig`** lists the owner's public repos, so `mr update` would clone
  those. Your own repos go in `~/.mrconfig.local`.
- **`machines.toml`, the GPG hub, problem stacks, homebase, Tailscale names**
  describe the owner's machines. `make check-gpg`, `make gpg-*`, the `prob-*`
  commands and `homebase` are not for your account.
- **`gnupg/gpg.conf`** names the owner's key as gpg's default. Git does not
  use that default once step 3 has run; it matters only if you call `gpg`
  yourself.
- **`Host github.com-ds`** in `~/.ssh/config` is added by `make all` and
  points at a key file you do not have. Nothing of yours uses it.

## Undo

Your answers live in three places outside the repo. Removing them puts the
account back to the repo's defaults:

```sh
rm ~/.config/git/identity.conf ~/.config/dot_files/ssh-hub.pub
# and the "Added by ~/dot_files/bin/setup-identity" block in ~/.ssh/config
```

## Keeping up to date

```sh
git -C ~/dot_files pull                  # a plain clone
git -C ~/dot_files pull upstream main    # a fork (step 3, fifth question)
```

Then `make all` again; it only does what is missing.
