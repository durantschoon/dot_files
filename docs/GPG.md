# GPG on every machine

One key, one config, signed commits everywhere. This page is the whole
story: what is tracked, how a new machine gets the key, and what to do when
`git commit` says `gpg failed to sign the data`.

## What is where

| Piece                        | Tracked as                     | Lands at                       | How                                              |
|------------------------------|--------------------------------|--------------------------------|--------------------------------------------------|
| gpg CLI options              | `gnupg/gpg.conf`               | `~/.gnupg/gpg.conf`            | `make install-gnupg` (symlink, both OSes)        |
| keyserver                    | `gnupg/dirmngr.conf`           | `~/.gnupg/dirmngr.conf`        | `make install-gnupg` (symlink, both OSes)        |
| agent: pinentry + cache TTLs | `gnupg/gpg-agent.mac.conf`     | `~/.gnupg/gpg-agent.conf`      | mac: `make install-gnupg` renders `@DOTFILES@`   |
| mac pinentry chooser         | `bin/pinentry-auto`            | called by gpg-agent            | pinentry-mac window, or curses over ssh          |
|                              | `%gpg-ssh-agent-layer`, `home/common.scm` | same                | linux: `make apply-guix-packages` (guix home)                   |
| linux pinentry chooser       | `session-pinentry`, `home/common.scm` | called by gpg-agent      | pinentry-curses over ssh (`USE_TTY=1`); a WSLg window under WSL; pinentry-gnome3 otherwise |
| git signing settings         | `.gitconfig`                   | `~/.gitconfig`                 | linux: store symlink via guix home; mac: `[include]` added by `make install-gnupg` |
| `GPG_TTY`                    | `.zshrc.starship`, `.zshrc`    | every interactive shell        | already sourced by `make setup-non-guix-links`           |
| the key itself               | **never tracked**              | `~/.gnupg/private-keys-v1.d/`  | moved by hand once per machine, below            |

The key: `0x6A2DAE7008D4F938`, fingerprint
`7CE8 1696 7443 FCEC CE0B F1B7 6A2D AE70 08D4 F938`, RSA 4096, made
2024-08-29. The primary key certifies and signs; the encryption subkey was
rotated on 2026-02-08. Dedicated Ed25519 signing subkeys are generated per
machine through `make gpg-spoke-copy` (e.g. `0x23570C8AFDE416D9` on `geeeks`).
All expire 2027-02-08. `make check-gpg` starts warning 30 days before.

Signing is on for commits and tags in the tracked `.gitconfig`, so a machine
without the secret key cannot commit until it has it. That is deliberate: a
silent unsigned commit is worse than a loud failure. To commit once without
signing: `git commit --no-gpg-sign`.

## Hub and spoke enrollment

Enrollment explains each upcoming password stage and waits for an explicit
`y` before proceeding. Anything else cancels. Enter passphrases only in
GnuPG/pinentry, never at the `y` confirmation. A new subkey needs the master
passphrase for certification, then its current (initially inherited master)
passphrase to change protection, followed by a new machine signing passphrase
and confirmation. Export, import and test signing use the new signing
passphrase. Existing subkeys skip certification, and cached unlock prompts
may be skipped. Both hub and spoke need the updated script.

`machines.toml` is the machine inventory and public signing-subkey registry.
The hub is `minius`; its checkout convention is `~/dot_files`. Install Python
3.11+, GnuPG, a working pinentry, and SSH on the hub and spokes. The hub keeps
the primary secret key; spokes request certification there over SSH.

Deploy this version of dot_files on both sides before enrolling. Run
`make install-gnupg` on native macOS/Termux; on Guix run the usual home apply
command (`make apply-guix-desktop-gnome` on geeeks, `make apply-guix-packages` elsewhere). This deploys
the Git include for `~/.config/git/gpg-machine.conf`; enrollment writes that
local file without replacing Guix's managed `~/.gitconfig`.

1. On minius, add every intended machine to `machines.toml`, with an empty
   `signing_subkey`. Names must match local short hostnames, or specify
   `MACHINE=name` when enrolling. The initial inventory lists only the
   machines already identified: minius, geeeks and barnowl.
2. On minius: `make gpg-hub-create` creates/registers minius's signing subkey.
   Run `make gpg-spoke-copy` there too to select it locally. To pre-create
   another machine's subkey: `make gpg-hub-create MACHINE=barnowl`.
3. On each spoke, from a real terminal: `make gpg-spoke-copy` (optionally
   `HUB=minius MACHINE=barnowl`). The command requests creation over SSH with
   a terminal for the hub passphrase, reads the assigned full fingerprint,
   streams only that secret signing subkey into GnuPG, marks the known
   primary fingerprint ultimately trusted, selects the subkey with `!`, and
   runs `make check-gpg`. The hub stages passphrase-protected, mode-600 exports
   at `~/.gnupg/gpg-hub/<machine>-<fingerprint>.asc`; no export is saved on the
   spoke outside its keyring.
4. On minius, review and commit the updated `machines.toml`, then
   `make gpg-export-github`, which pipes the public bundle straight to
   `gh gpg-key add` (no file is written). For Codeberg, paste the output of
   `gpg --armor --export <primary> | pbcopy`. New subkeys require another
   upload, and GitHub needs the old key deleted first. Other machines can import that public
   bundle to learn all assignments. Only the hub updates the tracked inventory;
   spokes select their assignment from the hub and receive inventory updates
   through the usual Git sync.
5. After every machine passes verification, `make gpg-hub-teardown` on minius
   removes staged `.asc` files and interrupted export temporaries. It refuses
   cleanup while a subkey assignment is unfinished. It retains keys and the
   inventory. Re-enrollment after teardown regenerates the export, reusing
   the assigned key. Removing files unlinks them; filesystem snapshots may
   retain old blocks.

Each enrollment changes the assigned signing subkey's passphrase before
exporting, including when its fingerprint is already recorded. Printed steps
explain each prompt: SSH authentication if needed, the primary/master passphrase
for creating/certifying a new subkey, the current subkey passphrase, a new machine
signing passphrase and its confirmation, then the new passphrase for export and
signing verification. Cached passwords may suppress some prompts. Choose a new
signing passphrase distinct from the master passphrase; the workflow changes only
the selected subkey, never the primary key. Passphrases are entered through
pinentry and are not stored in the inventory or handled by this script.

Existing spokes may retain their old local key protection when importing the
same subkey again. For those machines, enrollment also asks to change the local
subkey passphrase after import: use its current local passphrase to unlock it,
then choose the desired local signing passphrase. Fresh spokes use the incoming
export's new passphrase. Changes on one machine do not update other copies of
the key automatically. Old staged exports are removed before changing protection;
failed or cancelled changes leave no old export available for transfer.

Repeated enrollment reuses recorded subkeys. Hub updates use a file lock and
atomic replacement. A pending creation record allows an interrupted run to
recover its newly created subkey; ambiguous recovery stops for manual review.
Avoid unrelated manual subkey creation during enrollment. Hub inventory
changes are left uncommitted for review, never automatically pushed.

Geeeks's existing subkey is identified by `existing_subkey_id`; import its
updated public and secret subkey bundle on minius before enrolling geeeks.
The hub refuses to silently replace that assignment if it cannot find it.

The primary secret key and other secret subkeys already present on spokes are
not removed by importing a signing subkey. After verified enrollment and a
validated primary-key backup/revocation certificate, clean up those copies
separately. Containers forwarding the Mac agent use the Mac's signing subkey
and need its current public bundle; they are not independent secret-key spokes.

A later signing-key override in a native `~/.gitconfig` or a repository's local
config can override the machine include. Enrollment detects this and stops;
remove that override and retry. Exported encryption subkeys are not included
by this signing-only workflow.

## Day to day

- **First commit of the day** prompts for the passphrase. After that the
  agent caches it for 16 h since last use (24 h cap) on every machine, which
  is why an unattended `claude-run` or `tmux-run` started after that first
  unlock keeps signing.
- **Commits from Emacs / magit** go through the same agent, so the mac
  pinentry-mac window or the GNOME prompter appears. No `GPG_TTY` games.
- **Under WSL** the prompt is a small GTK window on the Windows desktop
  (WSLg), wherever the request came from: a terminal, Emacs, or a
  background job.
  Over ssh into any Linux box it comes to your terminal instead, by the same
  `PINENTRY_USER_DATA=USE_TTY=1` rule as on a Mac: the `pinentry-auto`
  chooser runs pinentry-curses for such requests.
- **Over ssh into a Mac** the prompt comes to your terminal, not to the
  Mac's screen: the shell exports `PINENTRY_USER_DATA=USE_TTY=1` when
  `SSH_CONNECTION` is set, and `bin/pinentry-auto` (the agent's pinentry)
  runs pinentry-curses for such requests. The agent is shared, so a
  passphrase entered over ssh is cached for local commits too. The same
  holds over ssh into Linux (above), and for `git push` too: ssh passes the
  agent nothing, but every new shell's `updatestartuptty` registers its tty
  and its `PINENTRY_USER_DATA`, so an ssh-key unlock prompts in the most
  recently opened shell.
- **Verifying**: `git log --show-signature -1`, or `git verify-commit HEAD`.
- **GitHub / Codeberg** need the public key uploaded once per key change:
  `gpg --armor --export 0x6A2DAE7008D4F938 | pbcopy` (mac) or `| wl-copy`
  (wayland) and paste it under Settings, SSH and GPG keys.

## Signing inside the orb-guix container (OrbStack)

The container borrows the Mac's agent instead of holding the key:

```sh
brew install socat
make setup-gpg-bridge     # LaunchAgent + public key in orb-guix, then check-gpg-bridge
make check-gpg-bridge     # any time
```

OrbStack refuses connections to a macOS socket bind-mounted into a
container, so the agent's **extra** socket (the restricted one made for
forwarding: sign and decrypt only) travels as TCP. The Mac-side socat is a
LaunchAgent, `com.durantschoon.gpg-agent-bridge`, listening on
`127.0.0.1:45123` only. On the container side,
`build-aux/guix-container-gpg-bridge.sh` turns `host.docker.internal:45123`
back into `/root/.gnupg/S.gpg-agent`. The container entrypoint starts that
script. It also writes `no-autostart` to the container's
`~/.gnupg/common.conf`, because a local agent there has no key and would
take over the socket.

What the restricted socket means in practice:

- **The container has its own passphrase cache.** Unlocking on the Mac does
  not unlock the container, and the reverse is also true.
- **The container cannot choose where it is asked.** Loopback, its tty and
  `PINENTRY_USER_DATA` are all `Forbidden`, so the Mac agent prompts from
  its *startup* environment. If the agent was started from the Mac's desktop,
  that is a pinentry-mac window on the Mac screen; unlock once there and the
  container signs for 8 h. If the agent was started, or last registered
  (`updatestartuptty`), from an ssh shell, that environment is
  `USE_TTY=1` plus that shell's tty. Once the tty closes, container signing
  fails with **`Inappropriate ioctl for device`**. Fix it from the Mac's own
  desktop: `gpgconf --kill gpg-agent && gpgconf --launch gpg-agent`, then
  sign once in the container to get the window.
- **git warns you.** In the container, git's `gpg.program` is
  `build-aux/guix-container-gpg` (set through `GIT_CONFIG_*` in
  `compose.guix.yaml`). Before it signs, it checks the container's cache
  with `KEYINFO`. If the cache is cold, it prints `gpg: passphrase needed ...
  Look for the pinentry window on the containing Mac` to the terminal.
  It also prints recovery commands when signing fails: in a local terminal
  on the containing Mac (minius), outside orb-guix, run
  `make check-gpg-bridge` from `~/dot_files`. If the bridge passes but signing
  remains locked, run `make unlock-gpg` there. Retry the original command
  inside the container and answer any Mac pinentry window. The bridge check
  verifies connectivity, not unlocked signing; the container's separate cache
  may still need its own prompt. If that prompt fails, use the agent startup
  environment fix above.
- `gpg: problem with fast path key listing: Forbidden - ignored` is noise from
  the same restriction.
- **The bridge is for signing only; SSH egress uses static keys.** The bridged
  extra socket (`S.gpg-agent.extra`) forwards GPG signing and decryption only.
  It does NOT forward `S.gpg-agent.ssh` or provide SSH authentication to the
  container. Container SSH egress instead uses dedicated static keys
  (`/root/.ssh/github_orbstack_guix`, `/root/.ssh/bitbucket_orbstack_guix`, etc.)
  generated and configured via `make setup-guix-github-key` or
  `make setup-guix-bitbucket-key`.
  Therefore, `make check-gpg` (or `dfmake check-gpg`) passing has **no bearing**
  on whether `git push` succeeds: `check-gpg` checks commit signing, not network
  egress. If `git push` hangs in the container, it is not a GPG issue—it is
  waiting for interactive input (such as an unconfirmed host key in `known_hosts`,
  a missing SSH key passphrase, or an HTTPS credential prompt). Test egress with
  `make check-ssh-github` or `make check-ssh-bitbucket`.
- **The container signs as the hub.** The hub's agent holds every machine's
  signing subkey, and with only the bare primary ID gpg picks the newest one,
  so until 2026-11-20 the container asked for framepop's passphrase while the
  Mac asked for minius's. The bridge script now writes
  `~/.config/git/gpg-machine.conf` in the container, selecting the hub's
  `signing_subkey` from `machines.toml` with `!`, so both want the same
  passphrase.
- **Every Mac prompt names its key.** `bin/pinentry-auto` looks up the key ID
  of each prompt in `machines.toml` and adds a first line such as
  `Passphrase: minius's signing key (agent on minius)` or `Passphrase: MASTER
  key`. The Linux chooser in `home/common.scm` does not do this yet.
- Since stage 26 the cache check above tests the key gpg will actually sign
  with (not the primary), and the note names it and its machine
  (`bin/gpg-key-owner`). See the next section.

## Which passphrase am I being asked for?

Every machine's signing subkey has its own passphrase (set at enrollment,
above), and the hub holds all of them. A prompt that says only
`ID 0x1FE5BBBC0A765369 ... (main key ID 0x6A2DAE7008D4F938)` reads as "the
master passphrase", but the key being unlocked is the **first** ID; the
"main key ID" is just the primary it belongs to.

- **The prompt says.** On the Mac, `bin/pinentry-auto` (the agent's
  pinentry) looks the first `ID` of the description up in `machines.toml`
  and puts a first line on the prompt naming the owner and the agent's host:
  `Passphrase: framepop's signing key  (agent on minius)`,
  `Passphrase: MASTER key  (agent on minius)` for the primary, or
  `Passphrase: key <ID>  (agent on minius)` for an ID no machine lists (also
  what every key gets if `machines.toml` cannot be read). A prompt with no
  key ID (ssh, symmetric) is shown unchanged. The ID is read with or
  without the `0x` that `keyid-format 0xlong` (`gnupg/gpg.conf`) adds. The
  agent also serves the orb-guix container's requests, so container prompts
  are labelled too. `tests/gpg/pinentry-label.sh` (run by
  `make check-gpg-enrollment-tests`) checks the label against fakes, never a real
  pinentry.
- **The container's terminal note.** When the container's cache is cold,
  `build-aux/guix-container-gpg` prints which key gpg will sign with and
  whose it is, e.g.
  `gpg: passphrase needed for signing subkey C4E66F1E89EE3EB8 -- minius (machines.toml).`
- **Ask directly:** `bin/gpg-key-owner KEYID` prints `machine NAME`,
  `primary`, `unassigned` or (for a short ID matching two entries)
  `ambiguous`. KEYID may be a fingerprint, a 16- or 8-hex ID, with or
  without `0x` and `!`.
- **Before signing**, see which secrets this machine (or the agent it
  borrows) holds and which signing subkey is newest:
  `gpg -K --keyid-format long 0x6A2DAE7008D4F938`.
- **After signing**, see which subkey signed:
  `git log -1 --format='%h sig=%G? subkey=%GK'`, then
  `bin/gpg-key-owner <that subkey>`.

**Why an unpinned key picks someone else's subkey.** `user.signingkey`
without a trailing `!` names the whole key, and gpg then signs with the
newest signing-capable subkey whose secret it can use. A spoke holds only
its own subkey's secret, so that is its own. The hub holds every machine's,
so an unpinned key there signs with whichever machine was enrolled last.
Measured 2026-11-19 in the orb-guix container (tracked `.gitconfig` names
`0x6A2DAE7008D4F938` with no `!`, no `~/.config/git/gpg-machine.conf`):
commits were signed with `1FE5BBBC0A765369`, framepop's subkey, and the
prompt asked for framepop's passphrase. Enrollment pins each machine with
`signingkey = <fingerprint>!` in `~/.config/git/gpg-machine.conf`, which
avoids this.

**The container default.** The orb-guix container is not enrolled (it
borrows minius's agent), so nothing pinned it. Now
`build-aux/guix-container-gpg-bridge.sh`, run at every container start (and
by `make setup-gpg-bridge` on the Mac, which restarts the container end),
writes `~/.config/git/gpg-machine.conf` with the hub's subkey pinned
(`[gpg] hub` in `machines.toml`, that machine's `signing_subkey`, with `!`).
It rewrites the file whenever its content differs, so a pin set there by
hand is replaced at the next start. The container then asks for minius's
signing passphrase, the one `make unlock-gpg` on the Mac also uses (but each
has its own cache).

To see the label on a cold key, on minius from a local terminal:
`echo test | gpg --sign --local-user 'C4E66F1E89EE3EB8!' -o /dev/null`
(expected first line: `Passphrase: minius's signing key  (agent on minius)`).

## When the key expires (2027-02-08)

Extend it on the hub, including every machine signing subkey, then re-export
to the others and re-upload the
public key to GitHub. Expiry is a public-key attribute, so the other
machines need the fresh public key, not a new secret key:

```sh
gpg --edit-key 0x6A2DAE7008D4F938      # `expire` (primary); select/expire each subkey in turn, then `save`
gpg --armor --export 0x6A2DAE7008D4F938 > ~/gpg-public.asc   # import this on the other machines
```

## Troubleshooting

`make check-gpg` names the broken link in the chain and its fix. The
messages behind the usual failures:

- **`gpg: signing failed: No pinentry`** or **`Timeout`**. gpg-agent has no
  usable prompter. mac: `make install-gnupg` installs pinentry-mac and names
  `bin/pinentry-auto` (which runs it) in gpg-agent.conf. linux: the store path in gpg-agent.conf was garbage
  collected, `make apply-guix-packages` (or `make restart-gpg-agent`) fixes it. Inside a
  background job with no terminal the same message means the passphrase
  cache had expired; unlock from a shell (`make check-gpg`) and retry.
- **`gpg: signing failed: pinentry error`** on Linux, ssh'ed in (measured on
  geeeks, 2026-09-30). The agent's log (`~/.local/state/shepherd/shepherd.log`)
  says `Timeout: the Gcr system prompter was already in use`:
  pinentry-gnome3 found the GNOME desktop's prompter, which cannot show a
  prompt while that desktop is locked or idle, and it only falls back to
  curses when there is no prompter at all. Fixed by the `pinentry-auto`
  chooser, which runs pinentry-curses when `PINENTRY_USER_DATA=USE_TTY=1`:
  `git pull`, then the host's apply target (`make apply-guix-desktop-gnome` on geeeks,
  which restarts gpg-agent), then a new ssh shell.
- **`Inappropriate ioctl for device`** or **`Permission denied`** from
  `make check-gpg` over **Tailscale SSH** into geeeks (2026-09-30).
  Tailscale SSH gets two things wrong there, and check-gpg's `tty` line
  names whichever one you have:
  - The login shell is `/bin/sh`, not zsh, most likely because tailscaled could not run
    `getent` to look up the real one. Bash never reads `.zshrc.starship`, so
    `GPG_TTY` is unset. Fix for now: `exec zsh -l`. The permanent fix puts
    glibc's `getent` on tailscaled's PATH in `system/geeeks.scm` (needs
    `sudo guix system reconfigure`).
  - The pty is owned by root, so the pinentry (which runs as you) cannot
    open it. Fix for now: `sudo chown $USER $(tty)`. Openssh ptys do not
    have this problem, so plain `ssh` to the LAN address avoids it.
- **Hangs after "signing a test message"** or on `git commit`, and you are
  ssh'ed in. A pinentry-mac window opened on the Mac's own display. Ctrl-C,
  `gpgconf --kill gpg-agent` to dismiss it, then open a new shell (or
  `export PINENTRY_USER_DATA=USE_TTY=1`) and retry. `make check-gpg` now
  checks for this before signing.
  The same hang happens locally with no ssh: one old pinentry-mac window
  (a request from a shell without `PINENTRY_USER_DATA`, often an agent
  session) holds the agent's single prompt slot, and every later signing
  queues behind it with nothing on screen. `pgrep -lf pinentry` shows it;
  `make check-gpg` stops with a `[--] pinentry` line when one is open.
  Answer the window, or `gpgconf --kill gpg-agent; pkill -x pinentry-mac`.
- **`sign_and_send_pubkey: signing failed ... agent refused operation`** on
  `git push` or `ssh`, while `ssh-add -l` lists the key. The key is locked
  and the agent could not ask for its passphrase. `make check-ssh-with-gpg-for-egress` says why:
  a `[!!] pinentry` line means pinentry-gnome3 found no gcr prompter and can
  only ask in the last registered terminal. That was WSL before the
  `pinentry-auto` chooser (measured on barnowl, 2026-09-30); `make apply-guix-packages`
  deploys it. Until then, or on a headless box: `make unlock-ssh-keys` from
  a plain terminal, good for one cache-TTL (16 h idle, 24 h cap).
- **`gpg failed to sign the data`** from git with nothing else. Run
  `echo x | gpg --sign -o /dev/null` to see the real gpg error, or
  `GIT_TRACE=1 git commit` to see which gpg git ran. A stale
  `gpg.program = /usr/local/bin/gpg` in `~/.gitconfig` pointing at an old
  MacGPG2 is the classic mac cause; the tracked config sets no
  `gpg.program` so git uses the one on PATH.
- **A key unlocked in the evening is locked again by morning**, or the
  cache TTLs are not the ones `gnupg/gpg-agent.mac.conf` sets (measured
  2026-11-23). Two separate facts:
  - In the orb-guix container, `gpgconf --list-options gpg-agent` prints
    600/7200 (and 1800/7200 for ssh). Those are gpg's compiled defaults for
    an agent that never runs there: the current-value field is empty on
    every TTL line. The container's `~/.gnupg/S.gpg-agent` is the bridge's
    socket to minius's restricted extra socket, so the cache, and its TTLs,
    are minius's. `make check-gpg` in the container says so, and the TTLs
    can only be checked on minius.
  - On minius, `~/.gnupg/gpg-agent.conf` was still the template's first
    render (`892822c`: `default-cache-ttl 28800`, `default-cache-ttl-ssh
    3600`, `max-cache-ttl-ssh 28800`). `aa31399` raised the template to
    57600/86400 for both, but `make install-gnupg` re-renders only when it
    is run. An 8 h idle TTL drops a key unlocked at 22:00 by 06:00.
    `make check-gpg` on a Mac now prints a `[!!] agent` line naming each
    drifted TTL. Fix: `make install-gnupg`, which restarts gpg-agent, so
    unlock again afterwards.
- **`ssh_askpass: exec(.../ssh-askpass): No such file or directory`**
  then **`Permission denied (publickey)`** on `git push` from a Mac, while
  `SSH_AUTH_SOCK=$(gpgconf --list-dirs agent-ssh-socket) ssh-add -l` lists
  the key (measured on minius, 2026-11-30). `SSH_AUTH_SOCK` was macOS
  launchd's own ssh-agent (`/var/run/com.apple.launchd.*/Listeners`), which
  holds none of our keys, so ssh fell back to the passphrase-protected key
  file and had no terminal to ask on. launchd presets that variable in every
  session, and `.shared.zshenv` only switched to gpg-agent when it was empty,
  so tmux/launchd job sessions kept the wrong socket. `d3d3e2a` treats the
  launchd value as unset. In a shell opened before that: `source
  ~/dot_files/.shared.zshenv`, or prefix one command with
  `SSH_AUTH_SOCK=$(gpgconf --list-dirs agent-ssh-socket)`.
- **`No secret key`**. The signing subkey is not on this machine; run `make gpg-spoke-copy`.
- **`unsafe permissions on homedir`**. `chmod 700 ~/.gnupg`.
- **Piles of `.#lk0x...` files in `~/.gnupg`**. Lock files from gpg
  processes that were killed. Harmless; tidy with
  `find ~/.gnupg -maxdepth 1 -name '.#lk*' -delete` while no gpg is running.
- **`Permission denied (publickey)`** or **`agent refused operation`** on
  `git push`. Walk it in order: `make check-ssh-with-gpg-for-egress` (is the local agent chain
  intact? if `SSH_AUTH_SOCK` is gpg-agent's socket, debug the agent and
  pinentry, not GitHub), then `gpg-here` (from `.aliases`: sets `GPG_TTY` and
  runs `updatestartuptty` so the prompt comes to this terminal), then
  `make check-ssh-github` (live `ssh -T`; its failure hint prints the
  `ssh -vvvT` filter that shows which key was offered).
- **The prompt appears in the wrong terminal (linux)**. gpg-agent asks on the
  tty last registered with `updatestartuptty`; `.zshrc.starship` registers
  each new shell, so open a new one or run
  `gpg-connect-agent updatestartuptty /bye` in the one you want.
- **A machine that must never sign** (a throwaway container, say): put
  `[commit] gpgsign = false` in `~/.gitconfig` *after* the include on mac,
  or in `~/.mrconfig.local`-style host-only config, rather than editing the
  tracked file.
