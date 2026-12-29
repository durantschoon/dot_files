# Guix Home is the primary workflow; native symlink setup is opt-in.
.DEFAULT_GOAL := apply-guix-packages

# Detect OS (modified from example https://stackoverflow.com/a/12099167)

OS_WINDOWS := windows
OS_MAC := mac
OS_LINUX := linux
OS_UNKNOWN := unknown
os := $(OS_UNKNOWN)

ARCH_X86 := x86
ARCH_AMD64 := amd64
ARCH_ARM := arm
ARCH_UNKNOWN := unknown
arch := $(ARCH_UNKNOWN)

FLAVOR_WSL := ubuntu # not currently used, but maybe someday?
FLAVOR_WSL := wsl
FLAVOR_TERMUX := termux
FLAVOR_UNKNOWN := unknown
flavor := $(FLAVOR_UNKNOWN)

PWD_CMD := pwd
WHICH_CMD := which

# Terminal font: Cascadia Code patched with Nerd Font glyphs (the prompt's
# git/package/python icons live in its BMP private-use area; see
# starship/starship.toml).  On Linux Guix Home installs it (the
# font-caskaydia-cove-nerd package in home/common.scm); only macOS installs it
# here.  Under WSL it belongs to Windows, which draws the terminal.
NERD_FONT := Cascadia Code NF
NERD_FONT_CASK := font-cascadia-code-nf

ifeq ($(OS),Windows_NT)
	os := $(OS_WINDOWS)
	PWD_CMD := cd
	WHICH_CMD := where
else
    UNAME_S := $(shell uname -s)
    ifeq ($(UNAME_S),Linux)
		os := $(OS_LINUX)
    endif
    ifeq ($(UNAME_S),Darwin)
		os := $(OS_MAC)
    endif
    UNAME_P := $(shell uname -p)
    ifeq ($(UNAME_P),unknown)
		UNAME_P := $(shell uname -m)
    endif
    ifeq ($(UNAME_P),x86_64)
		arch := $(ARCH_AMD64)
    endif
    ifneq ($(filter %86,$(UNAME_P)),)
		arch := $(ARCH_X86)
    endif
    ifneq ($(filter arm% aarch64,$(UNAME_P)),)
		arch := $(ARCH_ARM)
    endif
endif

# Homebrew on PATH, for every recipe.  A fresh macOS account has none of it:
# .mac.zshenv adds /opt/homebrew/bin, but that file is linked BY setup-non-guix-links,
# so the first `make all' in a new account ran without brew -- or, on a Mac
# that also has the Intel Homebrew, with /usr/local/bin/brew, the wrong one.
# Apple Silicon first, as COLIMA_BIN below.  HOMEBREW_BIN_CANDIDATES is a
# variable so the smoke test can point it at a fake.
HOMEBREW_BIN_CANDIDATES ?= /opt/homebrew/bin/brew /usr/local/bin/brew
HOMEBREW_BIN :=
ifeq ($(os),$(OS_MAC))
HOMEBREW_BIN := $(patsubst %/brew,%,$(firstword $(wildcard $(HOMEBREW_BIN_CANDIDATES))))
ifneq (,$(HOMEBREW_BIN))
ifeq (,$(findstring :$(HOMEBREW_BIN):,:$(PATH):))
export PATH := $(HOMEBREW_BIN):$(PATH)
endif
endif
endif

# families of OS'es will run the same commands
# this value will be blank if the detected OS isn't in the list
unix_family := $(filter $(os),$(OS_LINUX) $(OS_MAC))

MICROSOFT_CHECK := $(shell grep -i Microsoft /proc/version 2>/dev/null)
ifneq ($(MICROSOFT_CHECK),)
	flavor := $(FLAVOR_WSL)
	wsl_home := /home/durant
	HOME = $(wsl_home)
endif

ORBSTACK_CHECK := $(shell grep -i orbstack /proc/version 2>/dev/null)
ifneq ($(ORBSTACK_CHECK),)
	flavor := orbstack
endif

TERMUX_CHECK := $(if $(TERMUX_VERSION),$(TERMUX_VERSION),$(wildcard /data/data/com.termux))
ifneq ($(TERMUX_CHECK),)
	flavor := $(FLAVOR_TERMUX)
endif

# The OrbStack foreign container runs guix-daemon with --disable-chroot.  Guix
# grafts then try to rewrite read-only store outputs in place and can leave a
# registered, unusable output after interruption.  The pinned foreign session
# uses the exact channel revisions, so skip grafts there; native Guix System
# sessions retain the default graft behavior.
# CAN_PROMPT -- true only when a recipe may safely read from the terminal.
#
# `[ -t 0 ]' alone is NOT enough, and getting that wrong cost a whole
# `make apply-guix-desktop-gnome' run.  A BACKGROUND job can have a tty on stdin; reading
# from it then earns SIGTTIN from the kernel, so the recipe does not receive
# the input, it gets SUSPENDED -- after having already printed its prompt:
#
#     Unlock them now? [Y/n] zsh: suspended (tty input)
#
# which reads as a crash in the gpg phase rather than as a job waiting for
# `fg'.  The missing condition is being the tty's FOREGROUND process group,
# which is what comparing tpgid (the tty's foreground pgrp; -1 when there is no
# controlling tty) against our own pgid tests.
#
# NEGATING IT NEEDS BRACES: `! $(CAN_PROMPT)' is wrong, because `!' binds to
# the first pipeline and not to the whole && list, so it would ask for "no tty
# AND foreground" -- a condition that is never true, leaving the SIGTTIN bug
# in place while looking fixed.  Write `if ! { $(CAN_PROMPT); }; then'.
CAN_PROMPT = [ -t 0 ] && [ "$$(ps -o tpgid= -p $$$$ 2>/dev/null | tr -d ' ')" = "$$(ps -o pgid= -p $$$$ 2>/dev/null | tr -d ' ')" ]

GUIX_HOME_GRAFT_FLAGS :=
ifeq ($(flavor),orbstack)
	GUIX_HOME_GRAFT_FLAGS := --no-grafts
endif

# OrbStack is the macOS Docker provider; WSL uses Docker Desktop's default
# context (or a Docker Engine configured in WSL). Override this variable when
# a host uses another named context.
GUIX_DOCKER_CONTEXT ?= $(if $(filter $(OS_MAC),$(os)),orbstack,default)
GUIX_DOCKER_CONTEXT_ARG := $(if $(filter default,$(GUIX_DOCKER_CONTEXT)),,--context $(GUIX_DOCKER_CONTEXT))
GUIX_DOCKER := docker $(GUIX_DOCKER_CONTEXT_ARG)

# Detect package manager
PACKAGE_MANAGER := unknown
# brew is checked FIRST, not last: these are plain assignments, so the LAST
# matching branch wins. On a Linux box with linuxbrew alongside apt/yum/etc,
# the native manager below should win; on macOS nothing below matches, so brew
# survives. Without this, macOS reported "unknown" in `make help`.
ifneq ($(HOMEBREW_BIN)$(shell which brew 2>/dev/null),)
	PACKAGE_MANAGER := brew
endif
ifneq ($(shell which guix 2>/dev/null),)
	PACKAGE_MANAGER := guix
endif
ifneq ($(shell which apt-get 2>/dev/null),)
	PACKAGE_MANAGER := apt
endif
ifneq ($(shell which yum 2>/dev/null),)
	PACKAGE_MANAGER := yum
endif
ifneq ($(shell which pacman 2>/dev/null),)
	PACKAGE_MANAGER := pacman
endif
ifeq ($(flavor),$(FLAVOR_TERMUX))
ifneq ($(shell which pkg 2>/dev/null),)
	PACKAGE_MANAGER := pkg
endif
endif

# Detect the login shell from the account database rather than $$SHELL, which
# make overwrites for its own recipes. Used by the emacs-env target.
LOGIN_USER := $(shell id -un)
LOGIN_SHELL := $(shell getent passwd "$$(id -un)" 2>/dev/null | cut -d: -f7)
ifeq ($(LOGIN_SHELL),)
	# macOS has no getent
	LOGIN_SHELL := $(shell dscl . -read /Users/$$(id -un) UserShell 2>/dev/null | awk '{print $$2}')
endif
ifeq ($(LOGIN_SHELL),)
	LOGIN_SHELL := /bin/zsh
endif

.PHONY: all setup-non-guix setup-non-guix-links wsl help help-text guix-root-install warn-dotfiles-home guard-non-guix-over-guix

# Makefile and setup-non-guix-links assume the repo is at $(HOME)/dot_files (symlink is fine).
DOTFILES_HOME := $(HOME)/dot_files

warn-dotfiles-home:
	@dfhome="$(DOTFILES_HOME)"; \
	here="$$(pwd -P 2>/dev/null || pwd)"; \
	if [ ! -e "$$dfhome" ]; then \
	  if [ "$(flavor)" = "orbstack" ] && [[ "$$here" == /Users/* ]]; then \
	    echo "OrbStack detected: Linking $$dfhome -> $$here"; \
	    ln -snf "$$here" "$$dfhome"; \
	  else \
	    echo ""; \
	    echo "  *** dot_files: $$dfhome does not exist ***"; \
	    echo "  Put this repo there (clone or symlink), e.g.:"; \
	    echo "    ln -s $$(pwd) $$dfhome"; \
	    echo "  Then run make from $$dfhome so Guix Home paths and links match."; \
	    echo ""; \
	  fi; \
	else \
	  exp="$$(cd "$$dfhome" 2>/dev/null && pwd -P)"; \
	  if [ -n "$$exp" ] && [ "$$exp" != "$$here" ]; then \
	    if [ "$(flavor)" = "orbstack" ] && [[ "$$here" == /Users/* ]]; then \
	      if [ ! -L "$$dfhome" ] && [ -d "$$dfhome" ]; then \
	        echo "OrbStack detected: You are in $$here but $$dfhome exists as a directory."; \
	        echo "Consider replacing it with a symlink:"; \
	        echo "  rm -rf $$dfhome && ln -s $$here $$dfhome"; \
	      else \
	        echo "OrbStack detected: Updating link $$dfhome -> $$here"; \
	        ln -snf "$$here" "$$dfhome"; \
	      fi; \
	    else \
	      echo ""; \
	      echo "  *** dot_files: not in $$dfhome ***"; \
	      echo "  Current directory (resolved): $$here"; \
	      echo "  Expected (resolved):          $$exp"; \
	      echo "  Run: cd $$dfhome   # or: ln -s $$(pwd) $$dfhome"; \
	      echo ""; \
	    fi; \
	  fi; \
	fi

# `make help' rewraps and colours help-text, which stays plain and unwrapped
# in spirit: write an entry as "  make <target>  - <description>" plus any
# continuation lines indented 23 spaces, and never hand-wrap it again.
#
# Wrapping.  awk joins each entry with its continuation lines and refills it to
# HELP_WIDTH columns, continuing under the usual 23-column hanging indent;
# lines that are not entries (headings, notes) pass through untouched.  Plain
# POSIX awk -- no gawk-isms -- because macOS ships the BWK awk.
#
# Colour.  The "make <target>" column goes cyan and the headings bold, only on
# a terminal and never with NO_COLOR set or TERM=dumb (the same rule as
# check-home-ownership), so `make help | grep ...' and the container smoke test
# that runs `make help' see no escape codes.  The [ -t 1 ] runs in the last
# stage of the pipeline, whose stdout is still make's own.
HELP_WIDTH ?= 95

help:
	@$(MAKE) --no-print-directory help-text \
	| awk -v width=$(HELP_WIDTH) -v indent=23 ' \
	    BEGIN { pad = ""; for (i = 0; i < indent; i++) pad = pad " " } \
	    function flush(   n, i, words, line, sep) { \
	      if (head == "") return; \
	      n = split(body, words, " "); line = head; sep = ""; \
	      for (i = 1; i <= n; i++) { \
	        if (length(line) + length(sep) + length(words[i]) > width && line != head && line != pad) { \
	          print line; line = pad; sep = "" \
	        } \
	        line = line sep words[i]; sep = " " \
	      } \
	      print line; head = "" \
	    } \
	    /^  make / && index($$0, " - ") { \
	      flush(); i = index($$0, " - "); \
	      head = substr($$0, 1, i + 2); body = substr($$0, i + 3); next \
	    } \
	    head != "" && substr($$0, 1, indent) == pad && substr($$0, indent + 1, 1) != " " { \
	      body = body " " substr($$0, indent + 1); next \
	    } \
	    { flush(); print } \
	    END { flush() }' \
	| if { [ -t 1 ] || [ -n "$$CLICOLOR_FORCE" ]; } && [ -z "$$NO_COLOR" ] && [ "$$TERM" != dumb ]; then \
	    c1="$$(printf '\033[36m')"; hd="$$(printf '\033[1m')"; c0="$$(printf '\033[0m')"; \
	    sed -e "s/^\(  \)\(make [^ ]*\( [A-Z_]*=[^ ]*\)*\)/\1$$c1\2$$c0/" \
	        -e "s/^\([A-Z][^ ].*:\)$$/$$hd\1$$c0/"; \
	  else \
	    cat; \
	  fi

help-text:
	@echo "Bootstrap and Native Setup:"
	@echo "  make setup-non-guix  - Set up native dotfiles (symlinks ~/bin -> ~/dot_files/bin,"
	@echo "                       then installs Claude Code, uv, agy and herdr if missing)"
	@echo "  make setup-machine - Run every applicable missing setup-* / apply step for this host in order (resumable)"
	@echo "  make register-machine - Print the read-only new-host checklist (role, disk, ssh, gpg, repos)"
	@echo "  make all           - Compatibility alias for setup-non-guix"
	@echo "  make setup-non-guix-links - Create NATIVE dotfile symlinks (macOS, Termux)."
	@echo "                       On a Guix machine guix home owns these: use make apply-guix-packages."
	@echo "  make setup-starship - Install Starship prompt (idempotent; Homebrew on macOS, ~/.local/bin on Linux)"
	@echo "  make setup-shellcheck - Install ShellCheck on native macOS, Linux or Termux"
	@echo "  make check-shellcheck - Verify ShellCheck is available on this host"
	@echo "  make setup-claude - Install Claude Code (idempotent; patches the binary on Guix System)"
	@echo "  make update-codex   - Install or update Codex in ~/.local with npm (run by apply-guix-packages, update, setup-non-guix; skips without npm)"
	@echo "  make setup-uv     - Install uv on non-Guix hosts (idempotent; Guix gets it from make apply-guix-packages)"
	@echo "  make setup-mise   - Install mise (per-directory node versions; skipped on Guix System)"
	@echo "  make setup-agy    - Install agy, Google's Antigravity CLI (idempotent; loader wrapper on Guix System)"
	@echo "  make setup-grok   - Install grok, xAI's Grok Build CLI (idempotent; native build under Rosetta; no shell-profile edits)"
	@echo "  make setup-herdr  - Install herdr, the AI agent multiplexer (idempotent; Homebrew on macOS, ~/.local/bin on Linux)"
	@echo "  make setup-julia  - Install Julia via juliaup (idempotent; Homebrew on macOS, ~/.juliaup/bin + ~/.local/bin on Linux)"
	@echo "  make setup-bazel  - Install bazel as bazelisk (idempotent; Homebrew on macOS, ~/.local/bin on Linux)"
	@echo "  make setup-glow   - Install glow Markdown reader on non-Guix hosts (idempotent; Homebrew/pkg/~/.local/bin)"
	@echo "  make setup-ghostty - Install Ghostty terminal emulator (Homebrew cask on macOS; apt or snap"
	@echo "                       on a Linux desktop; skipped without one)"
	@echo "  make setup-login-shell - Make zsh the login shell (a system zsh from /etc/shells; apt-installs"
	@echo "                       one if only Guix's exists).  check-login-shell only reports"
	@echo "  make setup-1password - Install 1Password desktop app via Flatpak on Linux (idempotent)"
	@echo "  make setup-yazi   - Install Yazi (Homebrew + media stack on macOS, GitHub release on Linux)"
	@echo "  make brew-summary   - macOS, in an account that does not own Homebrew: what is still missing, and the command for its owner"
	@echo "  make setup-identity - Not the repo owner? Five questions put your name, email, keys and SSH access in place of the owner's (docs/NEW_PERSON.md)"
	@echo "  make guard-identity - Stop unless this account is the owner's or has run setup-identity (first step of setup-non-guix-links)"
	@echo "  make check-setup-identity-tests - Run the bin/setup-identity and bin/check-identity smoke test (scratch HOME)"
	@echo "  make check-brew-ensure-tests - Run the bin/brew-ensure smoke test (fake brew; installs nothing)"
	@echo "  make setup-agent-skills - Install the skills agents/skill-lock.json names that are missing"
	@echo "                       from ~/.agents/skills: three allowed GitHub sources, each verified by"
	@echo "                       folder hash, nothing overwritten (docs/AGENT-SKILLS.md). make apply-guix-packages"
	@echo "                       runs it only with INSTALL_AGENT_SKILLS=1"
	@echo "  make plan-agent-skills - What setup-agent-skills would do (local, read-only, no network)"
	@echo "  make check-agent-skills-tests - Run the bin/skill-install smoke test (scratch HOME, local"
	@echo "                       fixture repos, no network; not part of 'make check')"
	@echo ""
	@echo "Guix System and Home:"
	@echo "  make apply-guix-packages         - Apply Guix Home configuration (default; bare make runs this;"
	@echo "                       refuses when / has under 20 GiB free; FORCE_APPLY=1 overrides)"
	@echo "  make apply-guix-desktop-gnome - Apply Guix Home Wayland config (espanso-wayland, etc.)"
	@echo "  make reconfigure   - Apply the SYSTEM config for this machine (Guix System only;"
	@echo "                       picks system/\$$(uname -n).scm, runs check-system first,"
	@echo "                       then sudo -i guix system reconfigure)"
	@echo "  make emacs-env     - Regenerate ~/.spacemacs.d/.spacemacs.env from a clean"
	@echo "                       login shell and push it into a running Emacs."
	@echo "                       Runs automatically after apply-guix-packages/apply-guix-desktop-gnome/update."
	@echo "  make guix-config   - Create Guix Home configuration structure in ~/guix-config"
	@echo "  make guix-root-install - Install Guix packages as root (run this first if needed)"
	@echo "  make guix-clean-1m - Delete >1m generations (package, home, pull, system), run guix gc,"
	@echo "                       deduplicate the store every 6 months, and inspect GC roots"
	@echo "  make check-upgrades - Report how stale the channel pair, firefox, brew and the"
	@echo "                       submodules are. Read-only; upgrades nothing. NOT part of"
	@echo "                       'make check' -- an old pin is intended, not drift."
	@echo "  make check-upgrades-nag - The same, silent unless something is stale (for cron)"
	@echo ""
	@echo "EWM Trial (Emacs Wayland Manager):"
	@echo "  make apply-guix-desktop     - Deploy the EWM TRIAL home generation (home/ewm.scm;"
	@echo "                       roll back with 'guix home roll-back')"
	@echo "  make ewm-pull      - Safe pull (--rebase --autostash) in ~/src/ewm and ~/.spacemacs.d"
	@echo "  make ewm-launch    - Launch EWM from a bare TTY (step 3 of trial)"
	@echo "  make ewm-escape-notes - Print EWM recovery & escape hatch shortcuts"
	@echo ""
	@echo "Git and Submodules:"
	@echo "  make list-submodules - Every submodule: path, commit, state (ok, not initialized,"
	@echo "                       moved, uncommitted changes) and URL. Read-only"
	@echo "  make submodule-update - Init and update submodules (espanso/private, private, remindme/private)"
	@echo "  make submodule-pull  - Fast-forward each initialized submodule to the tip of its"
	@echo "                       remote default branch, detached HEAD included (the state"
	@echo "                       'make apply-guix-packages' leaves behind). Never forces, never merges a"
	@echo "                       divergence; a submodule that moved leaves the superproject's"
	@echo "                       gitlink MODIFIED -- record it with make claude-publish."
	@echo "  make submodule-push  - Push changes from each submodule"
	@echo "  make claude-publish  - Publish the claude/ submodule: push it, prove origin's default"
	@echo "                       branch really has the commit, then commit ONLY that gitlink"
	@echo "                       (refuses rather than record a pointer no other clone can fetch)"
	@echo "  make remindme-publish - Publish the remindme/private submodule the same way"
	@echo "  make submodule-publish SUBMODULE=<path> - the same for any submodule path"
	@echo "  make espanso-sync-from-cloud - Copy the live Proton Drive espanso snippets"
	@echo "                       (CLOUD_DRIVE_LINK in ~/.secrets.env) into espanso/match/base.yml"
	@echo "                       and the espanso/private submodule. Copies only; does not commit."
	@echo "  make check-submodule-publish-tests - Run the bin/submodule-publish and submodule-pull smoke test"
	@echo "                       (scratch repos in a mktemp dir only; not part of 'make check')"
	@echo "  make check-remindme-tests - Run the bin/remindme smoke test"
	@echo ""
	@echo "Keys, SSH and Commit Signing (GPG):"
	@echo "  make setup-gnupg - Link gnupg/*.conf into ~/.gnupg and, on mac, render gpg-agent.conf"
	@echo "                       + add the [include] of .gitconfig to ~/.gitconfig (see docs/GPG.md)"
	@echo "  make gpg-hub-create - Create/register a signing subkey on the hub (MACHINE=name)"
	@echo "  make gpg-spoke-copy - Enroll this machine via the hub in machines.toml (HUB=name override)"
	@echo "  make gpg-hub-teardown - Remove staged secret-subkey exports on the hub"
	@echo "  make check-gpg     - Check commit signing end to end: gpg, secret key, pinentry, git config"
	@echo "  make prep-overnight - Renew the signing passphrase cache before an unattended night (one pinentry prompt)"
	@echo "                       (not part of 'make check': may prompt for the passphrase)"
	@echo "  make check-gpg-tests - Run the bin/check-gpg smoke test (stub gpg, fake HOME; never signs)"
	@echo "  make check-gpg-enrollment-tests - Run the gpg-hub enrollment, bin/gpg-key-owner and tests/gpg/pinentry-label.sh tests (no real keyring)"
	@echo "  make setup-sshd-for-ingress - Install/enable the incoming SSH server (automatic during apply/setup-non-guix)"
	@echo "  make check-sshd-for-ingress - Check the incoming SSH server (distinct from check-ssh-with-gpg-for-egress)"
	@echo "                       (not part of 'make check': may prompt for sudo)"
	@echo "  make check-sshd-for-ingress-tests - Run the ingress SSH unit tests without changing the host"
	@echo "  make gpg-renew      - Renew the gpg passphrase cache once a day (signing + ssh keys), prompting in this terminal"
	@echo "  make check-ssh-with-gpg-for-egress - Check gpg-agent is serving ssh keys to this shell"
	@echo "                       (not part of 'make check': depends on the calling shell and the passphrase cache)"
	@echo "  make setup-bitbucket-ssh - Migrate this user's Bitbucket SSH host trust and Host blocks"
	@echo "  make check-bitbucket-ssh - Test the Bitbucket SSH migration without network access"
	@echo "  make setup-github-ssh - Ensure the Host github.com and github.com-ds blocks in ~/.ssh/config"
	@echo "  make check-github-ssh - Test the GitHub SSH Host blocks without network access"
	@echo "  make setup-ssh-mesh [HOSTS=\"a b\"] [SSH_USER=durant] - Passwordless ssh both ways with every machine in machines.toml (run once on a new machine, after Tailscale + sshd; asks first; YES=1, DRY=1, ALLOW_UNREACHABLE=1)"
	@echo "  make check-ssh-mesh-tests - Run the ssh-mesh tests with a fake ssh (no network)"
	@echo "  make ssh-copy HOST=hostname [SSH_USER=durant] [KEY=path.pub] - Append a public key to the remote ~/.ssh/authorized_keys; default key is the ~/.ssh/*.pub commented with your $$USER; asks by number to change user or key (YES=1 skips, DRY=1 prints the command)"
	@echo "  make check-ssh-github - check-ssh-with-gpg-for-egress, then a live 'ssh -T git@github.com' with triage hints"
	@echo "                       (needs the network, may prompt; SSH_TEST_HOST=git@other.host to test elsewhere)"
	@echo "  make check-ssh-bitbucket - check-ssh-with-gpg-for-egress, then a live 'ssh -T git@ssh.bitbucket.org' with triage hints"
	@echo "  make check-ssh-gitlab - check-ssh-with-gpg-for-egress, then a live 'ssh -T git@gitlab.com' with triage hints"
	@echo "                       (needs the network; BITBUCKET_SSH_TEST_HOST=git@... to test elsewhere)"
	@echo "  make setup-guix-github-key - Create a container-only GitHub SSH key and show its public key"
	@echo "  make setup-guix-bitbucket-key - The same for Bitbucket"
	@echo "  make guix-container-stop - Stop orb-guix in place (agent sessions get GUIX_CONTAINER_STOP_TIMEOUT s"
	@echo "                       to exit; volumes untouched); orb-guix or guix-container-restart starts it again"
	@echo "  make guix-container-restart - Stop and start orb-guix without recreating it (what a reboot does;"
	@echo "                       the entrypoint relaunches the daemon, bridges and agent sessions)"
	@echo "  make setup-gpg-bridge - Let the orb-guix container sign through the Mac's gpg-agent (mac only;"
	@echo "                       loopback socat LaunchAgent + public key in the container, see docs/GPG.md)"
	@echo "  make check-gpg-bridge - Verify the Mac LaunchAgent, the container socket and key visibility"
	@echo "  make setup-container-tailscale - Put orb-guix on the tailnet as its own node (Tailscale SSH,"
	@echo "                       ssh root@orb-guix); prints a login URL once"
	@echo "  make check-container-tailscale - Verify the container's Tailscale binary, daemon and login"
	@echo ""
	@echo "Cloud Directories and Proton Drive:"
	@echo "  make setup-cloud-dirs - Walk through the cloud-backed dirs: ~/Org/<location> and"
	@echo "                       ~/MindMaps and ~/.freeplane (links into Proton Drive), plus"
	@echo "                       ~/Obsidian (Obsidian Sync). Creates what is safe, prints the rest"
	@echo "  make check-cloud-dirs - Report those dirs without changing anything (advisory; runs"
	@echo "                       automatically at the end of apply-guix-packages/apply-guix-desktop-gnome/setup-non-guix)"
	@echo "  make cloud-sync    - Linux only: two-way rclone bisync of those dirs with Proton"
	@echo "                       Drive (RESYNC=1 for the first run, DRY_RUN=1 to preview)"
	@echo "  make check-cloud-creds - Report what the rclone remote stores: password, stale 2FA"
	@echo "                       code, cached session, and whether the config is encrypted"
	@echo "  make cloud-creds-strip - Remove the Proton password from the rclone config once the"
	@echo "                       remote has a session; verifies and restores on failure"
	@echo "  make cloud-creds-login - Re-authenticate the rclone remote when the session expires,"
	@echo "                       then remove the password again automatically"
	@echo "  make check-cloud-tests - Run the bin/cloud-dirs.sh smoke test (hermetic: scratch HOME and"
	@echo "                       a stand-in Proton root, so it needs no account; not part of 'make check')"
	@echo ""
	@echo "Daemons and System Services:"
	@echo "  make setup-tailscale - Install and bring up Tailscale (Termux, macOS LaunchDaemon,"
	@echo "                       or foreign Linux via official installer + systemd; Guix System"
	@echo "                       declares it in system/<class>.scm; orb-guix uses setup-container-tailscale)"
	@echo "  make check-tailscale - Start and verify Tailscale on Termux; verify the macOS daemon"
	@echo "  make check-tailscale-tests - Run the bin/check-tailscale smoke test (stubs; mac and Termux branches)"
	@echo "  make check-agent-resume-tests - Run the bin/agent-resume smoke test (fixture stack; never launches an agent)"
	@echo "  make check-grok-install-tests - Run the bin/install-grok.sh smoke test (fake curl and HOME; no network)"
	@echo "  make check-yazi-install-tests - Run the bin/install-yazi.sh smoke test (fake curl and HOME; no network)"
	@echo "  make check-agent-repo-rename-tests - Run the bin/agent-repo-rename smoke test (fixture registry; touches no session)"
	@echo "  make check-launchd-login-ls-tests - Run the bin/launchd-login-ls smoke test (fixture plists; touches no agent)"
	@echo "  make setup-orbstack - Make OrbStack the sole startup container runtime (mac only;"
	@echo "                       disables Colima startup and selects the orbstack context)"
	@echo "  make check-orbstack - Verify startup ownership, CLI, context, and Docker engine"
	@echo "  make check-orbstack-tests - Run the bin/check-orbstack smoke test (stubs; the mac branch)"
	@echo "  make check-espanso-supervisor-tests - Run the bin/ensure-proton-and-espanso.sh smoke test (stubs; mac supervisor)"
	@echo "  make setup-timezone - Point /etc/localtime at TIMEZONE (default America/New_York;"
	@echo "                       foreign distros such as orb-guix; needs root)"
	@echo "  make check-timezone - Verify /etc/localtime matches TIMEZONE"
	@echo "  make setup-locale - Generate LOCALE (default en_US.UTF-8) for the distro glibc"
	@echo "                       (foreign distros such as orb-guix and WSL; apt; needs root)"
	@echo "  make check-locale - Verify LOCALE is installed (fixes setlocale warnings)"
	@echo "  make setup-radicle - Install missing tools, create the identity (rad auth) and handle a"
	@echo "                       protected key if needed, then run radicle-node so it survives"
	@echo "                       reboots: a LaunchAgent on mac, the Shepherd service elsewhere"
	@echo "                       (stops a hand-started node first). Interactive."
	@echo "  make check-radicle - Verify rad, git-remote-rad, the identity, the service and the node"
	@echo "  make agent-permissions - Grant git branch -D / worktree remove; deny raw worktree prune (use bin/git-worktree-prune-safe)"
	@echo "                       to Claude Code, Codex, and the Cursor CLI (agy has no allowlist)"
	@echo "  make check-agent-permissions - Smoke-test that grant and report gaps (part of make check)"
	@echo "  make check-worktrees - Classify abandoned worktrees in scratch repos (part of make check)"
	@echo "  make check-tmux-hygiene - tmux-hygiene finds a session's notes when the task has hyphens (part of make check)"
	@echo "  make check-homebase - The tick's loose-ends drain, private-repo push and agent watchdog hook, with stubs (part of make check)"
	@echo "  make check-shell   - Shellcheck the sh/bash/dash scripts in bin/ (fails on errors, prints warnings; part of make check)"
	@echo ""
	@echo "Emacs Remote Server:"
	@echo "  make emacs-serve   - Start Emacs daemon here + show how to attach over ssh"
	@echo "  make emacs-attach  - Attach to a remote daemon (default: EMACS_HOST=$(HOMEBASE_GUIX))"
	@echo "  make emacs-unserve - Stop the Emacs daemon"
	@echo ""
	@echo "Verification and Smoke Tests:"
	@echo "  make check         - Run all repo config, secrets, and coupling integrity checks"
	@echo "  make check-tasks-tests - Run the bin/task-tee, .tasks.zsh and .agent-tasks.zsh smoke tests (not part of 'make check': they start containers, tmux servers and a launchd agent)"
	@echo "                       (tests/tasks/tee-smoke.zsh runs first and needs none of that, so it works on any host)"
	@echo "                       (check-jobs-tests, its name before 2026-12-06, still works)"
	@echo "  make check-agent-state-tests - Run the bin/agent-state-probe, state-file and state-reader smoke tests (fake agents, private tmux, stub herdr and claude; not part of 'make check')"
	@echo "  make check-claude-launcher - Read-only: does ~/.claude/local/claude exec bin/claude-launch? (0 yes, 1 stock wrapper, 2 missing/other; not part of 'make check')"
	@echo "  make check-tasks-live-tests - Run the .tasks.zsh container assertions against a REAL engine"
	@echo "                       (needs a live container engine; skips loudly without one; not part of 'make check')"
	@echo "  make check-home-ownership-tests - Run the bin/check-home-ownership smoke test (fake HOME in a temp dir)"
	@echo ""
	@echo "Misc and Platform Notes:"
	@echo "  make xdg-unsplit   - Plan the undo of the XDG_CONFIG_HOME split (macOS): which configs under"
	@echo "                       ~/Library/Application Support would move to ~/.config, and the .aliases"
	@echo "                       lines that would go. APPLY=1 does it (FORCE=1 copies even when ~/.config"
	@echo "                       looks newer); then open a new shell. Details: bin/xdg-unsplit --help"
	@echo "  make wsl           - Show WSL setup instructions"
	@echo "  make help          - Show this help message"
	@echo ""
	@echo "  This Makefile assumes the repo lives at ~/dot_files (symlink ok)."
	@echo "  Targets apply-guix-packages, apply-guix-desktop-gnome, and setup-non-guix-links warn if that is not the case."
	@echo ""
	@echo "Platform-specific notes:"
	@echo "  - Detected OS: $(os) $(arch)"
	@echo "  - Package manager: $(PACKAGE_MANAGER)"
	@echo "  - For native WSL setup: Run as 'HOME=/home/durant sudo make setup-non-guix'"
	@echo ""

wsl: 
	@echo Need a reminder?
	@echo You should run this command like this:
	@echo HOME=$(wsl_home) sudo make setup-non-guix
	@echo exiting...
	@exit 0

guix-root-install:
	@echo "Installing Guix packages as root..."
	@echo "This target installs packages that may require root privileges"
	@echo "Run this first, then run 'make setup-non-guix' as your regular user"
ifeq ($(PACKAGE_MANAGER),guix)
	@echo "Checking what packages are already available..."
	@which zsh && echo "zsh: available" || echo "zsh: not found"
	@which curl && echo "curl: available" || echo "curl: not found"
	@which file && echo "file: available" || echo "file: not found"
	@echo "Attempting package installation..."
	sudo guix install zsh fontconfig curl file grep python gcc-toolchain || echo "Package installation failed - container may not support package installation"
	@echo "If installation failed, packages may already be available or container may not support package installation"
else
	@echo "This target is only for Guix systems"
endif

all: setup-non-guix

setup-non-guix: setup-non-guix-links setup-starship setup-shellcheck setup-claude setup-uv setup-mise setup-agy setup-grok setup-yazi update-codex setup-herdr setup-ghostty setup-julia setup-bazel setup-glow setup-1password setup-sshd-for-ingress
	@if [ -z "$(RADICLE_SKIP)" ]; then bash bin/install-radicle.sh; fi
	@$(MAKE) --no-print-directory brew-summary
	@echo "==> experimental: check-cloud-dirs (non-blocking)"
	@$(MAKE) --no-print-directory check-cloud-dirs || echo "note: experimental check-cloud-dirs failed (non-blocking)"

# Homebrew belongs to the account that installed it; any other account on the
# same Mac can run what is installed but cannot install.  bin/brew-ensure
# installs what is missing when this account owns Homebrew, and otherwise
# records it and carries on; this prints the record, with the one command for
# the owner.  Silent when nothing is missing.
.PHONY: brew-summary check-brew-ensure-tests
brew-summary:
	@$(CURDIR)/bin/brew-ensure --summary
check-brew-ensure-tests:
	bash tests/brew/ensure-smoke.sh

# Someone who is not this repo's owner: their name, email, keys and who may
# SSH in, asked once and written outside the repo.  docs/NEW_PERSON.md.
.PHONY: setup-identity check-setup-identity-tests
setup-identity:
	@bash "$(CURDIR)/bin/setup-identity"
check-setup-identity-tests:
	bash tests/identity/setup-smoke.sh

.PHONY: setup-shellcheck check-shellcheck
setup-shellcheck:
	@if command -v shellcheck >/dev/null 2>&1; then \
	  echo "ShellCheck found ($$(command -v shellcheck))"; \
	elif [ "$(flavor)" = "$(FLAVOR_TERMUX)" ]; then \
	  pkg install -y shellcheck; \
	elif [ "$(os)" = "$(OS_MAC)" ]; then \
	  $(CURDIR)/bin/brew-ensure shellcheck; \
	elif [ "$(PACKAGE_MANAGER)" = "apt" ]; then \
	  sudo apt-get install -y shellcheck; \
	else \
	  echo "setup-shellcheck: no installer for $(os)/$(flavor); use Guix Home or install ShellCheck with this host's package manager" >&2; \
	  exit 1; \
	fi

check-shellcheck:
	@command -v shellcheck >/dev/null 2>&1 || { echo "ShellCheck missing; run make setup-shellcheck or make apply-guix-packages" >&2; exit 1; }
	@shellcheck --version | grep '^version:'

.PHONY: setup-machine register-machine check-register-machine
setup-machine:
	@bash "$(CURDIR)/bin/register-machine" --run
register-machine:
	@bash "$(CURDIR)/bin/register-machine"
check-register-machine:
	zsh tests/register/machine.zsh

# Install Starship prompt as part of bootstrap. The script is idempotent (skips
# when `starship` already runs) and installs via Homebrew on macOS, pkg on Termux,
# or the official installer to ~/.local/bin on Linux.
.PHONY: setup-starship
setup-starship:
	@bash bin/install-starship.sh

# glow (terminal Markdown reader) on hosts Guix Home does not manage (on Guix
# it is in home/common.scm and manifests/base.scm).  Idempotent; see
# bin/install-glow.sh for the per-platform choice.
.PHONY: setup-glow
setup-glow:
ifeq ($(os),$(OS_WINDOWS))
	@echo "Native Windows: install glow with 'winget install charmbracelet.glow'"
	@echo "(from WSL, run 'make setup-glow' in the WSL shell instead)"
else
	@bash bin/install-glow.sh
endif

# Install Claude Code as part of bootstrap. The script is idempotent (skips
# when `claude` already runs, including the legacy ~/.claude/local install)
# and handles the Guix System non-FHS case by running the unmodified binary
# through the Guix glibc loader; see bin/install-claude.sh for details.
# Native Windows has no bash, so just point at winget there.
.PHONY: setup-claude
setup-claude:
ifeq ($(os),$(OS_WINDOWS))
	@echo "Native Windows: install Claude Code with:"
	@echo "  winget install Anthropic.ClaudeCode"
	@echo "(from WSL, run 'make setup-claude' in the WSL shell instead)"
else ifeq ($(flavor),$(FLAVOR_TERMUX))
	@command -v claude >/dev/null 2>&1 && echo "  Claude Code found ($$(which claude))" || { \
		echo "  Termux: install Claude via npm:"; \
		echo "    pkg install nodejs-lts && npm install -g @anthropic-ai/claude-code"; \
	}
else
	@bash bin/install-claude.sh
endif

# Keep npm installs outside Guix's immutable store and update the existing local copy.
# Run by apply-guix-packages, apply-guix-desktop-gnome, update and
# setup-non-guix.  With no npm on PATH (a native host without Node) it skips
# with a hint instead of failing, so setup-non-guix carries on.
.PHONY: update-codex
update-codex:
	@command -v npm >/dev/null 2>&1 || { \
		echo "update-codex: npm not found; skipping Codex (install Node, then 'make update-codex')"; \
		exit 0; \
	}; \
	npm install --global --prefix "$$HOME/.local" @openai/codex@latest && \
	"$$HOME/.local/bin/codex" --version && \
	$(CURDIR)/bin/codex-defaults

# uv on hosts Guix Home does not manage (on Guix it is in %base-packages in
# home/common.scm).  Idempotent; see bin/install-uv.sh for the per-platform
# choice.  Native Windows gets winget, like setup-claude.
.PHONY: setup-uv
setup-uv:
ifeq ($(os),$(OS_WINDOWS))
	@echo "Native Windows: install uv with:"
	@echo "  winget install astral-sh.uv"
	@echo "(from WSL, run 'make setup-uv' in the WSL shell instead)"
else ifeq ($(flavor),$(FLAVOR_TERMUX))
	@echo "  Termux: uv has no native Android binary; use python3 -m pip instead"
else
	@bash bin/install-uv.sh
endif

# mise (per-directory node versions; replaced nvm + avn) everywhere it can
# work: brew on macOS, pkg on Termux, the official installer on other Linux
# (Guix on a foreign distro included).  Skipped on Guix System, where its
# downloaded node builds cannot run -- see bin/install-mise.sh.  Idempotent;
# also runs from apply-guix-packages/apply-guix-desktop-gnome, like setup-agy.
.PHONY: setup-mise
setup-mise:
ifeq ($(os),$(OS_WINDOWS))
	@echo "Native Windows: install mise with:"
	@echo "  winget install jdx.mise"
	@echo "(from WSL, run 'make setup-mise' in the WSL shell instead)"
else
	@bash bin/install-mise.sh
endif

# agy (Google's Antigravity CLI) everywhere: it is not packaged in Guix, so
# this also runs from apply-guix-packages/apply-guix-desktop-gnome/update, like setup-claude.
# Idempotent; bin/install-agy.sh skips the official installer's shell-profile
# edits and wraps the binary with the glibc loader on Guix System.
.PHONY: setup-agy
setup-agy:
ifeq ($(os),$(OS_WINDOWS))
	@echo "Native Windows: install agy from PowerShell with:"
	@echo "  irm https://antigravity.google/cli/install.ps1 | iex"
	@echo "(from WSL, run 'make setup-agy' in the WSL shell instead)"
else ifeq ($(flavor),$(FLAVOR_TERMUX))
	@command -v agy >/dev/null 2>&1 && echo "  agy found ($$(which agy))" || \
		echo "  Termux: agy has no native Android binary"
else
	@bash bin/install-agy.sh
endif

# grok (xAI's Grok Build CLI) everywhere: it is not packaged in Guix, so this
# also runs from apply-guix-packages/apply-guix-desktop-gnome/update, like setup-agy.  Idempotent;
# bin/install-grok.sh keeps the official ~/.grok layout but skips the
# official installer's shell-profile edits, asks the kernel (not uname) for
# the architecture, and checks the download against the release bucket's MD5.
.PHONY: setup-grok
setup-grok:
ifeq ($(os),$(OS_WINDOWS))
	@echo "Native Windows: install grok from Git Bash (Git for Windows / MSYS2) with:"
	@echo "  curl -fsSL https://x.ai/cli/install.sh | bash"
	@echo "(from WSL, run 'make setup-grok' in the WSL shell instead)"
else ifeq ($(flavor),$(FLAVOR_TERMUX))
	@command -v grok >/dev/null 2>&1 && echo "  grok found ($$(which grok))" || \
		echo "  Termux: grok is not installed here (its Linux build is untested on Android)"
else
	@bash bin/install-grok.sh
endif

# herdr (AI agent multiplexer) everywhere: it is not packaged in Guix, so
# this also runs from apply-guix-packages/apply-guix-desktop-gnome/update, like setup-claude and setup-agy.
# Idempotent; bin/install-herdr.sh installs via Homebrew on macOS or the official
# installer into ~/.local/bin.
.PHONY: setup-herdr
setup-herdr:
ifeq ($(os),$(OS_WINDOWS))
	@echo "Native Windows: install herdr from PowerShell with:"
	@echo "  powershell -ExecutionPolicy Bypass -c \"irm https://herdr.dev/install.ps1 | iex\""
	@echo "(from WSL, run 'make setup-herdr' in the WSL shell instead)"
else ifeq ($(flavor),$(FLAVOR_TERMUX))
	@command -v herdr >/dev/null 2>&1 && echo "  herdr found ($$(which herdr))" || \
		echo "  Termux: herdr has no native Android binary (work from your phone via SSH)"
else
	@bash bin/install-herdr.sh
endif

# Julia (via juliaup) everywhere: Guix's packaged `julia` is stuck on 1.8.5, so
# this also runs from apply-guix-packages/apply-guix-desktop-gnome/update alongside setup-non-guix.
# Idempotent; bin/install-julia.sh installs via Homebrew on macOS or the official
# juliaup installer into ~/.juliaup/bin (linked into ~/.local/bin).
.PHONY: setup-julia
setup-julia:
ifeq ($(os),$(OS_WINDOWS))
	@echo "Native Windows: install Julia (via juliaup) with:"
	@echo "  winget install Julialang.Juliaup"
	@echo "(from WSL, run 'make setup-julia' in the WSL shell instead)"
else ifeq ($(flavor),$(FLAVOR_TERMUX))
	@command -v julia >/dev/null 2>&1 && echo "  julia found ($$(which julia))" || \
		echo "  Termux: juliaup has no official Android binary (work from your phone via SSH)"
else
	@bash bin/install-julia.sh
endif

# bazel everywhere, as bazelisk: Guix does not package Bazel, so this also
# runs from apply-guix-packages/apply-guix-desktop-gnome/update, like setup-herdr.  Idempotent;
# bin/install-bazel.sh uses Homebrew on macOS and the checksummed release
# binary in ~/.local/bin on Linux.
.PHONY: setup-bazel
setup-bazel:
ifeq ($(os),$(OS_WINDOWS))
	@echo "Native Windows: install bazel with 'winget install Bazel.Bazelisk'"
	@echo "(from WSL, run 'make setup-bazel' in the WSL shell instead)"
else ifeq ($(flavor),$(FLAVOR_TERMUX))
	@echo "  Termux: bazel has no Android host build (build on another machine over SSH)"
else
	@bash bin/install-bazel.sh
endif

# Login shell: zsh from /etc/shells, installing the distro's zsh when only
# Guix's is present (popowl, 2026-12-14: every new terminal started bash).
# Guix System declares it in system/*.scm instead; orb-guix (a container
# on the Mac) is left as it is.  Run by
# setup-non-guix-links, apply-guix-packages and
# apply-guix-desktop-gnome.  Never fails the caller.
.PHONY: setup-login-shell check-login-shell
setup-login-shell:
ifeq ($(flavor),orbstack)
	@echo "==> login shell: orb-guix is a container; leaving it as it is"
else
	@$(CURDIR)/bin/setup-login-shell
endif
check-login-shell:
	@$(CURDIR)/bin/setup-login-shell --check

.PHONY: check-login-shell-tests
check-login-shell-tests:
	@bash "$(CURDIR)/tests/login-shell/smoke.sh"

# Ghostty terminal emulator (Homebrew cask on macOS; apt, else snap, on a
# Linux desktop)
.PHONY: setup-ghostty
setup-ghostty:
ifeq ($(os),$(OS_WINDOWS))
	@echo "Native Windows: Ghostty is not currently supported natively on Windows"
else
	@bash bin/install-ghostty.sh
endif

# 1Password desktop app via Flatpak on Linux (matches `1p` / `1pv` aliases in .wayland.zshenv)
.PHONY: setup-1password
setup-1password:
ifeq ($(os),$(OS_WINDOWS))
	@echo "Native Windows: install 1Password via winget ('winget install AgileBits.1Password')"
else ifeq ($(flavor),$(FLAVOR_TERMUX))
	@echo "  Termux: Flatpak is not supported on Android; skipping 1Password"
else
	@bash bin/install-1password.sh
endif

# Yazi everywhere: Homebrew (with its media stack) on macOS, the static
# GitHub release into ~/.local/bin on Linux -- Guix does not package it, so
# this also runs from apply-guix-packages/apply-guix-desktop-gnome/update,
# like setup-grok.  The Linux preview helpers (ffmpeg, 7zip, chafa, ...) are
# in %base-packages; bin/install-yazi.sh names any that are missing.
.PHONY: setup-yazi
setup-yazi:
ifeq ($(os),$(OS_WINDOWS))
	@echo "Native Windows: install yazi with 'winget install sxyazi.yazi'"
else
	@bash bin/install-yazi.sh
endif

# We're going to insist we're in this directory so we can run commands from here
dot_file_root_dir := $(wildcard ~/dot_files)
current_dir := $(shell $(PWD_CMD))

# Refuse, rather than warn, when Guix Home already owns this account's dotfiles.
#
# The two setups claim overlapping paths (.zshenv, .aliases, .mg,
# .wayland.zshenv, bin), so the one that ran last simply wins.  .zshenv is the
# sharpest case: under guix it is a two-line stub that sets ZDOTDIR to
# ~/.config/zsh, where the real .zshrc/.zprofile live, so overwriting it cuts
# off the ENTIRE guix zsh setup, not one file.  What makes all of this worth an
# abort instead of a notice is that the two kinds of link MEAN different things:
#
#   native:  ~/.aliases -> ~/dot_files/.aliases       live; edit, open a shell
#   guix:    ~/.aliases -> /gnu/store/...-aliases     read-only SNAPSHOT
#
# Going guix -> native is therefore not a visible break; it is a silent revert
# to whatever the store snapshot predates, and the failure shows up later as
# "my edit did nothing" with no obvious cause.  A warning printed among the
# dozens of lines setup-non-guix-links emits would not be read in time to matter.
#
# ~/.guix-home is the right probe: `guix home reconfigure' creates it as the
# symlink to the activated generation, so it exists if and only if a home
# generation has actually been activated for this user.  Merely having the guix
# BINARY installed (as on a box where guix is being trialled) does not create
# it, which is exactly the distinction we want -- trialling guix should not
# lock you out of the native path.
guard-non-guix-over-guix:
	@if [ -e "$$HOME/.guix-home" ] && [ -z "$(FORCE_NATIVE)" ]; then \
	  echo ""; \
	  echo "  *** refusing to run setup-non-guix-links: Guix Home owns this account ***"; \
	  echo "  $$HOME/.guix-home exists, so a home generation is active and already"; \
	  echo "  owns .zshenv (and through ZDOTDIR, ~/.config/zsh), .aliases, .mg,"; \
	  echo "  .mrconfig, .wayland.zshenv and bin."; \
	  echo "  Overwriting them with native symlinks would revert your shell to"; \
	  echo "  whatever the store snapshot holds, silently."; \
	  echo ""; \
	  echo "  To change dotfiles, edit the repo and run:  make apply-guix-packages"; \
	  echo "  To see who owns what right now:             make check-home-ownership"; \
	  echo "  To go native anyway (you will want to remove the guix home first):"; \
	  echo "                                              make setup-non-guix-links FORCE_NATIVE=1"; \
	  echo ""; \
	  exit 1; \
	fi

# Refuse, too, in an account that has not said who is using it: without
# bin/setup-identity, anyone but the owner would end up committing under the
# owner's name and with the owner's SSH key authorized to log in.  The owner
# is recognized without being asked; bin/check-identity says how, and what
# the stop prints.  After guard-non-guix-over-guix, before anything is linked.
.PHONY: guard-identity
guard-identity:
	@$(CURDIR)/bin/check-identity "$(CURDIR)"

setup-non-guix-links: warn-dotfiles-home guard-non-guix-over-guix guard-identity
	@echo OS detected as $(os) $(arch)
	@echo ------------------------------
ifneq ("","$(unix_family)")
# we're in Unix land
# On OrbStack, we allow running from /Users if it looks like the right place
ifeq ($(flavor),orbstack)
	@if [[ "$(current_dir)" == /Users/* ]] && [[ "$(current_dir)" == */dot_files ]]; then \
		echo "OrbStack: Running from $(current_dir)"; \
	elif [ "$(current_dir)" != "$(dot_file_root_dir)" ]; then \
		if [ -z "$(dot_file_root_dir)" ]; then \
			echo "dot_file_root_dir did not resolve. We will continue as if you are root in WSL"; \
		else \
			echo "You should be in the $(dot_file_root_dir) directory to run this command"; \
			exit 1; \
		fi; \
	fi
else
ifneq ("$(current_dir)","$(dot_file_root_dir)")
ifeq (,$(dot_file_root_dir))
	@echo dot_file_root_dir did not resolve. We will continue as if you are root in WSL
else
	@echo You should be in the $(dot_file_root_dir) directory to run this command
	@echo You should be in the ~/dot_files directory to run this command
	exit 1
endif	
endif
endif
ifeq ($(flavor), $(FLAVOR_WSL))
	@echo We are in WSL ... NOTE MUST run make as sudo ... run `make wsl` to remind yourself how
	apt install autojump fontconfig

# this will fix error
# bash: warning: setlocale: LC_ALL: cannot change locale (en_US.UTF-8)
	$(MAKE) --no-print-directory setup-locale
	./install_fonts_wsl.sh

endif
ifeq ("$(os)","$(OS_LINUX)")
# you already installed git to get this far
ifeq ($(PACKAGE_MANAGER),apt)
	sudo apt-get update && sudo apt-get dist-upgrade -y
	@# mg rides along on this line rather than getting its own: unlike fastfetch
	@# below it has been in Debian/Ubuntu for years, so there is no fallback to
	@# arrange and no reason to let it fail separately.  It belongs on the apt
	@# path at all because setup-non-guix-links installs ~/.mg on EVERY platform, and a
	@# startup file for an editor that is not there is just a dangling symlink.
	@# The guix side gets mg from manifests/base.scm and home/common.scm.
	@# myrepos (mr) rides along for the same reason: ~/.mrconfig is linked on
	@# every platform (see docs/MYREPOS.md); guix gets it from home/common.scm.
	sudo apt-get install build-essential cmake curl file mg myrepos tmux autojump ripgrep fzf fd-find direnv rclone moreutils -y
	@# Debian/Ubuntu packages fd-find as `fdfind'; expose `fd' in ~/.local/bin.
	@mkdir -p "$$HOME/.local/bin" && [ -e "$$HOME/.local/bin/fd" ] || ln -s "$$(command -v fdfind)" "$$HOME/.local/bin/fd"
	@# eza is in Ubuntu 24.04+ (noble) but absent from older Debian/Ubuntu.
	sudo apt-get install eza -y || true
	@# fastfetch is not packaged before Ubuntu 24.04, so ask for it but fall
	@# back to neofetch; .aliases defines a fastfetch shim when only neofetch
	@# is present, so the command name is the same on every machine.
	sudo apt-get install fastfetch -y || sudo apt-get install neofetch -y
	sudo apt install zsh -y && echo "Let's keep going!" || echo seems like you might have the latest version of zsh already
else ifeq ($(PACKAGE_MANAGER),pkg)
	@echo "Detected Termux pkg package manager - installing required packages"
	pkg update -y
	pkg install -y openssh zsh git tmux fzf curl file make mg python
	pkg install -y cmake myrepos fastfetch starship gnupg coreutils || true
else ifeq ($(PACKAGE_MANAGER),guix)
	@echo "Detected Guix package manager - installing required packages"
	@echo "Installing zsh, fontconfig, curl, file, gcc-toolchain..."
	@echo "Checking what packages are already available..."
	@which zsh && echo "✓ zsh: available" || echo "✗ zsh: not found"
	@which curl && echo "✓ curl: available" || echo "✗ curl: not found"
	@which file && echo "✓ file: available" || echo "✗ file: not found"
	@echo "Attempting to install missing packages..."
	@which zsh && which curl && which file && which grep && which python3 && echo "All core packages available - skipping installation" || { \
		echo "Some packages missing - attempting installation..."; \
		echo "If this fails, try: sudo make guix-root-install"; \
		guix install zsh cmake fontconfig curl file grep python gcc-toolchain || echo "Package installation failed - continuing anyway"; \
	}
	@echo "Installing starship prompt..."
	@echo "Using curl from Guix profile..."
	@~/.guix-profile/bin/curl -sS https://starship.rs/install.sh | sh || echo "Starship installation failed"
	@echo "Verifying zsh installation..."
	@which zsh || echo "WARNING: zsh installation may have failed"
else ifeq ($(PACKAGE_MANAGER),yum)
	sudo yum update -y
	sudo yum groupinstall -y "Development Tools"
	sudo yum install -y cmake curl file zsh
else ifeq ($(PACKAGE_MANAGER),pacman)
	sudo pacman -Syu --noconfirm
	sudo pacman -S --noconfirm base-devel cmake curl file zsh
else
	@echo "Unknown package manager: $(PACKAGE_MANAGER)"
	@echo "Please install build tools, curl, file, and zsh manually"
endif
endif
# Nerd Font install, macOS only -- Linux gets it from Guix Home.
ifeq ("$(os)","$(OS_MAC)")
	@# Every Homebrew step here goes through bin/brew-ensure: it skips what is
	@# installed, installs the rest when this account owns Homebrew, and in any
	@# other account (a second user on the same Mac) records what is missing
	@# and carries on, so the links below are still made.  `make brew-summary'
	@# (the end of setup-non-guix) prints the record.
	@$(CURDIR)/bin/brew-ensure --cask $(NERD_FONT_CASK)
	@# Ghostty terminal emulator (macOS cask)
	@[ -d /Applications/Ghostty.app ] || $(CURDIR)/bin/brew-ensure --cask ghostty
	@# myrepos: `mr status/update/push' across every repo in ~/.mrconfig.
	@# Homebrew names the formula after the command.  Linux gets it from
	@# home/common.scm (guix) or the apt line above.
	@command -v mr > /dev/null 2>&1 || $(CURDIR)/bin/brew-ensure mr
	@# starship prompt: without it .zshrc.starship falls back to a plain
	@# prompt and nags on every shell.  Linux gets it from Guix Home (or the
	@# curl installer above); macOS only from here.
	@command -v starship > /dev/null 2>&1 || bash bin/install-starship.sh
	@# herdr: AI agent multiplexer.  The script takes Homebrew when this account
	@# owns it and the official installer into ~/.local/bin otherwise.
	@bash bin/install-herdr.sh
	@# julia (via juliaup): Homebrew formula + default release channel.
	@command -v julia > /dev/null 2>&1 || bash bin/install-julia.sh
	@# Install Yazi and its media-handling stack
	@$(CURDIR)/bin/brew-ensure yazi ffmpeg sevenzip jq poppler fd ripgrep fzf zoxide imagemagick
	@# Core CLI parity with Linux/Guix (%base-packages)
	@$(CURDIR)/bin/brew-ensure tmux autojump direnv moreutils eza bat
	@# zsh completions: compinit refuses a group-writable dir in fpath or any
	@# of its parents ("insecure directories, run compaudit") and stops to ask
	@# on every new shell.  /opt/homebrew/share, the parent of Homebrew's
	@# zsh-completions dir, ends up g+w whenever brew ran under a 002 umask.
	@# This is Homebrew's documented fix; a no-op when already clean.  Only
	@# the account that owns Homebrew can do it, so any other account skips it.
	@if $(CURDIR)/bin/brew-ensure --mine; then chmod -R go-w "$$(brew --prefix)/share"; fi
	@# gpg-agent.conf is RENDERED from gnupg/gpg-agent.mac.conf, not linked, so
	@# a template change reaches this Mac only when setup-gnupg runs. Nothing
	@# ran it from 2026-09-28 to 2026-11-30, and the SSH key kept a 1 h cache
	@# against the template's 16 h. A no-op when the file is current; when it
	@# is not, it re-renders and restarts gpg-agent (one passphrase prompt).
	@# check-gpg reports the same drift between runs of this target.
	@$(MAKE) --no-print-directory setup-gnupg
endif
	@echo "Skipping oh-my-zsh installation - using starship instead"
	@# zsh as the login shell, from /etc/shells only (bin/setup-login-shell).
	@$(CURDIR)/bin/setup-login-shell

	@$(CURDIR)/bin/link-dotfile ~/dot_files/.zshrc.starship ~/.zshrc
	@$(CURDIR)/bin/link-dotfile ~/dot_files/.aliases ~/.aliases
	@$(CURDIR)/bin/link-dotfile ~/dot_files/.tmux.conf ~/.tmux.conf
	@# Bazel memory/CPU limits (Guix Home deploys it on Linux via home/common.scm)
	@$(CURDIR)/bin/link-dotfile ~/dot_files/bazel/bazelrc ~/.bazelrc
	@# Starship prompt config (Guix Home deploys it on Linux via home/common.scm)
	@mkdir -p ~/.config
	@$(CURDIR)/bin/link-dotfile ~/dot_files/starship/starship.toml ~/.config/starship.toml
	@mkdir -p ~/.config/herdr
	@$(CURDIR)/bin/link-dotfile ~/dot_files/herdr/config.toml ~/.config/herdr/config.toml
ifeq ($(UNAME_S),Darwin)
	@# Herdr on macOS reads its config from Application Support, not ~/.config
	@mkdir -p ~/Library/Application\ Support/herdr
	@$(CURDIR)/bin/link-dotfile ~/dot_files/herdr/config.toml ~/Library/Application\ Support/herdr/config.toml
endif
	@# Global Claude Code instructions.  Guix Home copies this file at
	@# activation (home/common.scm: /memory writes it, so no store link);
	@# natively a link into the repo works and keeps /memory edits visible
	@# in the claude/ submodule's git status.
	@mkdir -p ~/.claude
	@$(CURDIR)/bin/link-dotfile ~/dot_files/claude/CLAUDE.md ~/.claude/CLAUDE.md
	@# Global Codex and Gemini instructions (the same rules as claude/CLAUDE.md,
	@# where they apply).  Guix Home links these through the codex and gemini
	@# layers (home/common.scm).
	@mkdir -p ~/.codex ~/.gemini
	@$(CURDIR)/bin/link-dotfile ~/dot_files/codex/AGENTS.md ~/.codex/AGENTS.md
	@$(CURDIR)/bin/link-dotfile ~/dot_files/gemini/GEMINI.md ~/.gemini/GEMINI.md
	@# Codex writes its own config.toml, so merge the repo's keys in rather
	@# than linking it (Guix Home does the same at activation)
	$(CURDIR)/bin/codex-defaults
	@$(CURDIR)/bin/setup-codex-skills "$(CURDIR)"
	@# Worktree-cleanup grants.  Same merge the Guix activation runs.
	$(CURDIR)/bin/agent-permissions
	@# Shared Claude skills: one ~/.claude/skills/<name> link per claude/skills
	@# directory, as the Guix activation does (home/common.scm)
	@$(CURDIR)/bin/setup-claude-skill-links "$(CURDIR)"
	@# Gemini/Antigravity config: hooks, scripts, and skills (gemini/skills + shared claude/skills)
	@$(CURDIR)/bin/setup-gemini-links "$(CURDIR)"
	@# Ghostty config: ssh sends a TERM every remote host knows (see the file)
	@mkdir -p ~/.config/ghostty
	@$(CURDIR)/bin/link-dotfile ~/dot_files/ghostty/config ~/.config/ghostty/config
	@# Yazi keymap config
	@mkdir -p ~/.config/yazi
	@if [ -f ~/dot_files/yazi/keymap.toml ]; then \
		$(CURDIR)/bin/link-dotfile ~/dot_files/yazi/keymap.toml ~/.config/yazi/keymap.toml; \
	fi

	@# ~/.zprofile used to be a hand-maintained copy that also sourced
	@# ~/.bash_profile and ~/.zshrc (so every rc ran twice on macOS) and held
	@# API keys.  Secrets now live in ~/.secrets.env; the rest is in
	@# .mac.zshenv.  A login shell's PATH repair lives in this file.
	@$(CURDIR)/bin/link-dotfile ~/dot_files/.zprofile ~/.zprofile
	@$(CURDIR)/bin/link-dotfile ~/dot_files/.shared.zshenv ~/.shared.zshenv
	@$(CURDIR)/bin/link-dotfile ~/dot_files/.shared.zshrc ~/.shared.zshrc
	@# mg's startup file. Sets backup-to-home-directory so mg's foo~ backups land
	@# in ~/.mg.d instead of beside the file being edited.
	@$(CURDIR)/bin/link-dotfile ~/dot_files/.mg ~/.mg
	@# myrepos config: which repos `mr update' / `mr push' walk.  Host-only
	@# repos go in ~/.mrconfig.local (see the include in .mrconfig).
	@$(CURDIR)/bin/link-dotfile ~/dot_files/.mrconfig ~/.mrconfig
	@if [ ! -f "$(CURDIR)/.$(os).zshenv" ]; then \
	  echo "NOTE: no .$(os).zshenv in this repo; leaving ~/.zshenv alone"; \
	elif [ -e ~/.zshenv ] && [ ! -L ~/.zshenv ]; then \
	  echo "NOTE: ~/.zshenv is a real file, not a symlink. Move it aside, then run make setup-non-guix-links again."; \
	else \
	  $(CURDIR)/bin/link-dotfile "$(CURDIR)/.$(os).zshenv" ~/.zshenv; \
	fi
ifeq ("$(os)","$(OS_LINUX)")
	@$(CURDIR)/bin/link-dotfile ~/dot_files/.wayland.zshenv ~/.wayland.zshenv
ifeq ($(flavor),$(FLAVOR_TERMUX))
	@mkdir -p ~/.termux
	@z=$$($(CURDIR)/bin/zefr where home 2>/dev/null); \
	if [ -n "$$z" ] && [ -f "$$z/termux/termux.properties" ]; then \
		cmp -s "$$z/termux/termux.properties" ~/.termux/termux.properties 2>/dev/null || { \
			cp -f "$$z/termux/termux.properties" ~/.termux/termux.properties; \
			echo "installed ~/.termux/termux.properties"; \
		}; \
	fi; \
	if [ -n "$$z" ] && [ -f "$$z/termux/CascadiaMonoNF-Regular-patched.ttf" ]; then \
		cmp -s "$$z/termux/CascadiaMonoNF-Regular-patched.ttf" ~/.termux/font.ttf 2>/dev/null || { \
			cp -f "$$z/termux/CascadiaMonoNF-Regular-patched.ttf" ~/.termux/font.ttf; \
			echo "installed ~/.termux/font.ttf (Cascadia Mono NF + mode line glyphs)"; \
		}; \
	fi; \
	[ -n "$$z" ] || echo "no zefr checkout: the Termux font and extra keys come from it (mr-clone zefr; bin/zefr link)"
	@command -v termux-reload-settings >/dev/null 2>&1 && termux-reload-settings || true
endif
endif
	@mkdir -p ~/dot_files/bin
	@sh bin/setup-bitbucket-ssh
	@sh bin/setup-github-ssh
	@sh bin/setup-ssh-identities
	@if [ -d "$$HOME/bin" ] && [ ! -L "$$HOME/bin" ]; then \
		echo "NOTE: ~/bin is a directory, not a symlink. Move or merge scripts into ~/dot_files/bin/, remove ~/bin, then run make setup-non-guix-links again."; \
	else \
		$(CURDIR)/bin/link-dotfile ~/dot_files/bin ~/bin || true; \
	fi

	@if [ -d "$$HOME/.ipython" ] && [ ! -L "$$HOME/.ipython" ]; then \
		echo "NOTE: ~/.ipython is a directory, not a symlink. Move config to ~/dot_files/.ipython/, remove ~/.ipython, then run make setup-non-guix-links again."; \
	else \
		$(CURDIR)/bin/link-dotfile ~/dot_files/.ipython ~/.ipython || true; \
	fi

	@if [ -e ~/.HOME ]; then \
		echo "Already set up for HOME (~/.HOME exists)"; \
	elif [ -e ~/.WORK ]; then \
		echo "Already set up for WORK (~/.WORK exists)"; \
	elif $(CAN_PROMPT); then \
		./unix_work_or_home.sh; \
	else \
		echo "Non-interactive mode: defaulting to HOME setup"; \
		echo "See ~/.aliases for the use of this file" > ~/.HOME && echo "You are now set up for HOME"; \
	fi

else ifeq ($(os),$(OS_WINDOWS))
# TODO: check current dir here too
# MS also has a junction link type
# possibly try powershell here
	@echo Nothing set up for Windows, yet. Use WSL (Windows Subsystem for Linux) instead.
else
	@echo OS not recognized
endif

ifneq ("","$(unix_family)")
# Unix again
ifeq ("$flavor",$(FLAVOR_WSL))
	$(eval emacs_flag := wsl) # eval ensures that emacs_flag is set properly within the recipe scope
else ifeq ($(flavor),$(FLAVOR_TERMUX))
	$(eval emacs_flag := termux)
else
	$(eval emacs_flag := "$(os)")
endif
	@ZSH_CMD=""; \
	ZSH_DIR=""; \
	EXTRA_PATHS=""; \
	if command -v zsh >/dev/null 2>&1; then \
		ZSH_CMD=$$(command -v zsh); \
	elif [ -f ~/.guix-profile/bin/zsh ]; then \
		ZSH_CMD=~/.guix-profile/bin/zsh; \
		ZSH_DIR=~/.guix-profile/bin; \
	elif [ -f ~/.config/guix/current/bin/zsh ]; then \
		ZSH_CMD=~/.config/guix/current/bin/zsh; \
		ZSH_DIR=~/.config/guix/current/bin; \
	else \
		for zsh_path in /gnu/store/*zsh*/bin/zsh /gnu/store/*/bin/zsh; do \
			if [ -f "$$zsh_path" ] && [ -x "$$zsh_path" ]; then \
				ZSH_CMD="$$zsh_path"; \
				ZSH_DIR=$$(dirname "$$zsh_path"); \
				break; \
			fi; \
		done; \
	fi; \
	if [ -n "$$ZSH_CMD" ] && [ -x "$$ZSH_CMD" ]; then \
		echo "Installing Emacs with zsh (found at: $$ZSH_CMD)..."; \
		GUIX_BIN=""; \
		if command -v guix >/dev/null 2>&1; then \
			GUIX_BIN=guix; \
		elif [ -f /gnu/store/c5591aalxj45nmfzf0srb83ljpmlv32f-profile/bin/guix ]; then \
			GUIX_BIN=/gnu/store/c5591aalxj45nmfzf0srb83ljpmlv32f-profile/bin/guix; \
		fi; \
		for tool in git fc-cache rm wget; do \
			tool_found=0; \
			tool_search_paths=""; \
			if [ "$$tool" = "rm" ]; then \
				tool_search_paths="/gnu/store/*coreutils*/bin/rm /gnu/store/*rm*/bin/rm /gnu/store/*/bin/rm"; \
			else \
				tool_search_paths="/gnu/store/*$$tool*/bin/$$tool /gnu/store/*/bin/$$tool"; \
			fi; \
			for tool_path in $$tool_search_paths; do \
				if [ -f "$$tool_path" ] && [ -x "$$tool_path" ]; then \
					tool_dir=$$(dirname "$$tool_path"); \
					EXTRA_PATHS="$$EXTRA_PATHS:$$tool_dir"; \
					tool_found=1; \
					break; \
				fi; \
			done; \
			if [ $$tool_found -eq 0 ] && [ -n "$$GUIX_BIN" ] && [ "$$tool" = "git" ]; then \
				echo "git not found in store, attempting to build..."; \
				git_build_output=$$($$GUIX_BIN build git 2>&1); \
				for git_path in $$git_build_output; do \
					if [ -d "$$git_path" ] && [ -f "$$git_path/bin/git" ]; then \
						case "$$git_path" in \
							*credential*|*send-email*|*subtree*|*svn*|*gui*) \
								continue ;; \
							*) \
								EXTRA_PATHS="$$EXTRA_PATHS:$$git_path/bin"; \
								echo "✓ git found at $$git_path/bin"; \
								break 2 ;; \
						esac; \
					fi; \
				done; \
			fi; \
		done; \
		if [ -n "$$ZSH_DIR" ]; then \
			FINAL_PATH="$$ZSH_DIR$$EXTRA_PATHS:$$PATH"; \
		else \
			FINAL_PATH="$$EXTRA_PATHS:$$PATH"; \
		fi; \
		PATH="$$FINAL_PATH" GIT_SSL_NO_VERIFY=1 $$ZSH_CMD ./install_emacs.zsh --$(emacs_flag) $(if $(EMACS_FORCE),--force); \
	else \
		echo "⚠️  zsh not available - skipping Emacs installation"; \
		echo "   The install_emacs.zsh script requires zsh."; \
		echo "   Install zsh first (e.g., via Guix: guix install zsh), then run: make setup-non-guix"; \
		echo "   Or install Emacs manually if needed."; \
	fi
endif
	@git submodule update --init remindme/private 2>/dev/null || true

.PHONY: guix-config apply-guix-packages-guix-desktop submodule-update submodule-pull submodule-push
.PHONY: submodule-publish claude-publish remindme-publish espanso-sync-from-cloud
guix-config:
	@echo "====================================================================="
	@echo "Creating Guix Home configuration structure in ~/guix-config"
	@echo "====================================================================="
	@if [ -d ~/guix-config ]; then \
		echo "Directory ~/guix-config already exists."; \
		if [ -f ~/guix-config/channels.scm ]; then \
			echo "Found existing channels.scm - will preserve it."; \
		fi; \
		read -p "Continue and populate directory? [y/N] " -n 1 -r; \
		echo; \
		if [[ ! $$REPLY =~ ^[Yy]$$ ]]; then \
			echo "Aborted."; \
			exit 1; \
		fi; \
	else \
		echo "Creating new ~/guix-config directory..."; \
		mkdir -p ~/guix-config; \
	fi
	@echo ""
	@echo "Creating directory structure..."
	mkdir -p ~/guix-config/home/langs
	mkdir -p ~/guix-config/manifests
	mkdir -p ~/guix-config/templates
	@echo ""
	@if [ ! -f ~/guix-config/channels.scm ]; then \
		echo "Creating channels.scm with current Guix commit..."; \
		echo "(list (channel" > ~/guix-config/channels.scm; \
		echo "        (name 'guix)" >> ~/guix-config/channels.scm; \
		echo "        (url \"https://codeberg.org/guix/guix\")" >> ~/guix-config/channels.scm; \
		echo "        (branch \"master\")" >> ~/guix-config/channels.scm; \
		echo "        (introduction" >> ~/guix-config/channels.scm; \
		echo "          (make-channel-introduction" >> ~/guix-config/channels.scm; \
		echo "            \"9edb3f66fd807b096b48283debdcddccfea34bad\"" >> ~/guix-config/channels.scm; \
		echo "            (openpgp-fingerprint" >> ~/guix-config/channels.scm; \
		echo "              \"BBB0 2DDF 2CEA F6A8 0D1D  E643 A2A0 6DF2 A33A 54FA\")))))" >> ~/guix-config/channels.scm; \
	else \
		echo "Preserving existing channels.scm"; \
	fi
	@echo ""
	@echo "Creating home/base.scm (minimal configuration)..."
	@echo "(use-modules (gnu home)" > ~/guix-config/home/base.scm
	@echo "             (gnu packages)" >> ~/guix-config/home/base.scm
	@echo "             (gnu services)" >> ~/guix-config/home/base.scm
	@echo "             (gnu home services shells)" >> ~/guix-config/home/base.scm
	@echo "             (guix gexp))" >> ~/guix-config/home/base.scm
	@echo "" >> ~/guix-config/home/base.scm
	@echo "(home-environment" >> ~/guix-config/home/base.scm
	@echo "  (packages (specifications->manifest" >> ~/guix-config/home/base.scm
	@echo "    '(\"zsh\"" >> ~/guix-config/home/base.scm
	@echo "      \"git\"" >> ~/guix-config/home/base.scm
	@echo "      \"ripgrep\"" >> ~/guix-config/home/base.scm
	@echo "      \"bat\"" >> ~/guix-config/home/base.scm
	@echo "      \"starship\")))" >> ~/guix-config/home/base.scm
	@echo "  (services" >> ~/guix-config/home/base.scm
	@echo "    (list" >> ~/guix-config/home/base.scm
	@echo "     (service home-zsh-service-type" >> ~/guix-config/home/base.scm
	@echo "              (home-zsh-configuration" >> ~/guix-config/home/base.scm
	@echo "               (zshrc '(\"eval \\\"\$$(starship init zsh)\\\"\"" >> ~/guix-config/home/base.scm
	@echo "                       \"alias ll='ls -lah'\")))))))" >> ~/guix-config/home/base.scm
	@echo ""
	@echo "Creating home/devtools.scm..."
	@echo "(use-modules (gnu packages))" > ~/guix-config/home/devtools.scm
	@echo "" >> ~/guix-config/home/devtools.scm
	@echo "(specifications->manifest" >> ~/guix-config/home/devtools.scm
	@echo "  '(\"eza\"" >> ~/guix-config/home/devtools.scm
	@echo "    \"fd\"" >> ~/guix-config/home/devtools.scm
	@echo "    \"zoxide\"" >> ~/guix-config/home/devtools.scm
	@echo "    \"fzf\"" >> ~/guix-config/home/devtools.scm
	@echo "    \"delta\"" >> ~/guix-config/home/devtools.scm
	@echo "    \"direnv\"))" >> ~/guix-config/home/devtools.scm
	@echo ""
	@echo "Creating templates/python.envrc..."
	@echo "# Auto-activate Guix shell + UV venv" > ~/guix-config/templates/python.envrc
	@echo "use guix python python-pip" >> ~/guix-config/templates/python.envrc
	@echo "layout uv" >> ~/guix-config/templates/python.envrc
	@echo ""
	@echo "Creating templates/haskell.envrc..."
	@echo "# Auto-activate Guix shell for Haskell" > ~/guix-config/templates/haskell.envrc
	@echo "use guix ghc ghc-cabal-install" >> ~/guix-config/templates/haskell.envrc
	@echo ""
	@echo "Creating Makefile in ~/guix-config..."
	@echo ".PHONY: apply-guix-packages update rollback clean" > ~/guix-config/Makefile
	@echo "" >> ~/guix-config/Makefile
	@echo "apply:" >> ~/guix-config/Makefile
	@echo "	guix pull --channels=channels.scm" >> ~/guix-config/Makefile
	@echo "	guix home reconfigure home/base.scm" >> ~/guix-config/Makefile
	@echo "" >> ~/guix-config/Makefile
	@echo "update:" >> ~/guix-config/Makefile
	@echo "	guix pull" >> ~/guix-config/Makefile
	@echo "	guix describe --format=channels > channels.scm" >> ~/guix-config/Makefile
	@echo "" >> ~/guix-config/Makefile
	@echo "rollback:" >> ~/guix-config/Makefile
	@echo "	guix home roll-back" >> ~/guix-config/Makefile
	@echo "" >> ~/guix-config/Makefile
	@echo "clean:" >> ~/guix-config/Makefile
	@echo "	guix home delete-generations 30d" >> ~/guix-config/Makefile
	@echo "	guix gc" >> ~/guix-config/Makefile
	@echo ""
	@echo "Creating .gitignore in ~/guix-config..."
	@echo "# Generated by Guix Home" > ~/guix-config/.gitignore
	@echo ".guix-profile" >> ~/guix-config/.gitignore
	@echo ".guix-home" >> ~/guix-config/.gitignore
	@echo "" >> ~/guix-config/.gitignore
	@echo "# Per-project Guix profiles" >> ~/guix-config/.gitignore
	@echo ".guix-profile/" >> ~/guix-config/.gitignore
	@echo "manifest-derived.scm" >> ~/guix-config/.gitignore
	@echo ""
	@echo "Creating README.md in ~/guix-config..."
	@echo "# Guix Home Configuration" > ~/guix-config/README.md
	@echo "" >> ~/guix-config/README.md
	@echo "Declarative home environment configuration using GNU Guix." >> ~/guix-config/README.md
	@echo "" >> ~/guix-config/README.md
	@echo "## Quick Start" >> ~/guix-config/README.md
	@echo "" >> ~/guix-config/README.md
	@echo "\`\`\`bash" >> ~/guix-config/README.md
	@echo "# Initial apply" >> ~/guix-config/README.md
	@echo "make apply-guix-packages" >> ~/guix-config/README.md
	@echo "" >> ~/guix-config/README.md
	@echo "# Update channels and lock" >> ~/guix-config/README.md
	@echo "make update" >> ~/guix-config/README.md
	@echo "" >> ~/guix-config/README.md
	@echo "# Rollback to previous generation" >> ~/guix-config/README.md
	@echo "make rollback" >> ~/guix-config/README.md
	@echo "\`\`\`" >> ~/guix-config/README.md
	@echo "" >> ~/guix-config/README.md
	@echo "## Directory Structure" >> ~/guix-config/README.md
	@echo "" >> ~/guix-config/README.md
	@echo "- \`channels.scm\` - Pinned Guix channel revisions" >> ~/guix-config/README.md
	@echo "- \`home/\` - Home environment configurations" >> ~/guix-config/README.md
	@echo "- \`manifests/\` - Per-project package manifests" >> ~/guix-config/README.md
	@echo "- \`templates/\` - Direnv and project templates" >> ~/guix-config/README.md
	@echo ""
	@echo "====================================================================="
	@echo "Done! Created guix-config structure at ~/guix-config"
	@echo "====================================================================="
	@echo ""
	@echo "Directory structure:"
	@tree -L 2 ~/guix-config 2>/dev/null || find ~/guix-config -type f | sort
	@echo ""
	@echo "Next steps:"
	@echo "  1. cd ~/guix-config"
	@echo "  2. Review the generated files"
	@echo "  3. Customize home/base.scm for your needs"
	@echo "  4. git add -A && git commit -m 'Initial Guix Home config'"
	@echo "  5. git push"
	@echo ""

# Guix Home bootstrap targets (non-invasive)
.PHONY: apply apply-guix-packages-guix-desktop update setup-manifest home-check emacs-env

# Regenerate ~/.spacemacs.d/.spacemacs.env after a home reconfigure.
#
# Why this exists instead of `M-x spacemacs/force-init-spacemacs-env': that
# function binds process-environment to `initial-environment' (core-env.el:112),
# i.e. the environment Emacs was LAUNCHED with. Poking a running Emacs after a
# reconfigure just re-records the pre-reconfigure values.
#
# Why env -i: ~/.guix-home/profile/etc/profile builds every search path as
# "$new${VAR:+:}$VAR", so a login shell PREPENDS the new generation and keeps
# the old one as a tail. Inheriting this make process's environment would drag
# the previous session's garbage-collected /gnu/store paths along -- which is
# exactly how a dead zsh path once ended up baked into .spacemacs.env. Starting
# from nothing forces .zprofile -> ~/.profile -> setup-environment to rebuild
# each path against the current generation.
#
# SHELL is seeded explicitly because env -i drops it and zsh will not re-derive
# it from passwd. Two passes mirror spacemacs//init-spacemacs-env: -lc picks up
# .zprofile (PATH), -ic picks up .zshrc (EDITOR, VISUAL).
#
# The __ENV_BEGIN__ sentinel and the identifier grep are both load-bearing: an
# interactive zsh writes to STDOUT before env runs -- a precmd xterm-title
# escape, and .zshrc's "Starship not found" notice. Without them the escape
# glues itself onto the first variable ("]2;...HOME=/home/durant") and the
# notice lands in the file as a bogus entry. The sentinel's trailing newline
# closes off the escape; the grep drops anything that is not NAME=VALUE.
SPACEMACS_ENV := $(HOME)/.spacemacs.d/.spacemacs.env

# Session-scoped values that must not be frozen into a file. Mirrors
# `spacemacs-ignored-environment-variables' plus shell bookkeeping.
EMACS_ENV_IGNORED := DBUS_SESSION_BUS_ADDRESS|DESKTOP_STARTUP_ID|DISPLAY|GPG_AGENT_INFO|ICEAUTHORITY|INVOCATION_ID|JOURNAL_STREAM|MANAGERPID|SESSION_MANAGER|SSH_AGENT_PID|SSH_AUTH_SOCK|SYSTEMD_EXEC_PID|XAUTHORITY|XDG_SESSION_TYPE|OLDPWD|PWD|SHLVL|TERM|STARSHIP_SESSION_KEY|WINDOWID|_

EMACS_CLEAN_ENV := env -i HOME="$(HOME)" USER="$(LOGIN_USER)" LOGNAME="$(LOGIN_USER)" TERM=dumb SHELL="$(LOGIN_SHELL)"

emacs-env:
	@if [ ! -d "$(HOME)/.spacemacs.d" ]; then \
	  echo "==> no ~/.spacemacs.d; skipping emacs-env"; \
	  exit 0; \
	fi; \
	{ \
	  printf '# Generated by dot_files/Makefile (make emacs-env).\n'; \
	  printf '# Captured from a CLEAN login+interactive shell (env -i) so that\n'; \
	  printf '# store paths from the pre-reconfigure session cannot leak in.\n'; \
	  printf '#\n'; \
	  printf '# Do NOT run spacemacs/force-init-spacemacs-env to refresh this --\n'; \
	  printf '# it re-reads initial-environment and would reintroduce stale paths.\n'; \
	  printf '# Run `make emacs-env` in ~/dot_files instead.\n\n'; \
	  { $(EMACS_CLEAN_ENV) "$(LOGIN_SHELL)" -lc 'printf "\n__ENV_BEGIN__\n"; env' 2>/dev/null; \
	    $(EMACS_CLEAN_ENV) "$(LOGIN_SHELL)" -ic 'printf "\n__ENV_BEGIN__\n"; env' 2>/dev/null; } \
	    | grep -aE '^[A-Za-z_][A-Za-z0-9_]*=' \
	    | grep -vE '^($(EMACS_ENV_IGNORED))=' | sort -u ; \
	} > "$(SPACEMACS_ENV).tmp" && mv "$(SPACEMACS_ENV).tmp" "$(SPACEMACS_ENV)"; \
	echo "==> wrote $$(grep -c '=' "$(SPACEMACS_ENV)") variables to $(SPACEMACS_ENV)"; \
	if grep -v '^#' "$(SPACEMACS_ENV)" | grep -q '/gnu/store/'; then \
	  echo "--- WARNING: raw store paths survived the clean capture ---"; \
	  grep -v '^#' "$(SPACEMACS_ENV)" | grep -o '/gnu/store/[^:]*' | sort -u; \
	  echo "These go stale on the next 'guix gc'. Check what sets them."; \
	fi; \
	if emacsclient -e t >/dev/null 2>&1; then \
	  if emacsclient -e '(load-env-vars "$(SPACEMACS_ENV)")' >/dev/null 2>&1; then \
	    echo "==> pushed into the running Emacs (exec-path rebuilt from PATH)"; \
	  else \
	    echo "==> running Emacs found but load-env-vars failed; restart it"; \
	  fi; \
	else \
	  echo "==> no running Emacs; the file loads on next GUI start"; \
	fi

# A reconfigure only rewrites ~/.gnupg/gpg-agent.conf -- the *running* agent
# keeps the config it read at startup, and herd reports it as "Replacement
# pending (restart to upgrade)" indefinitely.  That mostly goes unnoticed,
# because the setting rarely changes.  The trap is pinentry-program, which
# names an absolute store path: `guix pull' moves pinentry to a new path, the
# new conf points there, and the live agent still holds the old one.  It keeps
# working until a `guix gc' collects the old path, at which point gpg-agent
# cannot launch a pinentry and every ssh-add fails with the thoroughly
# unhelpful "agent refused operation" -- days after the reconfigure that
# actually caused it.  Restarting here keeps the live agent and the config in
# step, so that failure can never accumulate.
#
# Not fatal if it fails: shepherd is not running during a first-time install
# or a reconfigure from a bare TTY, and neither is a reason to fail the build.
.PHONY: restart-gpg-agent
# Renew gpg-agent's passphrase cache (signing + the ssh keys it serves),
# prompting in this terminal; see bin/gpg-renew.  DRY=1 plans only, SSH=0
# skips the ssh keys.
.PHONY: gpg-renew
gpg-renew:
	@sh bin/gpg-renew

restart-gpg-agent:
	@echo "==> restarting gpg-agent onto the new config"
	@herd restart gpg-agent 2>/dev/null \
	  || echo "    (skipped: no user shepherd -- the agent will pick this up at next login)"

# Put the tracked gnupg config in place on this machine.  Three parts, each
# idempotent, so it is safe to re-run after a pull:
#   1. ~/.gnupg/gpg.conf and dirmngr.conf -> symlinks to gnupg/ here.  A
#      pre-existing real file is moved to *.bak-<date>, never overwritten.
#   2. gpg-agent.conf: on macOS rendered from gnupg/gpg-agent.mac.conf with
#      `brew --prefix' filled in (pinentry-mac installed first if missing),
#      then the running agent is killed so it re-reads the file -- which
#      also drops any cached passphrase.  On Linux guix home owns this file
#      (the gpg-ssh-agent layer), so it is left alone.
#   3. ~/.gitconfig on macOS: prepend `[include] path = ~/dot_files/.gitconfig'
#      so the tracked config (signing key, gpgsign) applies here too, with
#      local settings later in the file still winning.  The old hard-coded
#      signing keys (commit.gpgsign=false, gpg.program=/usr/local/bin/gpg,
#      ...) are removed because they would otherwise override the include.
#      On Linux ~/.gitconfig IS the tracked file (a store symlink), so skip.
# The secret key itself is never touched: see docs/GPG.md for moving it.
.PHONY: setup-gnupg
setup-gnupg:
	@echo "==> gnupg config"
	@mkdir -p "$$HOME/.gnupg" && chmod 700 "$$HOME/.gnupg"
	@for f in gpg.conf dirmngr.conf; do \
	  dst="$$HOME/.gnupg/$$f"; src="$(CURDIR)/gnupg/$$f"; \
	  if [ -L "$$dst" ] && [ "$$(readlink "$$dst")" = "$$src" ]; then \
	    echo "    [ok] $$f already linked"; continue; \
	  fi; \
	  if [ -e "$$dst" ] && [ ! -L "$$dst" ]; then \
	    mv "$$dst" "$$dst.bak-$$(date +%Y%m%d)"; \
	    echo "    moved old $$f to $$f.bak-$$(date +%Y%m%d)"; \
	  fi; \
	  ln -sfn "$$src" "$$dst" && echo "    linked $$f"; \
	done
ifeq ($(os),$(OS_MAC))
	@prefix=$$(brew --prefix 2>/dev/null); \
	if [ -z "$$prefix" ]; then echo "    ERROR: brew not found; install Homebrew first"; exit 1; fi; \
	command -v gpg >/dev/null 2>&1 || $(CURDIR)/bin/brew-ensure gnupg; \
	[ -x "$$prefix/bin/pinentry-mac" ] || $(CURDIR)/bin/brew-ensure pinentry-mac; \
	[ -x "$$prefix/bin/pinentry-curses" ] || $(CURDIR)/bin/brew-ensure pinentry; \
	dst="$$HOME/.gnupg/gpg-agent.conf"; \
	rendered=$$(sed "s|@DOTFILES@|$(CURDIR)|g" "$(CURDIR)/gnupg/gpg-agent.mac.conf"); \
	if [ -e "$$dst" ] && [ "$$(cat "$$dst")" = "$$rendered" ]; then \
	  echo "    [ok] gpg-agent.conf already current"; \
	else \
	  [ -e "$$dst" ] && cp "$$dst" "$$dst.bak-$$(date +%Y%m%d)" && echo "    backed up gpg-agent.conf"; \
	  printf '%s\n' "$$rendered" > "$$dst" && chmod 600 "$$dst"; \
	  echo "    rendered gpg-agent.conf (pinentry $(CURDIR)/bin/pinentry-auto)"; \
	  gpgconf --kill gpg-agent 2>/dev/null && echo "    restarted gpg-agent (passphrase cache cleared)"; \
	fi
	@gc="$$HOME/.gitconfig"; inc="$(CURDIR)/.gitconfig"; \
	[ -e "$$gc" ] || touch "$$gc"; \
	if [ -L "$$gc" ]; then \
	  echo "    [ok] ~/.gitconfig is a symlink; not touching it"; \
	elif grep -qF "path = $$inc" "$$gc" || grep -qF 'path = ~/dot_files/.gitconfig' "$$gc"; then \
	  echo "    [ok] ~/.gitconfig already includes the tracked .gitconfig"; \
	else \
	  cp "$$gc" "$$gc.bak-$$(date +%Y%m%d)"; \
	  for k in commit.gpgsign tag.gpgsign gpg.program user.signingkey; do \
	    git config --global --unset-all "$$k" 2>/dev/null && echo "    removed local $$k (now comes from the include)"; \
	  done; \
	  { printf '[include]\n\tpath = ~/dot_files/.gitconfig\n'; cat "$$gc"; } > "$$gc.tmp" \
	    && mv "$$gc.tmp" "$$gc"; \
	  echo "    prepended [include] path = ~/dot_files/.gitconfig to ~/.gitconfig (backup: .bak-$$(date +%Y%m%d))"; \
	fi
else ifeq ($(PACKAGE_MANAGER),pkg)
	@command -v gpg >/dev/null 2>&1 || pkg install -y gnupg pinentry
	@dst="$$HOME/.gnupg/gpg-agent.conf"; \
	pin=$$(command -v pinentry-curses 2>/dev/null || command -v pinentry 2>/dev/null); \
	if [ -e "$$dst" ] && grep -qF "pinentry-program" "$$dst"; then \
	  echo "    [ok] gpg-agent.conf already current"; \
	else \
	  [ -e "$$dst" ] && cp "$$dst" "$$dst.bak-$$(date +%Y%m%d)" && echo "    backed up gpg-agent.conf"; \
	  printf '# ~/.gnupg/gpg-agent.conf for Termux\npinentry-program %s\n\ndefault-cache-ttl 28800\nmax-cache-ttl 86400\n\nenable-ssh-support\ndefault-cache-ttl-ssh 3600\nmax-cache-ttl-ssh 28800\n' "$$pin" > "$$dst" && chmod 600 "$$dst"; \
	  echo "    rendered gpg-agent.conf (pinentry $$pin)"; \
	  gpgconf --kill gpg-agent 2>/dev/null && echo "    restarted gpg-agent (passphrase cache cleared)"; \
	fi
	@gc="$$HOME/.gitconfig"; inc="$(CURDIR)/.gitconfig"; \
	[ -e "$$gc" ] || touch "$$gc"; \
	if [ -L "$$gc" ]; then \
	  echo "    [ok] ~/.gitconfig is a symlink; not touching it"; \
	elif grep -qF "path = $$inc" "$$gc" || grep -qF 'path = ~/dot_files/.gitconfig' "$$gc"; then \
	  echo "    [ok] ~/.gitconfig already includes the tracked .gitconfig"; \
	else \
	  cp "$$gc" "$$gc.bak-$$(date +%Y%m%d)"; \
	  for k in commit.gpgsign tag.gpgsign gpg.program user.signingkey; do \
	    git config --global --unset-all "$$k" 2>/dev/null && echo "    removed local $$k (now comes from the include)"; \
	  done; \
	  { printf '[include]\n\tpath = ~/dot_files/.gitconfig\n'; cat "$$gc"; } > "$$gc.tmp" \
	    && mv "$$gc.tmp" "$$gc"; \
	  echo "    prepended [include] path = ~/dot_files/.gitconfig to ~/.gitconfig (backup: .bak-$$(date +%Y%m%d))"; \
	fi
else
	@echo "    gpg-agent.conf and ~/.gitconfig are managed by guix home here: make apply-guix-packages"
endif
	@echo "==> gnupg config done; now: make check-gpg"

# Inventory-backed hub/spoke enrollment; Python 3.11+ is required.
.PHONY: gpg-hub-create gpg-spoke-copy gpg-hub-teardown check-gpg-enrollment-tests
gpg-hub-create:
	@python3 "$(CURDIR)/bin/gpg-hub" hub-create $(if $(MACHINE),--machine "$(MACHINE)")
gpg-spoke-copy:
	@python3 "$(CURDIR)/bin/gpg-hub" spoke-copy $(if $(MACHINE),--machine "$(MACHINE)") $(if $(HUB),--hub "$(HUB)")
gpg-hub-teardown:
	@python3 "$(CURDIR)/bin/gpg-hub" hub-teardown
check-gpg-enrollment-tests:
	@python3 "$(CURDIR)/tests/gpg/enrollment.py"
	@"$(CURDIR)/tests/gpg/key-owner.sh"
	@"$(CURDIR)/tests/gpg/pinentry-label.sh"

# Can `git commit' sign on THIS machine?  Walks the chain in the order it
# fails in practice and prints the fix at the first broken link:
#   1. a gpg on PATH (git runs `gpg' unless gpg.program overrides it)
#   2. git knows which key to sign with (user.signingkey)
#   3. the SECRET half of that key is in this machine's keyring, and when it
#      expires -- the usual silent failure a year after setting up a machine
#   4. the pinentry gpg-agent.conf names exists (macOS: pinentry-mac; Linux:
#      the store path, which guix gc can remove -- see restart-gpg-agent)
#   5. commit.gpgsign is on, so this repo's commits actually get signed
#   6. a real signature, through the agent (only from a terminal, since it
#      may prompt; a background job skips this step)
# Deliberately NOT a prerequisite of `check': step 6 can prompt, and the
# answer depends on this machine's keyring rather than on the repo.
.PHONY: check-gpg check-gpg-tests
prep-overnight:
	@bin/prep-overnight

check-gpg:
	@OS="$(os)" OS_MAC="$(OS_MAC)" FLAVOR="$(flavor)" FLAVOR_TERMUX="$(FLAVOR_TERMUX)" DOTFILES="$(CURDIR)" "$(CURDIR)/bin/check-gpg"

check-gpg-tests:
	@"$(CURDIR)/tests/gpg/check-gpg-smoke.sh"
	@"$(CURDIR)/tests/gpg/gpg-renew-smoke.sh"

# Undo the XDG_CONFIG_HOME split that .aliases caused on macOS: interactive
# shells kept XDG tools' config under ~/Library/Application Support, scripts and
# agent sessions under ~/.config, so gh, github-copilot and the Freeplane source
# build had two configs each. Plan by default; APPLY=1 copies the live copies
# over ~/.config (old ones backed up) and drops the export from .aliases.
.PHONY: xdg-unsplit
xdg-unsplit:
	@"$(CURDIR)/bin/xdg-unsplit" $(if $(APPLY),apply) $(if $(FORCE),--force)

# Is the gpg-ssh-agent layer actually usable from THIS shell?  Walks the chain
# a `git push' depends on, in order, and prints the fix at the first broken
# link:
#   1. gpg-agent's ssh socket exists (the shepherd service is up)
#   2. the pinentry named in gpg-agent.conf still exists -- see the GC trap
#      described above restart-gpg-agent -- and can reach a prompter.  The
#      second half is a warning, not a failure: pinentry-gnome3 with no gcr
#      prompter (WSL before the pinentry-auto chooser, a headless box) still
#      works from the one registered terminal, which is exactly why every
#      other line here read [ok] while pushes from anywhere else failed.
#      The probe sends only BYE, so no prompt is ever shown.
#   3. $SSH_AUTH_SOCK in the calling shell points at that socket, not at a
#      dead /tmp/ssh-* left by an `eval $(ssh-agent -s)'
#   4. keys have been imported (the one-time `ssh-add' per machine)
#   5. which of them are unlocked right now (cache-TTL state; informational)
#
# Deliberately NOT a prerequisite of `check': the answer depends on the
# calling shell's environment and on a passphrase cache that expires every
# hour, so it would make `check' fail for reasons that are not config drift.
# The socket test comes before any gpg-connect-agent call, because that
# command autostarts an agent and this target must not have side effects.
.PHONY: setup-bitbucket-ssh check-bitbucket-ssh setup-github-ssh check-github-ssh check-ssh-with-gpg-for-egress check-ssh-bitbucket
setup-bitbucket-ssh:
	@sh bin/setup-bitbucket-ssh

check-bitbucket-ssh:
	@sh tests/bitbucket-ssh-smoke.sh

setup-github-ssh:
	@sh bin/setup-github-ssh

.PHONY: setup-ssh-identities check-ssh-identities
setup-ssh-identities:
	@sh bin/setup-ssh-identities
check-ssh-identities:
	@sh tests/ssh/identities-smoke.sh

check-github-ssh:
	@sh tests/github-ssh-smoke.sh

check-ssh-with-gpg-for-egress:
	@echo "==> gpg-agent as ssh agent"
	@if [ -n "$(IN_CONTAINER)" ]; then \
	  echo "    skipped in orb-guix: ssh uses per-forge key files (make setup-guix-github-key, make setup-guix-bitbucket-key);"; \
	  echo "    gpg goes through the Mac bridge (make check-gpg-bridge, on the Mac)"; \
	  exit 0; \
	fi; \
	if ! command -v gpgconf >/dev/null 2>&1; then \
	  echo "    skipped: no gpgconf here (gpg-ssh-agent layer not deployed)"; \
	  exit 0; \
	fi; \
	rc=0; \
	sock=$$(gpgconf --list-dirs agent-ssh-socket); \
	if [ ! -S "$$sock" ]; then \
	  echo "    [--] agent    : no socket at $$sock"; \
	  echo "         fix: herd start gpg-agent   (or log in again)"; \
	  exit 1; \
	fi; \
	echo "    [ok] agent    : $$sock"; \
	pin=$$(sed -n 's/^pinentry-program[[:space:]]*//p' "$$HOME/.gnupg/gpg-agent.conf" 2>/dev/null); \
	if [ -n "$$pin" ] && [ ! -x "$$pin" ]; then \
	  rc=1; \
	  echo "    [--] pinentry : $$pin is gone (guix gc'd it)"; \
	  echo "         fix: make apply-guix-packages   (or at least: make restart-gpg-agent)"; \
	elif [ -n "$$pin" ] && echo BYE | "$$pin" 2>&1 | grep -q 'falling back to curses'; then \
	  echo "    [!!] pinentry : $$pin has no graphical prompter here (no gcr system prompter on the bus)"; \
	  echo "         it can only ask in the terminal last registered with updatestartuptty, so a push from"; \
	  echo "         anywhere else (Emacs, a background job, a closed terminal) gets \"agent refused operation\""; \
	  echo "         fix: make apply-guix-packages   (WSL: deploys a pinentry that opens a WSLg window)"; \
	  echo "         now: make unlock-ssh-keys   (from a plain terminal; lasts one cache-TTL)"; \
	else \
	  echo "    [ok] pinentry : $${pin:-gpg default}"; \
	fi; \
	if [ "$$SSH_AUTH_SOCK" = "$$sock" ]; then \
	  echo "    [ok] this shell: SSH_AUTH_SOCK -> gpg-agent"; \
	else \
	  unpinned=""; \
	  for h in github.com ssh.bitbucket.org; do \
	    ia=$$(ssh -G "git@$$h" 2>/dev/null | sed -n 's/^identityagent //p'); \
	    case $$ia in "$$sock") ;; *) unpinned="$$unpinned $$h" ;; esac; \
	  done; \
	  if [ -z "$$unpinned" ]; then \
	    echo "    [ok] forges   : github.com, ssh.bitbucket.org pin gpg-agent (IdentityAgent in ~/.ssh/config);"; \
	    echo "                    this shell's SSH_AUTH_SOCK=$${SSH_AUTH_SOCK:-<unset>} does not matter for them"; \
	  else \
	    rc=1; \
	    echo "    [--] this shell: SSH_AUTH_SOCK=$${SSH_AUTH_SOCK:-<unset>}, and$$unpinned do not pin gpg-agent"; \
	    echo "         fix: make setup-bitbucket-ssh   (pins the Bitbucket blocks), or IdentityAgent in each Host block;"; \
	    echo "              for this shell only: export SSH_AUTH_SOCK=\"\$$(gpgconf --list-dirs agent-ssh-socket)\"; unset SSH_AGENT_PID"; \
	  fi; \
	fi; \
	keys=$$(gpg-connect-agent 'keyinfo --ssh-list --ssh-fpr' /bye 2>/dev/null | grep '^S KEYINFO'); \
	if [ -z "$$keys" ]; then \
	  rc=1; \
	  echo "    [--] keys     : none imported into gpg-agent"; \
	  echo "         fix (once per machine, in a real terminal):"; \
	  echo "              gpg-connect-agent updatestartuptty /bye"; \
	  echo "              ssh-add $$(ls $$HOME/.ssh/id_* 2>/dev/null | grep -v '\.pub$$' | sed "s|^$$HOME|~|" | tr '\n' ' ')"; \
	else \
	  echo "$$keys" | while read -r _ _ grip _ _ _ cached _ fpr _; do \
	    comment=$$(SSH_AUTH_SOCK="$$sock" ssh-add -l 2>/dev/null | grep -F "$$fpr" | sed 's/^[0-9]* [^ ]* //'); \
	    if [ "$$cached" = 1 ]; then state=unlocked; else state="locked (next ssh/git push asks once)"; fi; \
	    echo "    [ok] key      : $${comment:-$$fpr} -- $$state"; \
	    if [ "$$cached" != 1 ] && command -v security >/dev/null 2>&1 \
	       && security find-generic-password -s GnuPG -a "$$grip" >/dev/null 2>&1; then \
	      echo "         its passphrase is saved in the login Keychain (service GnuPG): a pinentry window for it"; \
	      echo "         means the pinentry in use is not reading the Keychain. In use: $$($$pin --version 2>&1 | head -1)"; \
	      echo "         (Homebrew's pinentry-mac reads it; GPG Suite's bundled one did not, 2026-12-10)"; \
	    fi; \
	  done; \
	fi; \
	[ $$rc = 0 ] && echo "==> ssh agent OK" || { echo "==> ssh agent: fix the [--] lines above"; exit 1; }

# The live half of check-ssh-with-gpg-for-egress: can this shell actually authenticate to GitHub?
# check-ssh-with-gpg-for-egress runs first, so a broken local chain (socket, pinentry,
# SSH_AUTH_SOCK, keys) stops here with its own fix hint -- if the agent is
# broken, debug the agent, not GitHub.  Only when every local link is [ok]
# does the push-shaped `ssh -T' run, and a failure then means the GitHub side:
# the key is not uploaded to the account, or ssh offered a different key
# (an IdentityFile/IdentitiesOnly in ~/.ssh/config bypasses the agent).
#
# Separate from check-ssh-with-gpg-for-egress because it needs the network and may prompt for the
# passphrase.  `ssh -T git@github.com' exits 1 even on success (no shell
# access), so success is read from the greeting instead.
SSH_TEST_HOST ?= git@github.com
.PHONY: check-ssh-github
check-ssh-github: check-ssh-with-gpg-for-egress
	@echo "==> ssh to $(SSH_TEST_HOST)"
	@out=$$(ssh -o ConnectTimeout=10 -T $(SSH_TEST_HOST) 2>&1); \
	if echo "$$out" | grep -q 'successfully authenticated'; then \
	  echo "    [ok] remote   : $$(echo "$$out" | grep 'successfully authenticated' | sed 's/!.*//')"; \
	  echo "==> ssh to $(SSH_TEST_HOST) OK"; \
	else \
	  echo "    [--] remote   : $$(echo "$$out" | tail -1)"; \
	  echo "         the local agent chain is fine, so look at what ssh offered:"; \
	  echo "              ssh -vvvT $(SSH_TEST_HOST) 2>&1 | grep -E 'identity file|Offering|Server accepts|denied'"; \
	  echo "         then compare 'ssh-add -l -E sha256' with GitHub -> Settings -> SSH and GPG keys"; \
	  echo "         (agent refused operation: run gpg-here in this shell and retry)"; \
	  exit 1; \
	fi

BITBUCKET_SSH_TEST_HOST ?= git@ssh.bitbucket.org
.PHONY: check-ssh-bitbucket
check-ssh-bitbucket: check-ssh-with-gpg-for-egress
	@echo "==> ssh to $(BITBUCKET_SSH_TEST_HOST)"
	@out=$$(ssh -o ConnectTimeout=10 -T $(BITBUCKET_SSH_TEST_HOST) 2>&1); \
	if echo "$$out" | grep -q 'authenticated via ssh key'; then \
	  echo "    [ok] remote   : authenticated via ssh key"; \
	  echo "==> ssh to $(BITBUCKET_SSH_TEST_HOST) OK"; \
	else \
	  echo "    [--] remote   : $$(echo "$$out" | tail -1)"; \
	  echo "         the local agent chain is fine, so look at what ssh offered:"; \
	  echo "              ssh -vvvT $(BITBUCKET_SSH_TEST_HOST) 2>&1 | grep -E 'identity file|Offering|Server accepts|denied'"; \
	  echo "         then compare with Bitbucket -> Personal settings -> SSH keys"; \
	  exit 1; \
	fi

# GitLab greets a successful key with "Welcome to GitLab, @user!" and exits 0.
GITLAB_SSH_TEST_HOST ?= git@gitlab.com
.PHONY: check-ssh-gitlab
check-ssh-gitlab: check-ssh-with-gpg-for-egress
	@echo "==> ssh to $(GITLAB_SSH_TEST_HOST)"
	@out=$$(ssh -o ConnectTimeout=10 -T $(GITLAB_SSH_TEST_HOST) 2>&1); \
	if echo "$$out" | grep -q 'Welcome to GitLab'; then \
	  echo "    [ok] remote   : $$(echo "$$out" | grep 'Welcome to GitLab' | sed 's/!.*//')"; \
	  echo "==> ssh to $(GITLAB_SSH_TEST_HOST) OK"; \
	else \
	  echo "    [--] remote   : $$(echo "$$out" | tail -1)"; \
	  echo "         the local agent chain is fine, so look at what ssh offered:"; \
	  echo "              ssh -vvvT $(GITLAB_SSH_TEST_HOST) 2>&1 | grep -E 'identity file|Offering|Server accepts|denied'"; \
	  echo "         then compare 'ssh-add -l -E sha256' with GitLab -> Preferences -> SSH Keys"; \
	  exit 1; \
	fi

# Offer to unlock the ssh keys that the restart-gpg-agent step of an apply just
# locked again.  Nothing needs RE-ADDING: an agent restart only empties the
# passphrase cache, while the keys stay in ~/.gnupg/private-keys-v1.d, listed in
# sshcontrol.  So the list comes from the agent itself (ssh-add -L), and there
# is no separate record here to drift out of date.
#
# The unlock is `ssh-keygen -Y sign' over a throwaway string, given only the
# PUBLIC key, which forces the signature through the agent: pinentry asks
# once, the passphrase is cached for default-cache-ttl-ssh, and nothing leaves
# the machine (an `ssh -T git@github.com' would also work, but needs network).
# updatestartuptty goes first so the prompt appears in THIS terminal, not in
# whichever shell was opened last (see the updatestartuptty block in
# .zshrc.starship).
#
# Quiet unless it has something to say: no gpg agent, no socket, no keys, or
# every key still cached -- skip silently.  With no terminal on stdin (a
# piped or scripted apply) it only prints the reminder.  The answer defaults
# to yes; an Enter unlocks.  A wrong passphrase or a cancel is reported, never
# fatal: the apply has already succeeded by the time this runs.
.PHONY: unlock-ssh-keys
unlock-ssh-keys:
	@command -v gpgconf >/dev/null 2>&1 || exit 0; \
	sock=$$(gpgconf --list-dirs agent-ssh-socket); \
	[ -S "$$sock" ] || exit 0; \
	tmp=$$(mktemp -d); trap 'rm -rf "$$tmp"' EXIT; \
	info=$$(gpg-connect-agent --no-autostart 'keyinfo --ssh-list --ssh-fpr' /bye 2>/dev/null | grep '^S KEYINFO'); \
	i=0; \
	SSH_AUTH_SOCK="$$sock" ssh-add -L 2>/dev/null | grep -v '^The agent has no' > "$$tmp/all"; \
	while IFS= read -r k; do \
	  i=$$((i+1)); printf '%s\n' "$$k" > "$$tmp/$$i.pub"; \
	  fp=$$(ssh-keygen -lf "$$tmp/$$i.pub" | awk '{print $$2}'); \
	  cached=$$(printf '%s\n' "$$info" | awk -v fp="$$fp" '$$9 == fp {print $$7}'); \
	  if [ "$$cached" = 1 ]; then rm -f "$$tmp/$$i.pub"; continue; fi; \
	  printf '%s\n' "$$k" | awk '{print "    " ($$3 != "" ? $$3 : $$1)}' >> "$$tmp/labels"; \
	done < "$$tmp/all"; \
	[ -s "$$tmp/labels" ] || exit 0; \
	echo ""; \
	echo "--- SSH KEYS LOCKED ---"; \
	echo "gpg-agent was restarted, so these keys need their passphrase again:"; \
	cat "$$tmp/labels"; \
	if ! { $(CAN_PROMPT); }; then \
	  echo "(not the foreground job: the next ssh or git push will ask instead)"; \
	  echo "         or run: make unlock-ssh-keys   (from a plain terminal)"; exit 0; \
	fi; \
	printf 'Unlock them now? [Y/n] '; read -r ans; \
	case "$$ans" in [Nn]*) echo "    skipped -- the next ssh or git push will ask"; exit 0 ;; esac; \
	gpg-connect-agent --no-autostart updatestartuptty /bye >/dev/null 2>&1; \
	for f in "$$tmp"/*.pub; do \
	  [ -e "$$f" ] || continue; \
	  label=$$(awk '{print ($$3 != "" ? $$3 : $$1)}' "$$f"); \
	  if echo unlock | SSH_AUTH_SOCK="$$sock" ssh-keygen -Y sign -n make-apply-unlock -f "$$f" >/dev/null 2>&1; then \
	    echo "    [ok] $$label unlocked"; \
	  else \
	    echo "    [--] $$label not unlocked (wrong passphrase or cancelled) -- the next push will ask"; \
	  fi; \
	done

# unlock-gpg -- prompt for GPG passphrase to cache it in gpg-agent (16h TTL)
.PHONY: unlock-gpg
unlock-gpg:
	@command -v gpgconf >/dev/null 2>&1 || exit 0; \
	key=$$(git config --get user.signingkey || echo "0x6A2DAE7008D4F938"); \
	gpg-connect-agent --no-autostart updatestartuptty /bye >/dev/null 2>&1; \
	if $(CAN_PROMPT); then \
	  echo "==> Prompting for GPG passphrase (cached for 16h)..."; \
	  if echo "unlock" | gpg --sign --local-user "$$key" -o /dev/null; then \
	    echo "    [ok] GPG signing key $$key unlocked"; \
	  else \
	    echo "    [--] GPG signing key not unlocked"; exit 1; \
	  fi; \
	else \
	  echo "(not the foreground job: cannot prompt for GPG passphrase; run \`make unlock-gpg' from a plain terminal)"; exit 1; \
	fi

# unlock-keys -- unlock both GPG signing key and SSH authentication keys
.PHONY: unlock-keys
unlock-keys: unlock-gpg unlock-ssh-keys

# gpg-add-subkey -- add an Ed25519 signing subkey for a machine to primary key
GPG_SUBKEY_ALGO   ?= ed25519
GPG_SUBKEY_EXPIRE ?= 2027-02-08
.PHONY: gpg-add-subkey
gpg-add-subkey:
	@key=$$(git config --get user.signingkey || echo "0x6A2DAE7008D4F938"); \
	fpr=$$(gpg --with-colons --fingerprint "$$key" 2>/dev/null | awk -F: '/^fpr/{print $$10; exit}'); \
	if [ -z "$$fpr" ]; then \
	  echo "==> Error: Could not determine primary key fingerprint for $$key" >&2; exit 1; \
	fi; \
	sec=$$(gpg --batch --with-colons --list-secret-keys "$$fpr" 2>/dev/null | grep '^sec:' | head -1); \
	if [ -z "$$sec" ]; then \
	  echo "==> Error: Primary secret key for $$key is not in ~/.gnupg" >&2; \
	  echo "    Subkeys must be generated on a machine holding the master certify key." >&2; exit 1; \
	fi; \
	export GPG_TTY=$$(tty 2>/dev/null || echo "$$TTY"); \
	[ -n "$$SSH_CONNECTION" ] && export PINENTRY_USER_DATA="USE_TTY=1" || true; \
	gpg-connect-agent --no-autostart updatestartuptty /bye >/dev/null 2>&1; \
	echo "==> Adding $(GPG_SUBKEY_ALGO) signing subkey to $$key..."; \
	echo "    Fingerprint: $$fpr"; \
	echo "    Expiration : $(GPG_SUBKEY_EXPIRE)"; \
	echo ""; \
	if gpg --quick-add-key "$$fpr" $(GPG_SUBKEY_ALGO) sign $(GPG_SUBKEY_EXPIRE); then \
	  echo ""; \
	  echo "==> SUCCESS: Signing subkey created!"; \
	  echo ""; \
	  gpg --list-secret-keys --keyid-format long "$$fpr"; \
	  echo ""; \
	  echo "Next steps:"; \
	  echo "  Upload the public key bundle to GitHub: make gpg-export-github"; \
	else \
	  echo "==> Subkey generation failed or was cancelled." >&2; exit 1; \
	fi

# gpg-export-github -- upload the public key bundle (every subkey) to GitHub.
# Pipes `gpg --export` into `gh gpg-key add`, so no copy is left in $HOME.
# Needs the admin:gpg_key scope. GitHub does not update the subkeys of a key
# it already has: delete that entry first, then rerun (the error says how).
.PHONY: gpg-export-github
gpg-export-github:
	@key=$$(python3 -c 'import tomllib; print(tomllib.load(open("machines.toml", "rb"))["gpg"]["primary_fingerprint"])') || exit 1; \
	command -v gh >/dev/null 2>&1 || { echo "==> Error: gh is not installed" >&2; exit 1; }; \
	bundle=$$(gpg --armor --export "$$key") && [ -n "$$bundle" ] || { echo "==> Error: could not export $$key" >&2; exit 1; }; \
	if printf '%s\n' "$$bundle" | gh gpg-key add -; then \
	  echo "==> Uploaded public key bundle for $$key to GitHub"; \
	else \
	  echo "==> Upload failed." >&2; \
	  echo "    Missing scope:      gh auth refresh -h github.com -s admin:gpg_key" >&2; \
	  echo "    Key already there:  gh gpg-key list, then gh gpg-key delete <KEY ID>," >&2; \
	  echo "                        then make gpg-export-github again" >&2; \
	  exit 1; \
	fi

# The guix to run AFTER a `guix pull': the one the pull just produced.
#
# `guix pull' installs into ~/.config/guix/current and does nothing else; it
# cannot change which guix a bare `guix' means.  That is decided by PATH, and
# on a foreign distro set up by guix-install.sh PATH reaches
# /usr/local/bin/guix -- ROOT's profile -- unless the login shell has already
# sourced ~/.config/guix/current/etc/profile.  On a machine where Guix Home
# has never been applied, nothing has arranged that yet, so the recipe pulled
# the revisions pinned in channels.scm and then built the home with root's
# unrelated guix: the pin silently ignored, and no nonguix channel at all.  The
# only trace was the `hint: Consider setting the necessary environment
# variables' that guix pull prints, which reads as boilerplate.
#
# So name the pulled guix outright instead of trusting PATH.  Resolved in the
# recipe's shell, at the moment of use, because on a first run the file does
# not exist until the `guix pull' a few lines earlier has finished -- a make
# variable expanded at parse time would miss it.  Falls back to PATH's guix
# where there is no per-user pull at all (Guix System before the first pull).
# Prefix for the guix commands in apply / apply-guix-desktop-gnome: bin/expected-warnings
# hides the warnings those are known to print (oniguruma, dconf -- the list
# and why each is harmless live in the script) and counts them, and
# EXPECTED_WARNINGS_SUMMARY prints the tally at the end.  Empty when perl is
# missing (a first apply on a bare machine), so the command then runs
# unfiltered rather than not at all.
EXPECTED_WARNINGS = $$(command -v perl >/dev/null 2>&1 && echo "$(CURDIR)/bin/expected-warnings run --")
EXPECTED_WARNINGS_RESET = @command -v perl >/dev/null 2>&1 && $(CURDIR)/bin/expected-warnings reset || true
EXPECTED_WARNINGS_SUMMARY = @command -v perl >/dev/null 2>&1 && $(CURDIR)/bin/expected-warnings summary || true

PULLED_GUIX = $$( g="$$HOME/.config/guix/current/bin/guix"; [ -x "$$g" ] && echo "$$g" || echo guix )

apply-guix-packages: check-disk-floor warn-dotfiles-home setup-sshd-for-ingress
	@if [ -d /run/current-system ]; then \
	  echo "==> note: on Guix System Wayland, use 'make apply-guix-desktop-gnome' (or 'make apply-guix-desktop');"; \
	  echo "    'make apply-guix-packages' deploys home/base.scm (foreign/headless profile)"; \
	fi
	$(EXPECTED_WARNINGS_RESET)
	@echo "==> git submodule update --init claude"
	@# home/base.scm reads ../claude/* via local-file, so an uninitialized
	@# submodule fails the reconfigure with an opaque "no such file" from the
	@# store builder. Deliberately NOT `|| true`: claude-config is private, and
	@# a missing SSH key should stop here with git's own message rather than
	@# surface later as a Guix error.
	@git submodule update --init claude
	@echo "==> git submodule update --init (remindme/private)"
	@git submodule update --init remindme/private 2>/dev/null || true
	@# Before the (slow) pull, and long before the activation: refuse while $$HOME
	@# holds something the symlink manager would walk through or choke on.  See
	@# check-home-ownership -- PREFLIGHT=1 fails on hazards only, never on a plain
	@# conflict, since resolving conflicts is what this target is for.
	@$(MAKE) --no-print-directory check-home-ownership PREFLIGHT=1
	@echo "==> guix pull (pinned if channels.scm exists)"
	@if [ -f channels.scm ]; then \
	  $(EXPECTED_WARNINGS) guix pull --allow-downgrades --channels=channels.scm || { \
	    echo ""; \
	    echo "  *** the pinned 'guix pull' failed ***"; \
	    echo "  channels.scm exists, so the pin is the only pull this target will"; \
	    echo "  accept.  It is deliberately NOT falling back to a bare 'guix pull'."; \
	    echo ""; \
	    echo "  That fallback used to live on this line, and it moved guix to"; \
	    echo "  latest master -- abandoning the pin without saying so.  The damage"; \
	    echo "  showed up later and elsewhere: a reconfigure that rebuilds the"; \
	    echo "  world, or that fails on a package the pin never promised, with"; \
	    echo "  nothing in the output connecting it back to a pull that quietly"; \
	    echo "  did something other than what it was asked."; \
	    echo ""; \
	    echo "  Usual causes: no network, or an unbuildable commit PAIR in"; \
	    echo "  channels.scm -- guix and nonguix are pinned together and have to"; \
	    echo "  move together (see that file's header)."; \
	    echo ""; \
	    echo "  To see the guix you have now:         guix describe"; \
	    echo "  To move the pin forward on purpose:   make update"; \
	    echo ""; \
	    exit 1; \
	  }; \
	else \
	  $(EXPECTED_WARNINGS) guix pull ; \
	fi
	@echo "==> guix home reconfigure home/base.scm  (guix: $(PULLED_GUIX))"
	@$(EXPECTED_WARNINGS) $(PULLED_GUIX) home reconfigure $(GUIX_HOME_GRAFT_FLAGS) --allow-downgrades home/base.scm
	@$(MAKE) --no-print-directory restart-gpg-agent
	@echo "==> refreshing .spacemacs.env against the new generation"
	@$(MAKE) --no-print-directory emacs-env
	@echo "==> ensuring Claude Code is installed (idempotent)"
	@$(MAKE) --no-print-directory setup-claude
	@echo "==> ensuring agy (Antigravity CLI) is installed (idempotent)"
	@$(MAKE) --no-print-directory setup-agy || echo "warning: setup-agy failed; re-run 'make setup-agy' later"
	@echo "==> ensuring grok (Grok Build CLI) is installed (idempotent)"
	@$(MAKE) --no-print-directory setup-grok || echo "warning: setup-grok failed; re-run 'make setup-grok' later"
	@echo "==> ensuring yazi is installed (idempotent)"
	@$(MAKE) --no-print-directory setup-yazi || echo "warning: setup-yazi failed; re-run 'make setup-yazi' later"
	@echo "==> installing or updating Codex (npm, into ~/.local)"
	@$(MAKE) --no-print-directory update-codex || echo "warning: update-codex failed; re-run 'make update-codex' later"
	@$(MAKE) --no-print-directory setup-mise || echo "warning: setup-mise failed; re-run 'make setup-mise' later"
	@echo "==> ensuring herdr is installed (idempotent)"
	@$(MAKE) --no-print-directory setup-herdr || echo "warning: setup-herdr failed; re-run 'make setup-herdr' later"
	@echo "==> ensuring Ghostty is installed (idempotent; Linux desktops only)"
	@$(MAKE) --no-print-directory setup-ghostty || echo "warning: setup-ghostty failed; re-run 'make setup-ghostty' later"
	@$(MAKE) --no-print-directory setup-login-shell
	@echo "==> ensuring Julia (via juliaup) is installed (idempotent)"
	@$(MAKE) --no-print-directory setup-julia || echo "warning: setup-julia failed; re-run 'make setup-julia' later"
	@echo "==> ensuring bazel (bazelisk) is installed (idempotent)"
	@$(MAKE) --no-print-directory setup-bazel || echo "warning: setup-bazel failed; re-run 'make setup-bazel' later"
	@echo "==> ensuring 1Password is installed via Flatpak (idempotent)"
	@$(MAKE) --no-print-directory setup-1password || echo "warning: setup-1password failed; re-run 'make setup-1password' later"
	@echo "==> done (Guix Home applied)"
	@echo ""
	@echo "--- NOTE: PATH ---"
	@echo "Anything just installed lives in ~/.guix-home/profile/bin, which"
	@echo "this shell's PATH may not include yet (rehash cannot fix that --"
	@echo "it only rescans directories already ON the PATH). Either:"
	@echo "  source ~/.profile      # fixes PATH in this shell"
	@echo "or log out and back in   # also starts user services (emacs daemon)"
	@if [ "$(flavor)" != orbstack ] && [ "$(flavor)" != wsl ] && [ ! -f /etc/keyd/default.conf ]; then \
		echo ""; \
		echo "--- NEXT STEP: KEYBINDINGS ---"; \
		echo "To finish system-wide Emacs keybindings setup, run:"; \
		echo "  sudo make setup-keyd"; \
		echo "------------------------------"; \
	fi
	@$(MAKE) --no-print-directory unlock-ssh-keys
	$(EXPECTED_WARNINGS_SUMMARY)
	$(if $(filter 1,$(INSTALL_AGENT_SKILLS)),@$(MAKE) --no-print-directory setup-agent-skills || echo "WARNING: setup-agent-skills failed; the deploy above is done and stays. See: make plan-agent-skills")
	@# Last on purpose: the experimental cloud-dirs step is unfinished and can
	@# fail, so it runs last and never blocks the phases above.
	@echo "==> experimental: check-cloud-dirs (non-blocking)"
	@$(MAKE) --no-print-directory check-cloud-dirs || echo "note: experimental check-cloud-dirs failed (non-blocking)"

apply-guix-desktop-gnome: check-disk-floor warn-dotfiles-home setup-sshd-for-ingress
	$(EXPECTED_WARNINGS_RESET)
	@$(MAKE) --no-print-directory check-home-ownership PREFLIGHT=1
	@echo "==> guix pull (pinned if channels.scm exists)"
	@if [ -f channels.scm ]; then \
	  $(EXPECTED_WARNINGS) guix pull --allow-downgrades --channels=channels.scm || { \
	    echo ""; \
	    echo "  *** the pinned 'guix pull' failed ***"; \
	    echo "  channels.scm exists, so the pin is the only pull this target will"; \
	    echo "  accept.  It is deliberately NOT falling back to a bare 'guix pull'."; \
	    echo ""; \
	    echo "  That fallback used to live on this line, and it moved guix to"; \
	    echo "  latest master -- abandoning the pin without saying so.  The damage"; \
	    echo "  showed up later and elsewhere: a reconfigure that rebuilds the"; \
	    echo "  world, or that fails on a package the pin never promised, with"; \
	    echo "  nothing in the output connecting it back to a pull that quietly"; \
	    echo "  did something other than what it was asked."; \
	    echo ""; \
	    echo "  Usual causes: no network, or an unbuildable commit PAIR in"; \
	    echo "  channels.scm -- guix and nonguix are pinned together and have to"; \
	    echo "  move together (see that file's header)."; \
	    echo ""; \
	    echo "  To see the guix you have now:         guix describe"; \
	    echo "  To move the pin forward on purpose:   make update"; \
	    echo ""; \
	    exit 1; \
	  }; \
	else \
	  $(EXPECTED_WARNINGS) guix pull ; \
	fi
	@echo "==> git submodule update --init (espanso/private)"
	@git submodule update --init espanso/private 2>/dev/null || true
	@# private/: the private half of ~/.mrconfig (see .mrconfig).  Optional like
	@# espanso/private: without it mr simply knows only the public repos.
	@echo "==> git submodule update --init (private)"
	@git submodule update --init private 2>/dev/null || true
	@echo "==> git submodule update --init (remindme/private)"
	@git submodule update --init remindme/private 2>/dev/null || true
	@echo "==> git submodule update --init claude"
	@# Unlike espanso/private this is NOT optional: home/wayland.scm reads
	@# ../claude/* unconditionally, so let git's error stop the build.
	@git submodule update --init claude
	@echo "==> guix home reconfigure home/wayland.scm  (guix: $(PULLED_GUIX))"
	@$(EXPECTED_WARNINGS) $(PULLED_GUIX) home reconfigure --allow-downgrades home/wayland.scm
	@$(MAKE) --no-print-directory restart-gpg-agent
	@echo "==> refreshing .spacemacs.env against the new generation"
	@$(MAKE) --no-print-directory emacs-env
	@echo "==> ensuring Claude Code is installed (idempotent)"
	@$(MAKE) --no-print-directory setup-claude
	@echo "==> ensuring agy (Antigravity CLI) is installed (idempotent)"
	@$(MAKE) --no-print-directory setup-agy || echo "warning: setup-agy failed; re-run 'make setup-agy' later"
	@echo "==> ensuring grok (Grok Build CLI) is installed (idempotent)"
	@$(MAKE) --no-print-directory setup-grok || echo "warning: setup-grok failed; re-run 'make setup-grok' later"
	@echo "==> ensuring yazi is installed (idempotent)"
	@$(MAKE) --no-print-directory setup-yazi || echo "warning: setup-yazi failed; re-run 'make setup-yazi' later"
	@echo "==> installing or updating Codex (npm, into ~/.local)"
	@$(MAKE) --no-print-directory update-codex || echo "warning: update-codex failed; re-run 'make update-codex' later"
	@$(MAKE) --no-print-directory setup-mise || echo "warning: setup-mise failed; re-run 'make setup-mise' later"
	@echo "==> ensuring herdr is installed (idempotent)"
	@$(MAKE) --no-print-directory setup-herdr || echo "warning: setup-herdr failed; re-run 'make setup-herdr' later"
	@echo "==> ensuring Ghostty is installed (idempotent; Linux desktops only)"
	@$(MAKE) --no-print-directory setup-ghostty || echo "warning: setup-ghostty failed; re-run 'make setup-ghostty' later"
	@$(MAKE) --no-print-directory setup-login-shell
	@echo "==> ensuring Julia (via juliaup) is installed (idempotent)"
	@$(MAKE) --no-print-directory setup-julia || echo "warning: setup-julia failed; re-run 'make setup-julia' later"
	@echo "==> ensuring bazel (bazelisk) is installed (idempotent)"
	@$(MAKE) --no-print-directory setup-bazel || echo "warning: setup-bazel failed; re-run 'make setup-bazel' later"
	@echo "==> ensuring 1Password is installed via Flatpak (idempotent)"
	@$(MAKE) --no-print-directory setup-1password || echo "warning: setup-1password failed; re-run 'make setup-1password' later"
	@echo "==> done (Guix Home Wayland applied)"
	@echo ""
	@echo "--- NOTE: PATH ---"
	@echo "Anything just installed lives in ~/.guix-home/profile/bin, which"
	@echo "this shell's PATH may not include yet (rehash cannot fix that --"
	@echo "it only rescans directories already ON the PATH). Either:"
	@echo "  source ~/.profile      # fixes PATH in this shell"
	@echo "or log out and back in   # also starts user services (emacs daemon)"
	@if [ "$(flavor)" != orbstack ] && [ "$(flavor)" != wsl ] && [ ! -f /etc/keyd/default.conf ]; then \
		echo ""; \
		echo "--- NEXT STEP: KEYBINDINGS ---"; \
		echo "To finish system-wide Emacs keybindings setup, run:"; \
		echo "  sudo make setup-keyd"; \
		echo "------------------------------"; \
	fi
	@$(MAKE) --no-print-directory unlock-ssh-keys
	$(EXPECTED_WARNINGS_SUMMARY)
	@# Last on purpose: the experimental cloud-dirs step is unfinished and can
	@# fail, so it runs last and never blocks the phases above.
	@echo "==> experimental: check-cloud-dirs (non-blocking)"
	@$(MAKE) --no-print-directory check-cloud-dirs || echo "note: experimental check-cloud-dirs failed (non-blocking)"

EWM_DIR := $(firstword $(wildcard $(HOME)/src/ewm $(HOME)/ewm) $(HOME)/src/ewm)

.PHONY: apply-guix-packages-ewm ewm-pull ewm-launch ewm-escape-notes

# ewm-pull -- safely pull (git pull --rebase --autostash) in EWM_DIR and ~/.spacemacs.d.
# In EWM_DIR (upstream clone), any local unstaged/staged additions to .gitignore
# (such as `logs/` from `task-init`) are migrated into .git/info/exclude and
# .gitignore is restored to HEAD so upstream .gitignore changes never conflict.
ewm-pull:
	@set -u; \
	rc=0; \
	for repo in "$(EWM_DIR)" "$(HOME)/.spacemacs.d"; do \
	  echo "==> ewm-pull: $$repo"; \
	  if [ ! -d "$$repo/.git" ]; then \
	    echo "    [skip] $$repo is not a git repository"; \
	    continue; \
	  fi; \
	  if [ -d "$$repo/.git/rebase-merge" ] || [ -d "$$repo/.git/rebase-apply" ]; then \
	    echo "    [error] rebase already in progress in $$repo; resolve or 'git -C $$repo rebase --abort' first"; \
	    rc=1; \
	    continue; \
	  fi; \
	  if [ -n "$$(git -C "$$repo" diff --name-only --diff-filter=U 2>/dev/null)" ]; then \
	    echo "    [error] unresolved merge/stash conflicts in $$repo; resolve first"; \
	    rc=1; \
	    continue; \
	  fi; \
	  mkdir -p "$$repo/.git/info"; \
	  grep -qxF 'logs/' "$$repo/.git/info/exclude" 2>/dev/null || echo 'logs/' >> "$$repo/.git/info/exclude"; \
	  if [ "$$repo" = "$(EWM_DIR)" ] && ! git -C "$$repo" diff --quiet HEAD -- .gitignore 2>/dev/null; then \
	    git -C "$$repo" diff -U0 HEAD -- .gitignore \
	      | awk '/^\+[^+]/ { sub(/^\+/, ""); if (length($$0) > 0) print $$0 }' \
	      | while IFS= read -r pat; do \
	          grep -qxF "$$pat" "$$repo/.git/info/exclude" 2>/dev/null || { \
	            echo "$$pat" >> "$$repo/.git/info/exclude"; \
	            echo "    [info] moved '$$pat' from .gitignore -> .git/info/exclude"; \
	          }; \
	        done; \
	    git -C "$$repo" checkout HEAD -- .gitignore; \
	  fi; \
	  before=$$(git -C "$$repo" rev-parse --short HEAD 2>/dev/null || echo unknown); \
	  if git -C "$$repo" pull --rebase --autostash; then \
	    after=$$(git -C "$$repo" rev-parse --short HEAD 2>/dev/null || echo unknown); \
	    if [ "$$before" = "$$after" ]; then \
	      echo "    [ok] up to date at $$after"; \
	    else \
	      echo "    [ok] updated $$before -> $$after"; \
	    fi; \
	  else \
	    echo "    [error] git pull --rebase --autostash failed in $$repo"; \
	    rc=1; \
	  fi; \
	done; \
	exit $$rc


# apply-guix-desktop -- deploy the EWM TRIAL home generation (docs/EWM_TRIAL_PLAN.md,
# home/ewm.scm).  Deliberately leaner than apply-guix-packages/apply-guix-desktop-gnome: no guix pull,
# no .spacemacs.env refresh, no claude-install pass -- this is a generation
# you try and roll back from, not a daily driver, and every skipped step is
# one less difference to un-do.  Return with:
#   guix home roll-back
# The claude submodule IS still required: the claude-code layer reads
# ../claude/* via local-file, and an uninitialized submodule fails the
# reconfigure with an opaque "no such file" from the store builder.
apply-guix-desktop: check-disk-floor warn-dotfiles-home setup-sshd-for-ingress
	@echo "==> git submodule update --init claude"
	@git submodule update --init claude
	@$(MAKE) --no-print-directory check-home-ownership PREFLIGHT=1
	@echo "==> guix home reconfigure home/ewm.scm  (guix: $(PULLED_GUIX))"
	@$(PULLED_GUIX) home reconfigure --allow-downgrades home/ewm.scm
	@echo "==> done (EWM trial generation deployed)"
	@echo ""
	@echo "    GNOME keeps running on its VT; launch EWM from a fresh TTY"
	@echo "    per docs/EWM_TRIAL_PLAN.md with:  make ewm-launch"
	@echo "    (Note on Framework Laptop: CapsLock is Ctrl, so use CapsLock-Fn-Alt-F<N> to pick a VT)"
	@echo "    Return to the GNOME-tuned home with:  guix home roll-back"
	@echo ""
	@echo ""
	@$(MAKE) --no-print-directory ewm-escape-notes
	@# Last on purpose (see apply): experimental cloud-dirs runs after everything else and never blocks.
	@echo "==> experimental: check-cloud-dirs (non-blocking)"
	@$(MAKE) --no-print-directory check-cloud-dirs || echo "note: experimental check-cloud-dirs failed (non-blocking)"

# ewm-escape-notes -- print recovery shortcuts and escape hatches for the EWM trial
ewm-escape-notes:
	@echo "EWM Recovery Lessons & Escape Hatches:"
	@echo "  * Return to GNOME    - Restart display manager:  sudo -i herd start xorg-server"
	@echo "  * Switch VT on FMWK  - Use 'sudo chvt <N>' (e.g. 'vt 8' or CapsLock+Fn+Alt+F<N>)."
	@echo "  * C-x C-c (in Emacs) - Shut down EWM compositor cleanly; drop back to console."
	@echo "  * Ctrl+Alt+Delete    - System reboot fallback if screen hangs (GNOME untouched)."
	@echo "  * guix home roll-back- Restore GNOME-tuned home generation after trial."

# ewm-launch -- launch EWM from a bare TTY (step 3 of trial)
# ewm-launch -- run the EWM compositor on this VT, then put the VT back.
#
# THE RESTORE AT THE END IS NOT OPTIONAL, and the reason is worth reading
# before anyone "simplifies" it away.
#
# EWM is a Wayland compositor.  Like every compositor on a VT it sets the
# keyboard into a raw mode (KDSKBMODE -- K_RAW/K_MEDIUMRAW, or K_OFF) so the
# kernel stops translating keycodes into characters, and reads evdev itself.
# A clean exit restores that.  A CRASH does not, and then the console is
# unusable: raw scancode bytes arrive at the tty as unprintable characters,
# or nothing arrives at all.  You discover this at a login prompt that will
# not accept a password.
#
# What makes it expensive to diagnose is that everything upstream still tests
# perfectly.  keyd and the kernel keymap both sit ABOVE this layer, so
# `keyd monitor' shows exactly the right keycodes (Caps -> leftcontrol,
# leftcontrol -> capslock) and `dumpkeys' shows a complete, correct keymap,
# while the console accepts nothing.  That combination sent one whole session
# chasing the Caps/Control swap, a latched keyd layer, and a wiped keymap --
# three wrong answers, because the broken layer is the one neither tool
# reports.  If this ever recurs, check `kbd_mode -C /dev/tty<N>' FIRST.
#
# /dev/tty is the VT this recipe runs on, which is the one EWM took over.
# stty sane repairs the line discipline (echo, icanon) at the same time.
# Unprivileged kbd_mode works when the invoking user owns the VT, which is
# the normal case for a VT you logged into; sudo is the fallback.  Both are
# `|| true' and both run BEFORE the exit below, so a failed restore can
# neither mask nor replace EWM's own exit status.
ewm-launch:
	@echo ""
	@echo "========================================================================"
	@echo "Stopping GDM (xorg-server) to release DRM Master GPU lock for EWM..."
	@echo ">>> When you exit EWM, restart GNOME with:"
	@echo ">>>   sudo -i herd start xorg-server"
	@echo "========================================================================"
	@echo ""
	-sudo -i herd stop xorg-server
	@echo ""
	@echo "========================================================================"
	@echo "Setting HSA_OVERRIDE_GFX_VERSION=11.0.0"
	@echo "(Temporary workaround: tells Mesa/LLVM to treat AMD Strix Point gfx1152"
	@echo "as gfx1100 until Guix packages Mesa with LLVM 19+)"
	@echo "========================================================================"
	@echo ""
	@cd $(HOME) && \
	  LIBSEAT_BACKEND=logind \
	  LIBGL_ALWAYS_SOFTWARE=1 \
	  MESA_LOADER_DRIVER_OVERRIDE=kms_swrast \
	  HSA_OVERRIDE_GFX_VERSION=11.0.0 \
	  EWM_MODULE_PATH=$(HOME)/src/ewm/compositor/target/debug/libewm_core.so \
	  emacs --fg-daemon=vt2 --debug-init -L $(HOME)/src/ewm/lisp \
	    --eval '(with-eval-after-load "ewm-input" (setopt ewm-input-config (quote ((touchpad :natural-scroll t :tap t)))))' \
	    -l ewm -f ewm-start-module; \
	  status=$$?; \
	  : 'restore the VT a dead compositor left in a raw keyboard mode --'; \
	  : 'see the block above this target for why this is not optional'; \
	  kbd_mode -u -C /dev/tty 2>/dev/null || sudo kbd_mode -u -C /dev/tty || true; \
	  stty sane 2>/dev/null < /dev/tty || true; \
	  echo ""; \
	  echo "========================================================================"; \
	  echo "EWM session ended (exit code $$status)."; \
	  echo ">>> To restart GNOME, run:"; \
	  echo ">>>   make restart-gnome  (or: restart-gnome / sudo -i herd start xorg-server)"; \
	  echo "========================================================================"; \
	  exit $$status

# restart-gnome -- restart or start GDM / GNOME display manager under Guix System
.PHONY: restart-gnome
restart-gnome:
	@echo "==> restarting GNOME display manager (xorg-server/GDM)..."
	@sudo -i herd restart xorg-server 2>/dev/null || sudo -i herd start xorg-server

# list-submodules -- one line per submodule in .gitmodules, initialized or not.
# The state is `git submodule status''s prefix in words ("-" not initialized,
# "+" checked out at a different commit than the superproject records, "U"
# conflict), plus "uncommitted changes" when the submodule's own tree is dirty.
# `git submodule status' alone is the quick version; this adds the URL and the
# dirty check, and reads .gitmodules so an uninitialized one is still listed.
.PHONY: list-submodules
list-submodules:
	@git config -f .gitmodules --get-regexp '^submodule\..*\.path$$' | while read -r key path; do \
	  name=$${key#submodule.}; name=$${name%.path}; \
	  url=$$(git config -f .gitmodules --get "submodule.$$name.url"); \
	  st=$$(git submodule status -- "$$path" 2>/dev/null); \
	  commit=$$(printf '%s' "$$st" | cut -c2-8); \
	  case $$st in \
	    -*) state="not initialized"; commit="-" ;; \
	    +*) state="moved" ;; \
	    U*) state="conflict" ;; \
	    *)  state="ok" ;; \
	  esac; \
	  if [ "$$state" != "not initialized" ] && [ -n "$$(git -C "$$path" status --porcelain 2>/dev/null)" ]; then \
	    state="$$state, uncommitted changes"; \
	  fi; \
	  printf '%-18s %-8s %-30s %s\n' "$$path" "$$commit" "$$state" "$$url"; \
	done

submodule-update:
	@echo "==> git submodule update --init --recursive"
	@git submodule update --init --recursive

# submodule-pull used to be `git submodule foreach git pull', which fails in
# exactly the state `make apply-guix-packages' leaves behind.  Measured on 2026-09-18 in a
# scratch superproject, on a submodule initialized the way apply does it:
#
#     $ git submodule foreach git pull
#     Entering 'sub'
#     You are not currently on a branch.
#     Please specify which branch you want to merge with.
#     ...
#     fatal: run_command returned non-zero status for sub
#     exit status: 128
#
# because `git submodule update --init' leaves the submodule on a detached
# HEAD (`git status -sb' prints `## HEAD (no branch)'), and `git pull' has no
# upstream to merge from there.  So the target no longer asks `pull' to guess:
# it asks the REMOTE for its default branch, fetches exactly that branch, and
# fast-forwards -- checking out the new tip when the submodule is detached and
# merging --ff-only when it is on a branch.
#
# It never forces and never merges a divergence.  A submodule carrying local
# commits that do not fast-forward is reported and left exactly as found; the
# other submodules are still attempted, and the target exits non-zero at the
# end so a script cannot mistake a partial run for a clean one.
#
# "Initialized" is tested as `[ -e <path>/.git ]', not with `git -C <path>
# rev-parse --git-dir': an uninitialized submodule is an EMPTY DIRECTORY inside
# this repo, so that rev-parse walks up out of it and answers with the
# superproject's own .git -- exit 0, and every uninitialized submodule silently
# treated as initialized.
submodule-pull:
	@echo "==> submodule-pull: fast-forward each initialized submodule to its remote default branch"
	@set -u; \
	rc=0; \
	if [ ! -f .gitmodules ]; then \
	  echo "    no .gitmodules here -- nothing to pull"; \
	  exit 0; \
	fi; \
	raw=$$(git config -f .gitmodules --get-regexp '^submodule\..*\.path$$') || raw=''; \
	paths=$$(printf '%s\n' "$$raw" | awk 'NF { print $$2 }'); \
	if [ -z "$$paths" ]; then \
	  echo "    .gitmodules declares no submodule paths -- nothing to pull"; \
	  exit 0; \
	fi; \
	for p in $$paths; do \
	  if [ ! -e "$$p/.git" ]; then \
	    echo "    $$p: not initialized -- skipped (git submodule update --init -- $$p)"; \
	    continue; \
	  fi; \
	  dirty=$$(git -C "$$p" status --porcelain --untracked-files=no); \
	  if [ -n "$$dirty" ]; then \
	    echo "    $$p: uncommitted changes -- left untouched"; \
	    rc=1; continue; \
	  fi; \
	  symref=$$(git -C "$$p" ls-remote --symref origin HEAD 2>/dev/null) || { \
	    echo "    $$p: cannot reach its origin -- left untouched"; \
	    rc=1; continue; \
	  }; \
	  def=$$(printf '%s\n' "$$symref" | sed -n 's|^ref: refs/heads/\(.*\)[[:space:]]HEAD$$|\1|p' | head -n 1); \
	  if [ -z "$$def" ]; then \
	    echo "    $$p: cannot determine origin's default branch -- left untouched"; \
	    rc=1; continue; \
	  fi; \
	  if ! git -C "$$p" fetch -q origin "+refs/heads/$$def:refs/remotes/origin/$$def"; then \
	    echo "    $$p: fetching origin/$$def failed -- left untouched"; \
	    rc=1; continue; \
	  fi; \
	  old=$$(git -C "$$p" rev-parse HEAD); \
	  new=$$(git -C "$$p" rev-parse "refs/remotes/origin/$$def"); \
	  olds=$$(git -C "$$p" rev-parse --short "$$old"); \
	  news=$$(git -C "$$p" rev-parse --short "$$new"); \
	  if [ "$$old" = "$$new" ]; then \
	    echo "    $$p: up to date ($$olds, origin/$$def)"; \
	    continue; \
	  fi; \
	  if ! git -C "$$p" merge-base --is-ancestor "$$old" "$$new"; then \
	    echo "    $$p: local commits do not fast-forward to origin/$$def -- left untouched"; \
	    echo "        HEAD $$olds, origin/$$def $$news"; \
	    rc=1; continue; \
	  fi; \
	  branch=$$(git -C "$$p" symbolic-ref --quiet --short HEAD 2>/dev/null) || branch=''; \
	  if [ -n "$$branch" ]; then \
	    git -C "$$p" merge --ff-only -q "refs/remotes/origin/$$def" || { \
	      echo "    $$p: fast-forwarding branch '$$branch' to origin/$$def failed -- left untouched"; \
	      rc=1; continue; \
	    }; \
	  else \
	    git -C "$$p" checkout -q --detach "$$new" || { \
	      echo "    $$p: checking out origin/$$def failed -- left untouched"; \
	      rc=1; continue; \
	    }; \
	  fi; \
	  echo "    $$p: $$olds -> $$news"; \
	done; \
	echo ""; \
	echo "    A submodule that moved leaves this superproject's gitlink MODIFIED."; \
	echo "    Record it with:  make claude-publish   (or: make submodule-publish SUBMODULE=<path>)"; \
	if [ "$$rc" != 0 ]; then \
	  echo ""; \
	  echo "    At least one submodule was left untouched (see above); nothing was forced."; \
	fi; \
	exit $$rc

submodule-push:
	@echo "==> git submodule foreach git push"
	@git submodule foreach git push

# bin/submodule-publish holds the invariant that gives this repo's gitlinks
# their meaning: a commit recorded here is one every other clone can fetch.
# The logic lives in a script rather than a recipe so it can be tested without
# make -- see tests/submodule/publish-smoke.zsh.  SUBMODULE_PUBLISH is spelled
# from MAKEFILE_LIST so the target works under `make -f /path/to/Makefile' from
# another directory, which is exactly how the test drives it.
SUBMODULE_PUBLISH := $(abspath $(dir $(firstword $(MAKEFILE_LIST))))/bin/submodule-publish

claude-publish:
	@$(SUBMODULE_PUBLISH) claude

remindme-publish:
	@$(SUBMODULE_PUBLISH) remindme/private

submodule-publish:
	@if [ -z "$(SUBMODULE)" ]; then \
	  echo "usage: make submodule-publish SUBMODULE=<path>" >&2; \
	  echo "   or: make claude-publish | make remindme-publish" >&2; \
	  exit 2; \
	fi
	@$(SUBMODULE_PUBLISH) $(SUBMODULE)

# Copy the Mac's live Espanso snippets from Proton Drive into this checkout.
# CLOUD_DRIVE_LINK, set in ~/.secrets.env, is the Proton Drive root (the
# CloudStorage folder). Espanso on the Mac reads that tree, not this repo.
# base.yml is a normal file in the public superproject; private.yml belongs
# to the espanso/private submodule, which must already be checked out on a
# branch (make submodule-publish cannot record a detached HEAD). This target
# only copies. Commit base.yml here, commit private.yml inside the submodule,
# then record the submodule with: make submodule-publish SUBMODULE=espanso/private
espanso-sync-from-cloud:
	@set -e; \
	if [ ! -f "$(HOME)/.secrets.env" ]; then \
	  echo "espanso-sync-from-cloud: ~/.secrets.env is missing" >&2; \
	  exit 1; \
	fi; \
	set -a; . "$(HOME)/.secrets.env"; set +a; \
	if [ -z "$${CLOUD_DRIVE_LINK:-}" ]; then \
	  echo "espanso-sync-from-cloud: CLOUD_DRIVE_LINK is not set in ~/.secrets.env" >&2; \
	  exit 1; \
	fi; \
	src="$${CLOUD_DRIVE_LINK}/espanso/match"; \
	if [ ! -f "$$src/base.yml" ] || [ ! -f "$$src/private.yml" ]; then \
	  echo "espanso-sync-from-cloud: Proton Drive espanso match dir is missing base.yml or private.yml" >&2; \
	  exit 1; \
	fi; \
	if [ ! -e espanso/private/.git ]; then \
	  echo "espanso-sync-from-cloud: espanso/private is not initialized" >&2; \
	  echo "    git submodule update --init -- espanso/private" >&2; \
	  exit 1; \
	fi; \
	branch=$$(git -C espanso/private symbolic-ref --quiet --short HEAD 2>/dev/null) || branch=; \
	if [ -z "$$branch" ]; then \
	  echo "espanso-sync-from-cloud: espanso/private is on a detached HEAD" >&2; \
	  echo "    git -C espanso/private checkout main && git -C espanso/private merge --ff-only origin/main" >&2; \
	  exit 1; \
	fi; \
	sync_one() { \
	  if cmp -s "$$1" "$$2"; then \
	    echo "    unchanged $$2"; \
	  else \
	    cp "$$1" "$$2"; \
	    echo "    updated   $$2"; \
	  fi; \
	}; \
	sync_one "$$src/base.yml" espanso/match/base.yml; \
	sync_one "$$src/private.yml" espanso/private/private.yml

.PHONY: setup-keyd
# Guix System detection for setup-keyd.
#
# Deliberately NOT PACKAGE_MANAGER: that detects an INSTALLED package manager,
# not the OS, and guix installs happily on top of any distro -- Pop!_OS here.
#
# The probe order above happens to save us today: apt is assigned after guix,
# and last match wins, so a Pop!_OS box with guix installed still reports
# `apt`. But that is incidental. It relies both on assignment order and on the
# distro's native manager being one of the ones probed; on a distro using
# apk/zypper/nix, guix would win and this target would wrongly refuse to run
# on a machine where it works fine.
#
# /run/current-system is a direct test of the OS, so use that instead.
GUIX_SYSTEM := $(wildcard /run/current-system)

# This target runs under sudo, where HOME=/root -- but the keyd binary lives in
# the INVOKING user's guix home profile. Expanding $(HOME) here once produced a
# dangling /usr/local/bin/keyd -> /root/.guix-home/... and a silent 203/EXEC
# crash loop that went unnoticed because GNOME's ctrl:swapcaps masked it.
# Lazy `=`, not `:=`: a simple assignment runs getent at PARSE time, on every
# make invocation -- and macOS has no getent, so every target printed
# "getent: command not found" before doing anything. setup-keyd is
# Linux-only, so defer the lookup until the recipe below expands it.
REAL_HOME = $(shell getent passwd $${SUDO_USER:-$$USER} 2>/dev/null | cut -d: -f6)

setup-keyd:
ifeq ($(filter orbstack wsl,$(flavor)),)
ifneq ($(GUIX_SYSTEM),)
	@echo ""
	@echo "  *** setup-keyd is not for Guix System ***"
	@echo ""
	@echo "  Every step of this target assumes systemd and the FHS:"
	@echo "    /usr/local/bin           does not exist (no FHS)"
	@echo "    /etc/systemd/system      does not exist (Shepherd, not systemd)"
	@echo "    systemctl                does not exist"
	@echo "    ~/.guix-home/profile/bin is the USER profile; keyd needs root"
	@echo "                             for /dev/input/event* and /dev/uinput"
	@echo ""
	@echo "  On Guix, keyd is a SYSTEM service and belongs in your system"
	@echo "  config, not in dotfiles. Guix packages keyd but ships no"
	@echo "  keyd-service-type, so it is a hand-written shepherd-service"
	@echo "  alongside kernel-module-loader (uinput) and an etc-service-type"
	@echo "  entry for /etc/keyd/default.conf."
	@echo ""
	@echo "  That already exists in system/geeeks.scm, with (auto-start? #t)"
	@echo "  as of 2026-08-08 -- the config proved itself across many hand-"
	@echo "  started boots first. So on this class there is NOTHING to set up:"
	@echo "  keyd is running, or 'make reconfigure' brings it up."
	@echo ""
	@echo "  The care now belongs on EDITS to %keyd-config, which take effect"
	@echo "  at boot rather than when you choose to start them. Test one on"
	@echo "  the running system before reconfiguring:"
	@echo ""
	@echo "    sudo herd restart keyd"
	@echo "    # confirm Caps acts as Control, and that C-a and C-f still"
	@echo "    # reach applications as control characters (no arrow layer)"
	@echo ""
	@echo "  (Two things catch a bad keyd either way: ctrl:swapcaps in the"
	@echo "  system keyboard-layout works with keyd dead, and GRUB still"
	@echo "  lists the previous generation.)"
	@echo ""
	@exit 1
else
	@echo "Automating system-level links for keyd..."
	mkdir -p /etc/keyd
	ln -sf $(REAL_HOME)/.guix-home/profile/bin/keyd /usr/local/bin/keyd
	ln -sf $(shell pwd)/keyd.conf /etc/keyd/default.conf
	ln -sf $(shell pwd)/keyd.service /etc/systemd/system/keyd.service
	systemctl daemon-reload
	@# reset-failed: a prior dangling symlink left the unit in a start-limit
	@# lockout; without this, enable --now can refuse to start it.
	systemctl reset-failed keyd 2>/dev/null || true
	systemctl enable --now keyd
	@echo "Done! Emacs keys and Caps/Ctrl swap are now live."
	@echo ""
	@echo "If GNOME is also swapping (double-swap = keys look UNswapped), clear"
	@echo "it as your normal user (gsettings talks to the user session, not root):"
	@echo "  gsettings set org.gnome.desktop.input-sources xkb-options '[]'"
endif
else
	@echo "OrbStack container detected: keyd cannot control the Mac keyboard here."
	@echo "Configure keybindings on the macOS host instead; no container setup is needed."
endif

.PHONY: setup-timezone check-timezone
# System timezone for foreign-distro hosts (orb-guix and other Debian/Ubuntu
# boxes running Guix Home).  Guix Home is per-user and cannot touch /etc, so
# the zone lives in the distro's /etc/localtime symlink, which these targets
# manage.  A named zone rather than a fixed offset: America/New_York follows
# EDT (GMT-4) / EST (GMT-5) automatically.  On Guix System the zone is
# declarative instead -- the (timezone ...) field in system/geeeks.scm.
TIMEZONE ?= America/New_York

setup-timezone:
ifneq ($(GUIX_SYSTEM),)
	@echo "Guix System: set (timezone \"$(TIMEZONE)\") in system/geeeks.scm, then 'make reconfigure'."
	@exit 1
else
	@test -f /usr/share/zoneinfo/$(TIMEZONE) || { \
	  echo "  *** unknown zone $(TIMEZONE): no /usr/share/zoneinfo/$(TIMEZONE) ***"; exit 1; }
	ln -sfn /usr/share/zoneinfo/$(TIMEZONE) /etc/localtime
	@# Debian's tzdata reads /etc/timezone on upgrade; keep it in agreement.
	echo $(TIMEZONE) > /etc/timezone
	@$(MAKE) --no-print-directory check-timezone
endif

check-timezone:
	@zone=$$(readlink /etc/localtime | sed 's|.*/zoneinfo/||'); \
	if [ "$$zone" = "$(TIMEZONE)" ]; then \
	  echo "  ok: /etc/localtime -> $$zone ($$(date +'%Z, UTC%:z'))"; \
	else \
	  echo "  *** /etc/localtime -> $${zone:-?}, expected $(TIMEZONE); run: sudo make setup-timezone ***"; \
	  exit 1; \
	fi

.PHONY: setup-locale check-locale
# System locale for foreign-distro hosts (orb-guix, WSL and other Debian/Ubuntu
# boxes running Guix Home).  .shared.zshrc exports LC_ALL/LANG=$(LOCALE), but
# the distro's own binaries (/bin/bash, apt, ...) link the distro glibc, which
# ignores GUIX_LOCPATH and only sees locales generated under /usr/lib/locale.
# A bare Debian image has just C, C.utf8 and POSIX, so every such process warns
#   bash: warning: setlocale: LC_ALL: cannot change locale (en_US.UTF-8)
# These targets generate the locale on the distro side.  On Guix System the
# locale is declarative instead -- the (locale ...) field of the system config.
LOCALE ?= en_US.UTF-8
# The charset half of LOCALE, e.g. UTF-8: the second column of /etc/locale.gen.
LOCALE_CHARSET = $(lastword $(subst ., ,$(LOCALE)))
# Runs a distro tool with none of Guix Home's environment.  locale-gen calls
# localedef by name, and Guix's localedef (first on PATH) writes the archive to
# /run/current-system/locale, which exists only on Guix System -- so the locale
# is silently never built.  PERL5LIB likewise points debconf at Guix's perl
# modules.  LC_ALL=C because the locale being generated does not exist yet.
DISTRO_ENV = env -u PERL5LIB PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C DEBIAN_FRONTEND=noninteractive

setup-locale:
ifneq ($(GUIX_SYSTEM),)
	@echo "Guix System: set (locale \"$(LOCALE)\") in the system config, then 'make reconfigure'."
	@exit 1
else ifeq ($(PACKAGE_MANAGER),apt)
	@# Container images ship with /var/lib/apt/lists emptied, so refresh first.
	$(DISTRO_ENV) apt-get update
	$(DISTRO_ENV) apt-get install -y locales
	@# Uncomment the entry Debian ships commented out; append it if absent.
	sed -i 's/^# *\($(LOCALE) \)/\1/' /etc/locale.gen
	grep -qx '$(LOCALE) $(LOCALE_CHARSET)' /etc/locale.gen || \
	  echo '$(LOCALE) $(LOCALE_CHARSET)' >> /etc/locale.gen
	$(DISTRO_ENV) locale-gen
	$(DISTRO_ENV) update-locale LANG=$(LOCALE)
	@$(MAKE) --no-print-directory check-locale
else
	@echo "setup-locale knows apt only (package manager here: $(PACKAGE_MANAGER));"
	@echo "generate $(LOCALE) with the distro's own tools."
	@exit 1
endif

# Asks /usr/bin/locale, the distro's, by full path: Guix Home puts its own
# locale first on PATH, and that one lists only C and POSIX however many
# locales the distro glibc has.  Compares names case- and dash-insensitively:
# glibc's locale -a prints en_US.utf8, macOS prints en_US.UTF-8.
check-locale:
	@lister=/usr/bin/locale; [ -x $$lister ] || lister=locale; \
	want=$$(echo '$(LOCALE)' | tr 'A-Z' 'a-z' | tr -d -); \
	if $$lister -a 2>/dev/null | tr 'A-Z' 'a-z' | tr -d - | grep -qxF "$$want"; then \
	  echo "  ok: locale $(LOCALE) is installed"; \
	else \
	  echo "  *** locale $(LOCALE) is not installed; run: sudo make setup-locale ***"; \
	  exit 1; \
	fi

.PHONY: setup-tailscale check-tailscale setup-container-tailscale check-container-tailscale setup-orbstack check-orbstack setup-guix-container check-guix-container guix-container-stop guix-container-restart setup-guix-github-key setup-guix-bitbucket-key setup-gpg-bridge check-gpg-bridge setup-radicle check-radicle agent-permissions check-agent-permissions setup-protondrive check-protondrive


# Proton Drive, the sync layer that replaced Dropbox.
#
# On WSL the installer is a WINDOWS program: the Drive client syncs for the
# Windows user, and the Linux side sees the result through /mnt/c.  There is no
# Linux Proton Drive client to install here, so this target reaches across the
# interop boundary and drives winget -- the first place in this Makefile that
# does, which is why the powershell invocation is spelled out rather than
# assumed.
#
#   -NoProfile              the user's PowerShell profile is irrelevant and slow
#   --accept-source-agreements   winget otherwise blocks on the msstore terms
#                                prompt and dies with 0x8a150042 under a pipe
#   --disable-interactivity      no TTY across the interop boundary
#
# Idempotent: winget list is the probe, so a second run reports and exits 0.
WIN_POWERSHELL := /mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe
PROTONDRIVE_WINGET_ID := Proton.ProtonDrive

setup-protondrive:
ifeq ($(flavor),wsl)
	@test -x $(WIN_POWERSHELL) || { \
	  echo "  *** no Windows PowerShell at $(WIN_POWERSHELL) ***"; \
	  echo "  Is /mnt/c mounted and WSL interop enabled?"; exit 1; }
	@if $(WIN_POWERSHELL) -NoProfile -Command \
	    "winget list --id $(PROTONDRIVE_WINGET_ID) --accept-source-agreements --disable-interactivity" \
	    2>/dev/null | grep -q '$(PROTONDRIVE_WINGET_ID)'; then \
	  echo "Proton Drive already installed (winget id $(PROTONDRIVE_WINGET_ID))"; \
	else \
	  echo "==> installing Proton Drive via winget"; \
	  $(WIN_POWERSHELL) -NoProfile -Command \
	    "winget install --id $(PROTONDRIVE_WINGET_ID) --accept-source-agreements --accept-package-agreements --disable-interactivity"; \
	fi
	@echo ""
	@echo "--- NEXT STEP: sign in and let it sync ---"
	@echo "Proton Drive is a GUI app: launch it on Windows, sign in, and wait for"
	@echo "the first sync.  Until then the folder below does not exist."
	@echo "Then run: make check-protondrive"
else ifeq ($(os),$(OS_MAC))
	@echo "macOS: Proton Drive is installed from the app, not winget."
	@echo "Startup and the espanso handoff are already owned by:"
	@echo "  bin/protondrive-ensure-running.sh"
	@echo "  bin/ensure-proton-and-espanso.sh"
else
	@echo "No Proton Drive setup for this platform ($(os)/$(flavor))."
endif

# Report where Proton Drive actually landed.  The Windows client syncs to a
# per-user folder whose name it decides; probe rather than hardcode, and print
# the path so the espanso handoff can be pointed at it.
check-protondrive:
ifeq ($(flavor),wsl)
	@found=0; \
	for d in /mnt/c/Users/*/"Proton Drive" /mnt/c/Users/*/ProtonDrive; do \
	  if [ -d "$$d" ]; then echo "    sync folder: $$d"; found=1; fi; \
	done; \
	if [ "$$found" = 0 ]; then \
	  echo "    no Proton Drive sync folder yet -- sign in on Windows first"; \
	fi
	@if $(WIN_POWERSHELL) -NoProfile -Command \
	    "winget list --id $(PROTONDRIVE_WINGET_ID) --accept-source-agreements --disable-interactivity" \
	    2>/dev/null | grep -q '$(PROTONDRIVE_WINGET_ID)'; then \
	  echo "    winget:      $(PROTONDRIVE_WINGET_ID) installed"; \
	else \
	  echo "    winget:      NOT installed (run: make setup-protondrive)"; \
	fi
else
	@echo "check-protondrive: WSL only ($(os)/$(flavor) here)."
endif

.PHONY: setup-cloud-dirs check-cloud-dirs cloud-sync

# The cloud-backed home directories: ~/Org/<location>, ~/MindMaps and
# ~/.freeplane (links into Proton Drive), plus ~/Obsidian (a real directory,
# filled by Obsidian Sync rather than Proton).  bin/cloud-dirs.sh holds the
# layout, the per-platform discovery, and the reasoning; these are thin wrappers
# so that `make' stays the one interface.
#
# check- is advisory on purpose: it prints what is missing and exits 0, which is
# why apply-guix-packages/apply-guix-desktop-gnome/apply-guix-desktop/setup-non-guix can all call it without a fresh
# machine losing its reconfigure over an unmounted cloud folder.  --strict is
# for the test suite.
setup-cloud-dirs:
	@bash bin/cloud-dirs.sh setup

check-cloud-dirs:
	@bash bin/cloud-dirs.sh check

# Linux only -- macOS and WSL have a native Proton client that owns the folder.
# RESYNC=1 establishes the bisync baseline, which a first run needs.
cloud-sync:
	@bash bin/cloud-sync.sh $(if $(RESYNC),--resync,) $(if $(DRY_RUN),--dry-run,)

# The credential half of the same story.  rclone's protondrive backend has no
# OAuth, so `rclone config' takes the real Proton ACCOUNT password -- which in
# one-password mode also derives the mailbox keys -- and stores it "obscured",
# which `rclone reveal' undoes.  Once a login has cached a session in the
# remote, the password is no longer needed; cloud-creds-strip removes it and
# proves the sync still works, restoring the config if it does not.
# bin/cloud-creds.sh holds the reasoning.
#
# check- is advisory here too, for the same reason check-cloud-dirs is.
.PHONY: check-cloud-creds cloud-creds-strip cloud-creds-login
check-cloud-creds:
	@bash bin/cloud-creds.sh check

# The recovery path, as one command.  A session expires months after setup and
# surfaces as a failing `make cloud-sync', so bin/cloud-sync.sh diagnoses that
# case and names this target rather than leaving the steps to memory.
cloud-creds-login:
	@bash bin/cloud-creds.sh login

cloud-creds-strip:
	@bash bin/cloud-creds.sh strip $(if $(DRY_RUN),--dry-run,)

# The cloud test suites.  Both hermetic -- dirs-smoke uses a scratch HOME and a
# scratch stand-in for the Proton root; creds-smoke puts a stub rclone in front
# of the real one on PATH -- so neither needs an account, a network or rclone
# itself.  Kept out of `make check' for the same reason check-tasks-tests is: `check'
# reports on THIS machine's state, while these prove the scripts' behaviour.
.PHONY: check-cloud-tests
check-cloud-tests:
	@./tests/cloud/dirs-smoke.zsh
	@./tests/cloud/creds-smoke.zsh

# The external store/database volumes must be restored together when moving
# machines. Compose deliberately refuses to silently replace a missing store.
setup-guix-container:
	 $(GUIX_DOCKER) volume create guix-dev-home
	 $(GUIX_DOCKER) compose -f compose.guix.yaml up -d
	 $(GUIX_DOCKER) exec orb-guix sh -lc 'guix package --install make git zsh less curl grep python openssh socat guile nss-certs procps --install-from-expression="(@ (gnu packages base) glibc-utf8-locales)"'
	 $(GUIX_DOCKER) exec orb-guix sh -lc 'make setup-timezone'
	 $(MAKE) check-guix-container

# Create a key that belongs only to the persistent Guix container volume.  The
# private key never comes from the host and is never checked into this repo.
setup-guix-github-key: setup-guix-container
	 $(GUIX_DOCKER) exec -it orb-guix /root/dot_files/build-aux/setup-guix-github-key.sh

setup-guix-bitbucket-key: setup-guix-container
	 $(GUIX_DOCKER) exec -it orb-guix /root/dot_files/build-aux/setup-guix-github-key.sh bitbucket

# Stop and restart the container IN PLACE.  Neither goes through compose:
# `compose down' removes the container and `compose up' recreates it, a
# four-step dance (create under <id>_orb-guix, stop, remove, rename) that
# strands the container under its temporary name if cut short -- see
# guix-container-heal in .aliases.  Recreating is only needed when
# compose.guix.yaml changes, and setup-guix-container does that.
#
# The stop timeout is longer than docker's 10 s default so the agent
# sessions inside (tmux, claude, agy, codex) can exit on their own before
# SIGKILL.  On start the entrypoint brings back guix-daemon, the gpg bridge,
# tailscaled and the registered agent sessions (build-aux/guix-container-*).
GUIX_CONTAINER_STOP_TIMEOUT ?= 30

# docker stop/restart print nothing until the container is down, so say up
# front that the silence is the grace period and not a hang.
guix-container-stop:
	 @echo "==> stopping orb-guix: up to $(GUIX_CONTAINER_STOP_TIMEOUT) s of silence while its sessions exit (then SIGKILL)"
	 $(GUIX_DOCKER) stop -t $(GUIX_CONTAINER_STOP_TIMEOUT) orb-guix
	 @echo "orb-guix stopped; 'orb-guix' or 'make guix-container-restart' starts it again"

guix-container-restart:
	 @echo "==> restarting orb-guix: up to $(GUIX_CONTAINER_STOP_TIMEOUT) s of silence while its sessions exit (then SIGKILL)"
	 $(GUIX_DOCKER) restart -t $(GUIX_CONTAINER_STOP_TIMEOUT) orb-guix
	 $(GUIX_DOCKER) compose -f compose.guix.yaml ps

# Commit signing inside orb-guix through the Mac's gpg-agent.
#
# OrbStack refuses connections to a macOS Unix socket bind-mounted into a
# container, so the socket travels as TCP instead: a LaunchAgent runs socat on
# 127.0.0.1:$(GPG_BRIDGE_PORT) in front of the agent's restricted extra socket,
# and build-aux/guix-container-gpg-bridge.sh turns host.docker.internal:PORT
# back into /root/.gnupg/S.gpg-agent.  The container gets the public key and
# ownertrust only; the secret key stays on the Mac.  Unlike the OrbStack plist,
# this one is a template (socat's brew prefix, the socket path), so the drift
# check compares against a fresh render.  GPG_BRIDGE_PORT must match
# GPG_AGENT_BRIDGE in compose.guix.yaml.
GPG_BRIDGE_LABEL     := com.durantschoon.gpg-agent-bridge
GPG_BRIDGE_PLIST_SRC := system/launchd/$(GPG_BRIDGE_LABEL).plist
GPG_BRIDGE_PLIST_DST := $(HOME)/Library/LaunchAgents/$(GPG_BRIDGE_LABEL).plist
GPG_BRIDGE_PORT      := 45123
GPG_BRIDGE_SOCAT     := $(firstword $(wildcard /opt/homebrew/bin/socat /usr/local/bin/socat))
GPG_SIGNING_KEY      := $(shell git config -f .gitconfig user.signingkey 2>/dev/null)
render-gpg-bridge-plist = sed -e 's|@SOCAT@|$(GPG_BRIDGE_SOCAT)|' -e 's|@PORT@|$(GPG_BRIDGE_PORT)|' \
	  -e "s|@SOCKET@|$$(gpgconf --list-dirs agent-extra-socket)|" $(GPG_BRIDGE_PLIST_SRC)

setup-gpg-bridge:
ifneq ("$(os)","$(OS_MAC)")
	@echo "  *** setup-gpg-bridge is mac-only (detected $(os)) ***"
	@exit 1
else
	@test -n "$(GPG_BRIDGE_SOCAT)" || { echo "  *** socat not found: brew install socat ***"; exit 1; }
	@echo "==> installing the gpg-agent bridge LaunchAgent (127.0.0.1:$(GPG_BRIDGE_PORT))"
	@gpgconf --launch gpg-agent
	@mkdir -p "$(HOME)/Library/LaunchAgents"
	@$(render-gpg-bridge-plist) > $(GPG_BRIDGE_PLIST_DST)
	@launchctl bootout gui/$$(id -u)/$(GPG_BRIDGE_LABEL) 2>/dev/null || true
	@launchctl bootstrap gui/$$(id -u) $(GPG_BRIDGE_PLIST_DST)
	@# First, so its no-autostart is in place before the import below runs gpg.
	@echo "==> (re)starting the container end (the entrypoint also starts it on every container start)"
	@# Detached, so wait for the NEW listener: the old socat answers until the
	@# restart kills it, hence the socket must also be newer than the marker.
	@$(GUIX_DOCKER) exec orb-guix touch /tmp/gpg-bridge.restart
	@$(GUIX_DOCKER) exec -d orb-guix /root/dot_files/build-aux/guix-container-gpg-bridge.sh --restart
	@echo "==> waiting up to 15 s for the container end to answer"
	@for i in $$(seq 15); do \
	  $(GUIX_DOCKER) exec orb-guix sh -lc 'test /root/.gnupg/S.gpg-agent -nt /tmp/gpg-bridge.restart \
	    && gpg-connect-agent "GETINFO version" /bye 2>/dev/null | grep -q "^D "' && exit 0; \
	  sleep 1; \
	done; echo "    (container end not answering after 15 s; the check below says why)"
	@echo "==> importing the public key $(GPG_SIGNING_KEY) and its ownertrust into orb-guix"
	@gpg --export $(GPG_SIGNING_KEY) | $(GUIX_DOCKER) exec -i orb-guix sh -lc 'gpg --batch --quiet --import'
	@gpg --export-ownertrust | grep "^$$(gpg --with-colons --fingerprint $(GPG_SIGNING_KEY) | awk -F: '/^fpr/{print $$10; exit}'):" \
	  | $(GUIX_DOCKER) exec -i orb-guix sh -lc 'gpg --batch --quiet --import-ownertrust'
	@$(MAKE) --no-print-directory check-gpg-bridge
endif

check-gpg-bridge:
	@echo "==> gpg-agent bridge into orb-guix"
ifneq ("$(os)","$(OS_MAC)")
	@echo "    skipped: mac-only (detected $(os))"
else
	@rc=0; \
	if [ ! -f $(GPG_BRIDGE_PLIST_DST) ]; then \
	  rc=1; echo "    [--] LaunchAgent : not deployed; fix: make setup-gpg-bridge"; \
	elif ! $(render-gpg-bridge-plist) | diff -u - $(GPG_BRIDGE_PLIST_DST) > /dev/null; then \
	  rc=1; echo "    [--] LaunchAgent : deployed plist differs from a fresh render; fix: make setup-gpg-bridge"; \
	elif ! launchctl print gui/$$(id -u)/$(GPG_BRIDGE_LABEL) 2>/dev/null | grep -q 'state = running'; then \
	  rc=1; echo "    [--] LaunchAgent : loaded but not running; see: launchctl print gui/$$(id -u)/$(GPG_BRIDGE_LABEL)"; \
	else \
	  echo "    [ok] LaunchAgent : socat on 127.0.0.1:$(GPG_BRIDGE_PORT)"; \
	fi; \
	if ! $(GUIX_DOCKER) exec orb-guix sh -lc 'gpg-connect-agent "GETINFO version" /bye' 2>/dev/null | grep -q '^D '; then \
	  rc=1; echo "    [--] container   : gpg in orb-guix cannot reach the Mac agent"; \
	  echo "         fix: make setup-gpg-bridge  (or gpgconf --launch gpg-agent here, if the Mac agent is down)"; \
	else \
	  echo "    [ok] container   : /root/.gnupg/S.gpg-agent answers from the Mac agent"; \
	fi; \
	grip=$$(gpg --with-colons --with-keygrip --list-keys $(GPG_SIGNING_KEY) | awk -F: '/^grp/{print $$10; exit}'); \
	if ! $(GUIX_DOCKER) exec orb-guix sh -lc "gpg --list-keys $(GPG_SIGNING_KEY) >/dev/null 2>&1 && gpg-connect-agent 'HAVEKEY $$grip' /bye" 2>/dev/null | grep -qx OK; then \
	  rc=1; echo "    [--] signing key : $(GPG_SIGNING_KEY) not usable in orb-guix; fix: make setup-gpg-bridge"; \
	else \
	  echo "    [ok] signing key : $(GPG_SIGNING_KEY) held by the Mac agent (secret part stays on the Mac)"; \
	fi; \
	echo "    next: if signing inside orb-guix fails or needs unlocking,"; \
	echo "          run make unlock-gpg from ~/dot_files in a LOCAL terminal on the"; \
	echo "          enclosing Mac (minius), outside the container. Complete the prompt,"; \
	echo "          then retry signing inside the container and answer any Mac pinentry window."; \
	echo "    note: this check verifies the bridge and key presence, not unlocked signing."; \
	echo "    note: the container has its own passphrase cache and cannot choose where it is"; \
	echo "          asked; see docs/GPG.md, \"Signing inside the orb-guix container\""; \
	exit $$rc
endif

# orb-guix as its own tailnet node, so other machines reach it with
# `ssh root@$(CONTAINER_TS_HOSTNAME)' (Tailscale SSH; the container has no sshd).
# build-aux/guix-container-tailscale.sh installs the static binary and runs
# tailscaled in userspace mode; the entrypoint starts it on every container
# start.  Runs from the Mac (through docker exec) or from inside the container,
# recognised by TASK_CONTAINER_SELF (JOB_CONTAINER_SELF, its name before
# 2026-12-06, which compose.guix.yaml still sets) or, for a container created
# before compose set that, by /.dockerenv.  `tailscale up' prints a URL to
# open once; the node's identity then lives on the guix-dev-home volume.
CONTAINER_TS_HOSTNAME ?= orb-guix
CONTAINER_TS_SCRIPT   := /root/dot_files/build-aux/guix-container-tailscale.sh
CONTAINER_TS          := /root/.local/bin/tailscale
IN_CONTAINER := $(or $(TASK_CONTAINER_SELF),$(JOB_CONTAINER_SELF),$(wildcard /.dockerenv))
ctr-exec    = $(if $(IN_CONTAINER),,$(GUIX_DOCKER) exec $(1) orb-guix)
ctr-exec-bg = $(if $(IN_CONTAINER),setsid,$(GUIX_DOCKER) exec -d orb-guix)

setup-container-tailscale:
	@echo "==> installing Tailscale in orb-guix"
	@$(call ctr-exec,) /bin/sh $(CONTAINER_TS_SCRIPT) --install
	@echo "==> (re)starting tailscaled (userspace networking)"
	@$(ctr-exec-bg) /bin/sh $(CONTAINER_TS_SCRIPT) --restart >/dev/null 2>&1 &
	@sleep 3
	@echo "==> logging in: open the URL it prints"
	@$(call ctr-exec,-it) $(CONTAINER_TS) up --ssh --hostname=$(CONTAINER_TS_HOSTNAME)
	@$(MAKE) --no-print-directory check-container-tailscale

check-container-tailscale:
	@echo "==> Tailscale in orb-guix"
	@rc=0; \
	if ! $(call ctr-exec,) test -x $(CONTAINER_TS); then \
	  echo "    [--] binary  : not installed; fix: make setup-container-tailscale"; exit 1; \
	fi; \
	echo "    [ok] binary  : $$($(call ctr-exec,) $(CONTAINER_TS) version | head -1)"; \
	if st=$$($(call ctr-exec,) $(CONTAINER_TS) status --json 2>/dev/null); then \
	  state=$$(printf '%s' "$$st" | sed -n 's/.*"BackendState": *"\([^"]*\)".*/\1/p' | head -1); \
	  if [ "$$state" = Running ]; then \
	    echo "    [ok] node    : running; ssh root@$(CONTAINER_TS_HOSTNAME) from the tailnet"; \
	  else \
	    rc=1; echo "    [--] node    : $${state:-unknown}; fix: make setup-container-tailscale (log in)"; \
	  fi; \
	else \
	  rc=1; echo "    [--] daemon  : tailscaled not answering; check ~/.local/state/tailscale/tailscaled.log"; \
	fi; \
	exit $$rc

# The Radicle node (rad://... remotes, e.g. the GIPS submodule of
# Repos/enveloped/eGIPS) as a LaunchAgent, so it is up after a reboot instead
# of only when someone remembered `rad node start'.  On the Guix hosts the
# 'radicle' layer in home/common.scm installs rad/radicle-node/git-remote-rad
# and declares a `radicle-node' Shepherd service instead; setup-radicle there
# (re)starts that service.  A template like the gpg bridge
# (radicle-node's brew prefix, the log path), so the drift check compares
# against a fresh render.  setup stops a node that is already running --
# typically one from `rad node start' -- because two nodes cannot share
# ~/.radicle/node/control.sock.  setup-radicle also installs missing tools,
# creates the identity with interactive `rad auth' when needed, and guides a
# protected-key service setup.  check-radicle only reads: it is part of
# `make check', which must stay free of side effects and prompts.
RADICLE_LABEL       := com.durantschoon.radicle-node
RADICLE_PLIST_SRC   := system/launchd/$(RADICLE_LABEL).plist
RADICLE_PLIST_DST   := $(HOME)/Library/LaunchAgents/$(RADICLE_LABEL).plist
RADICLE_SYSTEMD_SRC := system/systemd/radicle-node.service
RADICLE_SYSTEMD_DST := $(HOME)/.config/systemd/user/radicle-node.service
RADICLE_NODE_BIN    := $(firstword $(wildcard /opt/homebrew/bin/radicle-node /usr/local/bin/radicle-node $(HOME)/.local/bin/radicle-node $(HOME)/.radicle/bin/radicle-node) $(shell command -v radicle-node 2>/dev/null))
# Stage executors run `make check' from linked worktrees, and the deployed plist must
# compare equal from all of them, so name the script in the MAIN checkout (git common dir).
RADICLE_SERVICE_BIN := $(or $(patsubst %/.git,%,$(shell git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)),$(CURDIR))/bin/radicle-node-service
RADICLE_HOME        := $(or $(RAD_HOME),$(HOME)/.radicle)
RADICLE_LOG         := $(RADICLE_HOME)/node/node.log
render-radicle-plist   = sed -e 's|@RADICLE_NODE@|$(RADICLE_NODE_BIN)|' \
	  -e 's|@RADICLE_SERVICE@|$(RADICLE_SERVICE_BIN)|' \
	  -e 's|@PATH@|$(patsubst %/,%,$(dir $(RADICLE_NODE_BIN))):/usr/bin:/bin:/usr/sbin:/sbin|' \
	  -e 's|@LOG@|$(RADICLE_LOG)|' $(RADICLE_PLIST_SRC)
# `make check-radicle' typed at a terminal offers to start a stopped node.
# Only then: as a prerequisite of `make check' (another goal) or a sub-make
# of setup-radicle (MAKELEVEL > 0) it stays read-only and never prompts.
# RADICLE_OFFER_START=0 turns the offer off.
RADICLE_OFFER_START ?= $(if $(and $(filter 0,$(MAKELEVEL)),$(filter check-radicle,$(MAKECMDGOALS)),$(if $(filter-out check-radicle,$(MAKECMDGOALS)),,1)),1,0)
# Start through the service manager when it owns the node: setup-radicle
# stops a hand-started `rad node start' node in favour of the service.  Fall
# back to `rad node start' only where no service is deployed.
radicle-start-node = \
	if [ "$(os)" = "$(OS_MAC)" ] && [ -f $(RADICLE_PLIST_DST) ]; then \
	  echo "==> launchctl kickstart gui/$$(id -u)/$(RADICLE_LABEL)"; \
	  launchctl bootstrap gui/$$(id -u) $(RADICLE_PLIST_DST) 2>/dev/null; \
	  launchctl kickstart gui/$$(id -u)/$(RADICLE_LABEL); \
	elif [ "$(os)" != "$(OS_MAC)" ] && command -v herd >/dev/null 2>&1 && herd status radicle-node >/dev/null 2>&1; then \
	  echo "==> herd start radicle-node"; herd start radicle-node; \
	elif [ "$(os)" != "$(OS_MAC)" ] && command -v systemctl >/dev/null 2>&1 && [ -f $(RADICLE_SYSTEMD_DST) ]; then \
	  echo "==> systemctl --user start radicle-node"; systemctl --user start radicle-node; \
	else \
	  echo "==> rad node start"; rad node start; \
	fi
render-radicle-systemd = sed -e 's|@RADICLE_NODE@|$(RADICLE_NODE_BIN)|' \
	  -e 's|@RADICLE_SERVICE@|$(RADICLE_SERVICE_BIN)|' \
	  -e 's|@PATH@|$(patsubst %/,%,$(dir $(RADICLE_NODE_BIN))):/usr/local/bin:/usr/bin:/bin|' \
	  -e 's|@LOG@|$(RADICLE_LOG)|' $(RADICLE_SYSTEMD_SRC)

# orb-guix (the Guix container under OrbStack) runs no Radicle: minius, the Mac
# hosting it, does all Radicle work (durant, 2026-11-20).  The Guix side is the
# radicle? session fact in home/common.scm; here every Radicle target becomes a
# one-line no-op, so `make check' passes and nothing installs, prompts or
# starts a node.  The smoke test passes RADICLE_SKIP= to exercise the real
# recipes on any host.
RADICLE_SKIP := $(if $(filter orbstack,$(flavor)),orb-guix,)

ifneq ($(RADICLE_SKIP),)
setup-radicle check-radicle:
	@echo "==> Radicle: skipped on $(RADICLE_SKIP) -- minius does all Radicle work"
else
setup-radicle check-radicle: export PATH := $(HOME)/.local/bin:$(HOME)/.radicle/bin:$(PATH)

.PHONY: radicle-deploy-if-needed
radicle-deploy-if-needed:
	@if [ -f "$(RADICLE_HOME)/node/credential-needs-deploy" ]; then \
	  echo "==> deploying the Guix Home Radicle service with passphrase support"; \
	  $(MAKE) --no-print-directory apply || exit; \
	  rm -f "$(RADICLE_HOME)/node/credential-needs-deploy"; \
	fi

setup-radicle:
	@if ! command -v rad >/dev/null 2>&1 || ! command -v git-remote-rad >/dev/null 2>&1 || [ -z "$(RADICLE_NODE_BIN)" ]; then \
	  echo "==> installing Radicle tools"; \
	  bash bin/install-radicle.sh || exit; \
	fi
	@command -v rad >/dev/null 2>&1 && command -v git-remote-rad >/dev/null 2>&1 || { \
	  echo "  *** Radicle tools are still unavailable; on Guix, run 'make apply-guix-packages' to deploy the radicle layer ***"; exit 1; }
	@if [ ! -f "$(RADICLE_HOME)/keys/radicle" ] || ! rad self --did >/dev/null 2>&1; then \
	  echo "==> creating the Radicle identity (rad auth)"; \
	  rad auth || exit; \
	fi
	@bash bin/radicle-key-setup
	@$(MAKE) --no-print-directory radicle-deploy-if-needed
ifeq ($(os),$(OS_MAC))
	@test -n "$(RADICLE_NODE_BIN)" || { echo "  *** radicle-node not found: brew install radicle ***"; exit 1; }
	@test -f "$(RADICLE_HOME)/keys/radicle" || { echo "  *** no Radicle identity: run 'rad auth' first ***"; exit 1; }
	@echo "==> installing the radicle-node LaunchAgent ($(RADICLE_NODE_BIN))"
	@mkdir -p "$(HOME)/Library/LaunchAgents" "$(RADICLE_HOME)/node"
	@$(render-radicle-plist) > $(RADICLE_PLIST_DST)
	@launchctl bootout gui/$$(id -u)/$(RADICLE_LABEL) 2>/dev/null || true
	@if pgrep -qx radicle-node; then \
	  echo "==> stopping the node that is already running (pid $$(pgrep -x radicle-node | tr '\n' ' '))"; \
	  rad node stop >/dev/null 2>&1 || pkill -x radicle-node || true; \
	  i=0; while pgrep -qx radicle-node && [ $$i -lt 20 ]; do sleep 0.5; i=$$((i+1)); done; \
	fi
	@launchctl bootstrap gui/$$(id -u) $(RADICLE_PLIST_DST)
	@i=0; until rad node status --only nid >/dev/null 2>&1 || [ $$i -ge 20 ]; do sleep 0.5; i=$$((i+1)); done
	@$(MAKE) --no-print-directory check-radicle
else ifneq (,$(shell command -v herd 2>/dev/null))
	@herd status >/dev/null 2>&1 || { \
	  echo "  *** user Shepherd is not running; the Radicle service cannot start here ***"; exit 1; }
	@herd status radicle-node >/dev/null 2>&1 || { \
	  echo "  *** no radicle-node Shepherd service here: run 'make apply-guix-packages' (Guix Home layer 'radicle') ***"; exit 1; }
	@test -f "$(RADICLE_HOME)/keys/radicle" || { echo "  *** no Radicle identity: run 'rad auth' first ***"; exit 1; }
	@if ! herd status radicle-node 2>/dev/null | grep -q 'It is running\|running since' && pgrep -x radicle-node >/dev/null; then \
	  echo "==> stopping the hand-started node (pid $$(pgrep -x radicle-node | tr '\n' ' '))"; \
	  rad node stop >/dev/null 2>&1 || pkill -x radicle-node || true; \
	  i=0; while pgrep -x radicle-node >/dev/null && [ $$i -lt 20 ]; do sleep 0.5; i=$$((i+1)); done; \
	fi
	@herd restart radicle-node
	@i=0; until rad node status --only nid >/dev/null 2>&1 || [ $$i -ge 20 ]; do sleep 0.5; i=$$((i+1)); done
	@$(MAKE) --no-print-directory check-radicle
else
	@test -n "$(RADICLE_NODE_BIN)" || { echo "  *** radicle-node not found: run 'make setup-radicle' ***"; exit 1; }
	@test -f "$(RADICLE_HOME)/keys/radicle" || { echo "  *** no Radicle identity: run 'rad auth' first ***"; exit 1; }
	@echo "==> installing the radicle-node systemd user service ($(RADICLE_NODE_BIN))"
	@mkdir -p "$(HOME)/.config/systemd/user" "$(RADICLE_HOME)/node"
	@$(render-radicle-systemd) > $(RADICLE_SYSTEMD_DST)
	@if command -v systemctl >/dev/null 2>&1; then \
	  systemctl --user daemon-reload; \
	  if pgrep -qx radicle-node; then \
	    echo "==> stopping the node that is already running (pid $$(pgrep -x radicle-node | tr '\n' ' '))"; \
	    rad node stop >/dev/null 2>&1 || pkill -x radicle-node || true; \
	    i=0; while pgrep -qx radicle-node && [ $$i -lt 20 ]; do sleep 0.5; i=$$((i+1)); done; \
	  fi; \
	  systemctl --user enable --now radicle-node; \
	  i=0; until rad node status --only nid >/dev/null 2>&1 || [ $$i -ge 20 ]; do sleep 0.5; i=$$((i+1)); done; \
	else \
	  echo "  *** systemctl not found; please start with 'rad node start' ***"; \
	fi
	@$(MAKE) --no-print-directory check-radicle
endif

check-radicle:
	@echo "==> Radicle"
	@rc=0; \
	if ! command -v rad >/dev/null 2>&1; then \
	  rc=1; echo "    [--] rad         : not installed; fix: make setup-radicle"; \
	else \
	  echo "    [ok] rad         : $$(rad --version)"; \
	fi; \
	if ! command -v git-remote-rad >/dev/null 2>&1; then \
	  rc=1; echo "    [--] git-remote-rad: missing, so 'git fetch' from rad:// fails; fix: make setup-radicle"; \
	else \
	  echo "    [ok] git-remote-rad: $$(command -v git-remote-rad)"; \
	fi; \
	if ! rad self --did >/dev/null 2>&1; then \
	  rc=1; echo "    [--] identity    : none; fix: rad auth"; \
	else \
	  echo "    [ok] identity    : $$(rad self --alias 2>/dev/null) $$(rad self --did)"; \
	fi; \
	if [ "$(os)" = "$(OS_MAC)" ]; then \
	  if [ ! -f $(RADICLE_PLIST_DST) ]; then \
	    rc=1; echo "    [--] LaunchAgent : not deployed (the node will not survive a reboot); fix: make setup-radicle"; \
	  elif ! $(render-radicle-plist) | diff -u - $(RADICLE_PLIST_DST) > /dev/null; then \
	    rc=1; echo "    [--] LaunchAgent : deployed plist differs from a fresh render; fix: make setup-radicle"; \
	  elif ! launchctl print gui/$$(id -u)/$(RADICLE_LABEL) 2>/dev/null | grep -q 'state = running'; then \
	    rc=1; echo "    [--] LaunchAgent : loaded but not running; see: launchctl print gui/$$(id -u)/$(RADICLE_LABEL)"; \
	    echo "         and: tail $(RADICLE_LOG)"; \
	  else \
	    echo "    [ok] LaunchAgent : $(RADICLE_LABEL) running"; \
	  fi; \
	elif command -v herd >/dev/null 2>&1; then \
	  if ! herd status >/dev/null 2>&1; then \
	    rc=1; echo "    [--] Shepherd    : user Shepherd not running"; \
	  elif ! herd status radicle-node >/dev/null 2>&1; then \
	    rc=1; echo "    [--] Shepherd    : no radicle-node service; fix: make apply-guix-packages (layer 'radicle')"; \
	  elif ! herd status radicle-node 2>/dev/null | grep -q 'It is running\|running since'; then \
	    rc=1; echo "    [--] Shepherd    : radicle-node service stopped; fix: make setup-radicle"; \
	  else \
	    echo "    [ok] Shepherd    : radicle-node service running"; \
	  fi; \
	elif command -v systemctl >/dev/null 2>&1; then \
	  if [ ! -f $(RADICLE_SYSTEMD_DST) ]; then \
	    rc=1; echo "    [--] systemd     : unit not deployed (the node will not survive a reboot); fix: make setup-radicle"; \
	  elif ! $(render-radicle-systemd) | diff -u - $(RADICLE_SYSTEMD_DST) > /dev/null; then \
	    rc=1; echo "    [--] systemd     : deployed unit differs from fresh render; fix: make setup-radicle"; \
	  elif ! systemctl --user is-active --quiet radicle-node 2>/dev/null; then \
	    rc=1; echo "    [--] systemd     : unit loaded but not active; see: systemctl --user status radicle-node"; \
	    echo "         and: tail $(RADICLE_LOG)"; \
	  else \
	    echo "    [ok] systemd     : radicle-node service running"; \
	  fi; \
	fi; \
	node_down=0; \
	if ! pgrep -x radicle-node >/dev/null 2>&1 || ! rad node status --only nid >/dev/null 2>&1; then \
	  rc=1; node_down=1; echo "    [--] node        : not running; fix: make setup-radicle"; \
	else \
	  peers=$$(rad node status 2>/dev/null | grep -c 'z6Mk.*✓' || true); \
	  echo "    [ok] node        : running, $$peers connected peer(s)"; \
	fi; \
	if [ $$node_down = 1 ] && [ "$(RADICLE_OFFER_START)" = 1 ] && [ -t 0 ] && [ -t 1 ] \
	   && command -v rad >/dev/null 2>&1 && rad self --did >/dev/null 2>&1; then \
	  printf '\n    Start the Radicle node now? [Y/n] '; read -r answer || answer=n; \
	  case "$$answer" in [nN]*) exit $$rc ;; esac; \
	  $(radicle-start-node) || exit $$rc; \
	  i=0; until rad node status --only nid >/dev/null 2>&1 || [ $$i -ge 20 ]; do sleep 0.5; i=$$((i+1)); done; \
	  echo; $(MAKE) --no-print-directory check-radicle; exit $$?; \
	fi; \
	exit $$rc
endif

agent-permissions:
	$(CURDIR)/bin/agent-permissions

check-agent-permissions:
	@sh tests/agent-permissions-smoke.sh
	@$(CURDIR)/bin/agent-permissions --check

.PHONY: check-link-dotfile
check-link-dotfile:
	@sh tests/link-dotfile-smoke.sh

.PHONY: check-skill-audit
check-skill-audit:
	@/usr/bin/python3 -I $(CURDIR)/bin/skill-audit check

.PHONY: snapshot-agents-skill-lock
snapshot-agents-skill-lock:
	@cp "$$HOME/.agents/.skill-lock.json" "$(CURDIR)/agents/skill-lock.json"
	@echo "snapshot: agents/skill-lock.json (commit it; skills reinstall from the sources and commits it names)"

# Reinstall missing skills from the lock (bin/skill-install, docs/AGENT-SKILLS.md).
# /usr/bin/python3 where it exists (macOS: not the pyenv shim), else python3
# (Guix has no /usr/bin/python3).  `make apply-guix-packages' runs setup-agent-skills only
# with INSTALL_AGENT_SKILLS=1, and a failure there only warns.
SKILL_PYTHON ?= $(or $(wildcard /usr/bin/python3),python3)

.PHONY: setup-agent-skills plan-agent-skills check-agent-skills-tests
setup-agent-skills:
	@$(SKILL_PYTHON) -I $(CURDIR)/bin/skill-install apply

plan-agent-skills:
	@$(SKILL_PYTHON) -I $(CURDIR)/bin/skill-install plan

# Hermetic (scratch HOME, local fixture repositories, no network); not in `make check'.
check-agent-skills-tests:
	@zsh tests/agent-skills/install-smoke.zsh

.PHONY: check-skill-provenance
check-skill-provenance:
	@$(CURDIR)/bin/skill-provenance "$(CURDIR)"

.PHONY: check-codex-skills
check-codex-skills:
	@sh tests/codex/skills-smoke.sh

.PHONY: setup-gemini-links check-gemini-links
setup-gemini-links: warn-dotfiles-home guard-non-guix-over-guix
	@$(CURDIR)/bin/setup-gemini-links "$(CURDIR)"

check-gemini-links:
	@sh tests/gemini/links-smoke.sh

.PHONY: setup-claude-skill-links check-claude-skill-links
setup-claude-skill-links: warn-dotfiles-home guard-non-guix-over-guix
	@$(CURDIR)/bin/setup-claude-skill-links "$(CURDIR)"

check-claude-skill-links:
	@sh tests/claude/skill-links-smoke.sh

# The problem-stack scripts (bin/prob-mark, bin/prob-tree, bin/prob-repo, bin/prob-notice-drain)
# on scratch stack files.  Hermetic, so kept out of `make check'.
.PHONY: check-prob-tests
check-prob-tests:
	@sh tests/prob/mark-smoke.sh
	@sh tests/prob/import-smoke.sh
	@sh tests/prob/job-line-smoke.sh
	@sh tests/prob/format2-smoke.sh
	@sh tests/prob/repo-smoke.sh

# The `pushahead` action of .mrconfig against throwaway repos (no mr binary,
# no network), and the `mr' wrapper in .aliases.
.PHONY: check-mr-tests
check-mr-tests:
	@python3 tests/mr/worktree-add.py
	@python3 tests/mr/pushahead.py
	@python3 tests/mr/multiple-directories.py

.PHONY: check-radicle-tests
check-radicle-tests:
	@sh tests/radicle-smoke.sh

.PHONY: check-zpdev check-fpdev
check-zpdev:
	@sh tests/zpdev/hooks.sh
	@sh tests/zpdev/stop.sh
# check-fpdev: the pre-stage-48 name, kept as an alias.
check-fpdev: check-zpdev

.PHONY: check-homebase
check-homebase:
	@bash tests/homebase/drain.sh
	@bash tests/homebase/push-private.sh
	@bash tests/homebase/watchdog.sh

.PHONY: check-worktrees
check-worktrees:
	@python3 tests/hygiene/worktrees.py
	@python3 tests/hygiene/unlisted.py
	@python3 tests/hygiene/list-smoke.py

# tmux-hygiene reads a session's task from JOB_TASK, else by cutting the repo
# slug from the session name.  Scratch directories, no tmux server.
.PHONY: check-tmux-hygiene
check-tmux-hygiene:
	$(call zefr_make,check-tmux-hygiene)

# shellcheck over bin/.  Scripts are chosen by shebang, not extension, so a new
# one is covered without editing a list: line 1 names sh, bash or dash, either
# directly (#!/bin/sh) or through env (#!/usr/bin/env bash, env -S ...).  zsh,
# python, perl and shebang-less files are counted as skipped.  Fails only on
# severity error; warnings are printed, not fatal.  Without shellcheck (the
# Guix ISO, a machine before its first apply) it says so and exits 0 without
# claiming a pass.  POSIX sh + POSIX grep: recipes run under /bin/sh.
# githooks/pre-commit applies the same shebang rule to staged bin/ files.
.PHONY: check-shell
check-shell:
	@if ! command -v shellcheck >/dev/null 2>&1; then \
	  echo "==> check-shell: shellcheck not installed; skipped, nothing was checked"; exit 0; fi; \
	files=; n=0; skipped=0; \
	for f in bin/*; do \
	  [ -f "$$f" ] || continue; \
	  if head -n 1 "$$f" | grep -qE '^#![[:space:]]*(/[^[:space:]]*/)?(env[[:space:]]+(-[^[:space:]]+[[:space:]]+)*)?(sh|bash|dash)([[:space:]]|$$)'; \
	  then files="$$files $$f"; n=$$((n+1)); else skipped=$$((skipped+1)); fi; \
	done; \
	echo "==> check-shell: $$n sh/bash/dash scripts in bin/ checked, $$skipped other files skipped"; \
	[ -n "$$files" ] || exit 0; \
	out=$$(shellcheck -S warning -f gcc $$files); rc=$$?; \
	[ -z "$$out" ] || printf '%s\n' "$$out"; \
	[ $$rc -le 1 ] || { echo "==> check-shell: shellcheck itself failed (exit $$rc)"; exit 1; }; \
	errs=$$(printf '%s\n' "$$out" | grep -c ': error: '); warns=$$(printf '%s\n' "$$out" | grep -c ': warning: '); \
	if [ "$$errs" -gt 0 ]; then echo "==> check-shell: FAILED, $$errs error-level finding(s), $$warns warning(s)"; exit 1; fi; \
	echo "==> check-shell: 0 error-level findings ($$warns warning(s) reported, not fatal)"

check-guix-container:
	 $(GUIX_DOCKER) compose -f compose.guix.yaml ps
	 $(GUIX_DOCKER) exec orb-guix sh -lc 'make check-timezone'
	 $(GUIX_DOCKER) exec orb-guix sh -lc 'guix build --no-offload -f build-aux/guix-container-check.scm'
	 $(GUIX_DOCKER) exec orb-guix sh -lc 'export GUIX_PROFILE=/root/.guix-profile; . "$$GUIX_PROFILE/etc/profile"; make --version; git --version; less --version | head -1; ssh -V; guile --version | head -1; zsh --version'
	 $(GUIX_DOCKER) exec orb-guix sh -lc 'set -eu; diagnostics=$$(mktemp); trap '\''rm -f "$$diagnostics"'\'' EXIT; make help >/dev/null 2>"$$diagnostics"; if [ -s "$$diagnostics" ]; then cat "$$diagnostics" >&2; exit 1; fi'

# OrbStack as the one macOS container runtime.
#
# There are two independent pieces of state to own here.  launchd decides which
# VM starts at login, while ~/.docker/config.json decides which engine every
# later `docker' invocation talks to.  Colima can therefore be stopped while
# Docker still targets its dead socket, or Docker can target OrbStack while a
# hidden Colima VM starts and consumes resources.  setup-orbstack changes both.
#
# This is a user LaunchAgent rather than a system LaunchDaemon: OrbStack belongs
# to the graphical login session and keeps all VM state under the user's home.
# The source plist is copied because launchd state should not depend on this
# checkout being mounted when the user logs in.  check-orbstack catches drift.
#
# Deliberately NOT deleted: ~/.colima and any legacy Colima Docker contexts. They
# may contain the only copies of containers, images, or volumes.  Once their
# contents are known to be disposable they can be removed as a separate,
# explicitly destructive cleanup; they are inert after this target.
ORBSTACK_LABEL     := com.durantschoon.orbstack-start
ORBSTACK_PLIST_SRC := system/launchd/$(ORBSTACK_LABEL).plist
ORBSTACK_PLIST_DST := $(HOME)/Library/LaunchAgents/$(ORBSTACK_LABEL).plist
ORBSTACK_BIN       := /usr/local/bin/orb
DOCKER_BIN         := /usr/local/bin/docker
COLIMA_LABEL       := homebrew.mxcl.colima
DOCKER_DESKTOP_LABELS := com.docker.vmnetd com.docker.socket
# Prefer the Apple Silicon installation when both Homebrew prefixes exist.
# Deriving brew from the Colima path matters on this Mac: /usr/local/bin/brew
# is Intel Homebrew, while the installed Colima service belongs to /opt/homebrew.
COLIMA_BIN         := $(firstword $(wildcard /opt/homebrew/bin/colima /usr/local/bin/colima))
COLIMA_BREW        := $(patsubst %/colima,%/brew,$(COLIMA_BIN))

setup-orbstack:
ifneq ("$(os)","$(OS_MAC)")
	@echo ""
	@echo "  *** setup-orbstack is mac-only (detected $(os)) ***"
	@echo ""
	@exit 1
else
	@test -x $(ORBSTACK_BIN) || { \
	  echo "  *** OrbStack CLI not found at $(ORBSTACK_BIN) ***"; \
	  echo "  Install/open OrbStack first, then run this target again."; \
	  exit 1; \
	}
	@test -x $(DOCKER_BIN) || { \
	  echo "  *** OrbStack Docker CLI not found at $(DOCKER_BIN) ***"; \
	  echo "  Open OrbStack once so it can install its command-line links."; \
	  exit 1; \
	}
	@echo "==> stopping and disabling Colima's login service"
	@if [ -x "$(COLIMA_BREW)" ]; then \
	  "$(COLIMA_BREW)" services stop colima > /dev/null 2>&1 || true; \
	fi
	@launchctl bootout gui/$$(id -u)/$(COLIMA_LABEL) 2>/dev/null || true
	@if [ -x "$(COLIMA_BIN)" ]; then \
	  "$(COLIMA_BIN)" stop > /dev/null 2>&1 || true; \
	fi
	@# Colima 0.9 can leave Lima's shared usernet helper orphaned after its VM
	@# stops.  Signal only PIDs from Colima's own network pidfiles, and only
	@# after verifying the live command is limactl usernet rooted in ~/.colima.
	@for pidfile in "$(HOME)/.colima/_lima/_networks/"*/usernet_*.pid; do \
	  [ -f "$$pidfile" ] || continue; \
	  pid=$$(sed -n '1p' "$$pidfile"); \
	  case "$$pid" in ''|*[!0-9]*) continue ;; esac; \
	  cmd=$$(ps -p "$$pid" -o command= 2>/dev/null); \
	  case "$$cmd" in \
	    *'/limactl usernet '*'.colima/'*) \
	      echo "    stopping orphaned Colima usernet helper (pid $$pid)"; \
	      kill -TERM "$$pid" 2>/dev/null || true; \
	      n=0; \
	      while kill -0 "$$pid" 2>/dev/null; do \
	        n=$$((n+1)); \
	        if [ $$n -gt 50 ]; then \
	          echo "  *** Colima usernet pid $$pid did not stop after 5s ***"; \
	          exit 1; \
	        fi; \
	        sleep 0.1; \
	      done ;; \
	  esac; \
	done
	@launchctl disable gui/$$(id -u)/$(COLIMA_LABEL)
	@echo "==> stopping and disabling Docker Desktop's privileged helpers"
	@for label in $(DOCKER_DESKTOP_LABELS); do \
	  sudo launchctl bootout system/$$label 2>/dev/null || true; \
	  sudo launchctl disable system/$$label || exit 1; \
	done
	@echo "==> installing OrbStack login agent"
	@mkdir -p "$(HOME)/Library/LaunchAgents"
	@install -m 644 $(ORBSTACK_PLIST_SRC) $(ORBSTACK_PLIST_DST)
	@launchctl bootout gui/$$(id -u)/$(ORBSTACK_LABEL) 2>/dev/null || true
	@launchctl bootstrap gui/$$(id -u) $(ORBSTACK_PLIST_DST)
	@echo "==> starting OrbStack"
	@$(ORBSTACK_BIN) start
	@echo "==> selecting Docker context: orbstack"
	@$(DOCKER_BIN) context inspect orbstack > /dev/null
	@$(DOCKER_BIN) context use orbstack > /dev/null
	@echo ""
	@$(MAKE) --no-print-directory check-orbstack
endif

check-orbstack:
	@OS="$(os)" OS_MAC="$(OS_MAC)" ORBSTACK_BIN="$(ORBSTACK_BIN)" ORBSTACK_LABEL="$(ORBSTACK_LABEL)" ORBSTACK_PLIST_SRC="$(ORBSTACK_PLIST_SRC)" ORBSTACK_PLIST_DST="$(ORBSTACK_PLIST_DST)" DOCKER_BIN="$(DOCKER_BIN)" COLIMA_LABEL="$(COLIMA_LABEL)" COLIMA_BIN="$(COLIMA_BIN)" DOCKER_DESKTOP_LABELS="$(DOCKER_DESKTOP_LABELS)" HOME="$(HOME)" "$(CURDIR)/bin/check-orbstack"

.PHONY: check-orbstack-tests
check-orbstack-tests:
	@"$(CURDIR)/tests/orbstack/check-smoke.sh"

.PHONY: check-espanso-supervisor-tests
check-espanso-supervisor-tests:
	@"$(CURDIR)/tests/espanso/supervisor-smoke.sh"

# Tailscale, as a system daemon rather than a menu-bar app.
#
# Deployed by COPY, not by symlink like everything else here: launchd rejects a
# daemon plist that is a symlink or is writable by a non-root user, and a plist
# in a user-owned checkout is both.  check-tailscale diffs the two so the copy
# cannot drift silently -- the same bargain check-keyd-sync makes.
#
# TWO daemons, because the exit node needs kernel IP forwarding and tailscaled
# will not set it on darwin -- see the header of the ip-forwarding plist.  The
# label IS the file name in both directions, so every path below derives from
# it and the loops stay uniform.
TAILSCALED_LABEL     := com.tailscale.tailscaled
TAILSCALE_FWD_LABEL  := com.tailscale.ip-forwarding
TAILSCALE_LABELS     := $(TAILSCALED_LABEL) $(TAILSCALE_FWD_LABEL)
TAILSCALED_PLIST_SRC := system/launchd/$(TAILSCALED_LABEL).plist
TAILSCALED_PLIST_DST := /Library/LaunchDaemons/$(TAILSCALED_LABEL).plist
TAILSCALED_BIN       := /opt/homebrew/bin/tailscaled
TAILSCALE_BIN        := /opt/homebrew/bin/tailscale

setup-tailscale:
ifeq ($(flavor),$(FLAVOR_TERMUX))
	@sh bin/zefr termux-tailscale setup
else ifeq ($(flavor),orbstack)
	@echo "==> OrbStack container: running setup-container-tailscale"
	@$(MAKE) --no-print-directory setup-container-tailscale
else ifeq ($(os),$(OS_LINUX))
	@if [ -d /run/current-system ]; then \
	  echo ""; \
	  echo "  *** Guix System detected ***"; \
	  echo "  On Guix System, tailscaled belongs in system/<class>.scm as a"; \
	  echo "  service alongside keyd -- reconfigure the system instead."; \
	  echo ""; \
	  exit 1; \
	fi
	@if ! command -v tailscale >/dev/null 2>&1; then \
	  echo "==> installing Tailscale via https://tailscale.com/install.sh"; \
	  curl -fsSL https://tailscale.com/install.sh | sh; \
	fi
	@if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then \
	  sudo systemctl enable --now tailscaled; \
	fi
	@host="$$(hostname -s | tr '[:upper:]' '[:lower:]')"; \
	user="$$(id -un)"; \
	echo "==> bringing Tailscale up as $$host (operator: $$user)"; \
	sudo tailscale up --hostname="$$host" --operator="$$user"
else ifneq ("$(os)","$(OS_MAC)")
	@echo ""
	@echo "  *** setup-tailscale is not supported on $(os) ***"
	@echo ""
	@exit 1
else
	@command -v brew > /dev/null 2>&1 || { \
	  echo "  *** Homebrew not found ***"; \
	  echo "  The daemon variant comes from the tailscale FORMULA (not the"; \
	  echo "  cask, which installs the per-user GUI app)."; \
	  exit 1; \
	}
	@# The formula, deliberately: `brew install --cask tailscale' gets you the
	@# standalone GUI app, which cannot run before login either.
	@test -x $(TAILSCALED_BIN) || brew install tailscale
	@# One tailnet client per machine.  The App Store app and this daemon keep
	@# separate state and would register as two nodes with the same hostname,
	@# then fight over routes and the default DNS resolver.
	@if /usr/sbin/scutil --nc list 2>/dev/null | grep -q '^\* (Connected).*io\.tailscale\.ipn\.macos'; then \
	  echo ""; \
	  echo "  *** the App Store Tailscale is CONNECTED ***"; \
	  echo "  Disconnect it before bootstrapping the daemon, or the two will"; \
	  echo "  register as separate nodes and fight over the default route."; \
	  echo ""; \
	  exit 1; \
	fi
	@echo "==> /Library/Tailscale (state dir; see the plist for why it is pinned)"
	@sudo mkdir -p /Library/Tailscale
	@# 700: tailscaled.state holds this node's private key.
	@sudo chmod 700 /Library/Tailscale
	@echo "==> /Library/LaunchDaemons (copies of system/launchd/*.plist)"
	@for label in $(TAILSCALE_LABELS); do \
	  echo "    $$label"; \
	  sudo install -o root -g wheel -m 644 \
	    system/launchd/$$label.plist /Library/LaunchDaemons/$$label.plist || exit 1; \
	done
	@echo "==> launchctl bootstrap system"
	@# bootout first: bootstrap on an already-loaded label is an error, not a
	@# no-op, so without this the target is not idempotent.  Then WAIT, because
	@# bootout is asynchronous: it returns as soon as launchd has signalled the
	@# job, not when the job is gone, and tailscaled still has to tear down its
	@# utun interfaces and close its DERP connections.  Bootstrapping into that
	@# window fails with the gloriously unhelpful "Bootstrap failed: 5:
	@# Input/output error" and leaves the machine OFF the tailnet -- old
	@# instance dead, new one refused.
	@for label in $(TAILSCALE_LABELS); do \
	  sudo launchctl bootout system/$$label 2>/dev/null || true; \
	  n=0; \
	  while launchctl print system/$$label > /dev/null 2>&1; do \
	    n=$$((n+1)); \
	    if [ $$n -gt 100 ]; then \
	      echo ""; \
	      echo "  *** $$label still loaded after 10s ***"; \
	      echo "  Something is holding the label.  Inspect it with:"; \
	      echo "    sudo launchctl print system/$$label"; \
	      echo ""; \
	      exit 1; \
	    fi; \
	    sleep 0.1; \
	  done; \
	  echo "    $$label"; \
	  sudo launchctl bootstrap system /Library/LaunchDaemons/$$label.plist || exit 1; \
	done
	@echo ""
	@echo "  tailscaled is running and will come back at boot, before login."
	@echo ""
	@echo "  It starts LOGGED OUT -- state does not carry over from the App"
	@echo "  Store app, whose keys live in its own sandbox container.  Auth"
	@echo "  this node once (opens a browser):"
	@echo ""
	@echo "    sudo $(TAILSCALE_BIN) up --advertise-exit-node"
	@echo ""
	@echo "  (--advertise-exit-node preserves what this machine already does:"
	@echo "   it advertises 0.0.0.0/0 and ::/0.  Approve it in the admin"
	@echo "   console afterwards; re-approval is needed because this is a new"
	@echo "   node key.)"
	@echo ""
	@echo "  Then stop the App Store app from coming back at login: quit it and"
	@echo "  turn off 'Run at login' in its settings, or delete Tailscale.app."
	@echo ""
	@echo "  Verify with: make check-tailscale"
	@echo ""
endif

# bin/check-tailscale recurses into `$MAKE setup-tailscale' on Termux, so it
# needs make's own path.  It goes through this variable because GNU make runs
# any recipe line that spells $(MAKE) literally even under -n/-q/-t; through
# the indirection `make -n check-tailscale' runs nothing on any host (the old
# inline recipe's Termux line spelled $(MAKE), so there it ran under -n).
CHECK_TAILSCALE_MAKE = $(MAKE)

# Answers "is this machine actually on the tailnet, and will it still be after
# a reboot?" -- which are different questions.  A running daemon that was
# started by hand satisfies the first and not the second, so the deployed plist
# is checked as carefully as the process.
#
# It also asserts the NAME, because the name is load-bearing here: EMACS_HOST
# defaults to $(HOMEBASE_GUIX) (orb-guix, a container on minius) and the `eam' alias
# uses it, so both reach this machine by its MagicDNS name.  When a node re-registers while its name is
# still held by another node -- which is exactly what happened moving off the
# App Store app, since the daemon generates a fresh node key rather than
# inheriting the app's -- the control plane silently appends -1.  Nothing
# breaks loudly; `make emacs-attach' just starts dialling a node that no longer
# answers.  Comparing the registered name against the requested one turns that
# into a failed check.
#
# "Requested" is the daemon's own pref when set -- `tailscale set --hostname'
# lands in prefs and so survives re-auth, which a rename done in the admin
# console does not -- and otherwise macOS's LocalHostName, lowercased the way
# Tailscale would lowercase it.  (LocalHostName, not `uname -n': the latter is
# MiniUs.local here, and the .local would never match.)
check-tailscale:
	@OS="$(os)" OS_MAC="$(OS_MAC)" FLAVOR="$(flavor)" FLAVOR_TERMUX="$(FLAVOR_TERMUX)" MAKE="$(CHECK_TAILSCALE_MAKE)" TAILSCALED_PLIST_SRC="$(TAILSCALED_PLIST_SRC)" TAILSCALE_LABELS="$(TAILSCALE_LABELS)" TAILSCALE_BIN="$(TAILSCALE_BIN)" TAILSCALE_FWD_LABEL="$(TAILSCALE_FWD_LABEL)" "$(CURDIR)/bin/check-tailscale"

.PHONY: check-tailscale-tests
check-tailscale-tests:
	@"$(CURDIR)/tests/tailscale/check-smoke.sh"

.PHONY: check-grok-install-tests
check-grok-install-tests:
	@bash "$(CURDIR)/tests/grok/install-smoke.sh"

.PHONY: check-yazi-install-tests
check-yazi-install-tests:
	@bash "$(CURDIR)/tests/yazi/install-smoke.sh"

.PHONY: check-agent-resume-tests
check-agent-resume-tests:
	$(call zefr_make,check-agent-resume-tests)

.PHONY: check-agent-repo-rename-tests
check-agent-repo-rename-tests:
	$(call zefr_make,check-agent-repo-rename-tests)

.PHONY: check-launchd-login-ls-tests
check-launchd-login-ls-tests:
	$(call zefr_make,check-launchd-login-ls-tests)

# The aggregate check only reads state, including on Termux.
.PHONY: check-tailscale-status
check-tailscale-status:
	@sh bin/zefr termux-tailscale status

update: warn-dotfiles-home
	@echo "==> guix pull"
	@guix pull
	@echo "==> pin channels.scm"
	@# `guix describe' reports the guix that RUNS it, so this must be the
	@# pulled one: PATH's guix would pin root's revision, not the pull's.
	@$(PULLED_GUIX) describe --format=channels > channels.scm
	@echo "==> guix home reconfigure  (guix: $(PULLED_GUIX))"
	@$(PULLED_GUIX) home reconfigure home/base.scm
	@echo "==> refreshing .spacemacs.env against the new generation"
	@$(MAKE) --no-print-directory emacs-env
	@echo "==> ensuring Claude Code is installed (idempotent; re-patches if broken)"
	@$(MAKE) --no-print-directory setup-claude
	@echo "==> ensuring agy (Antigravity CLI) is installed (idempotent; re-wraps if broken)"
	@$(MAKE) --no-print-directory setup-agy || echo "warning: setup-agy failed; re-run 'make setup-agy' later"
	@echo "==> ensuring grok (Grok Build CLI) is installed (idempotent)"
	@$(MAKE) --no-print-directory setup-grok || echo "warning: setup-grok failed; re-run 'make setup-grok' later"
	@echo "==> ensuring yazi is installed (idempotent)"
	@$(MAKE) --no-print-directory setup-yazi || echo "warning: setup-yazi failed; re-run 'make setup-yazi' later"
	@echo "==> installing or updating Codex (npm, into ~/.local)"
	@$(MAKE) --no-print-directory update-codex || echo "warning: update-codex failed; re-run 'make update-codex' later"
	@$(MAKE) --no-print-directory setup-mise || echo "warning: setup-mise failed; re-run 'make setup-mise' later"
	@echo "==> ensuring herdr is installed (idempotent)"
	@$(MAKE) --no-print-directory setup-herdr || echo "warning: setup-herdr failed; re-run 'make setup-herdr' later"
	@echo "==> ensuring Ghostty is installed (idempotent; Linux desktops only)"
	@$(MAKE) --no-print-directory setup-ghostty || echo "warning: setup-ghostty failed; re-run 'make setup-ghostty' later"
	@echo "==> ensuring Julia (via juliaup) is installed (idempotent)"
	@$(MAKE) --no-print-directory setup-julia || echo "warning: setup-julia failed; re-run 'make setup-julia' later"
	@echo "==> ensuring bazel (bazelisk) is installed (idempotent)"
	@$(MAKE) --no-print-directory setup-bazel || echo "warning: setup-bazel failed; re-run 'make setup-bazel' later"
	@echo "==> ensuring 1Password is installed via Flatpak (idempotent)"
	@$(MAKE) --no-print-directory setup-1password || echo "warning: setup-1password failed; re-run 'make setup-1password' later"

setup-manifest:
	@echo "==> guix package -m manifests/base.scm"
	@guix package -m manifests/base.scm

home-check:
	@echo "==> arch & guix"
	@uname -m && guix --version
	@echo "==> weather for base manifest (bordeaux often best for aarch64)"
	@guix weather -m manifests/base.scm --substitute-urls="https://ci.guix.gnu.org https://bordeaux.guix.gnu.org" || true

# End Guix Home bootstrap targets

# ---------------------------------------------------------------------------
# system/ integrity checks
#
# A host class config in system/ has to be evaluable by root from the installer
# ISO during `guix system init', when no home directory exists and this checkout
# may be anywhere.  That forces it to INLINE what it needs rather than read
# ../keyd.conf or system/channels-<class>.scm beside it -- see
# system/README.md.  The price is duplicated text in three places, and
# duplicated text drifts: that is how the [control:C] keyd layer survived being
# removed from one copy, and how home/wayland.scm fell six packages behind
# home/base.scm.  These targets make the duplication checkable instead.
# ---------------------------------------------------------------------------
# If you ADD a check here, stage this Makefile in the same commit as the files it
# guards.  githooks/pre-commit runs these against the index, Makefile included, so
# an unstaged new target makes the hook fail with "No rule to make target" instead
# of a real finding -- which still blocks the commit and so reads like a catch.
# The hook warns when this Makefile has unstaged changes; see the note there.
.PHONY: check check-system check-keyd-sync check-channels-sync check-system-secrets
.PHONY: check-upgrades check-upgrades-nag
.PHONY: check-system-hosts setup-hooks add-pkg reconfigure
.PHONY: check-session-coupling

# add-pkg -- add a package spec to home/common.scm.
#
#   make add-pkg PKG=htop                     %base-packages: every session
#   make add-pkg PKG=foo WAYLAND_ONLY=1       %wayland-packages: Wayland only
#
# Since the 2026-08-13 fold there is ONE file to edit -- both package lists
# live in home/common.scm, and the old both-files dance (with its documented
# misses: aspell a9503ff; cmake, openjdk, clojure-tools, just 6cae015) is
# structurally impossible to repeat.  WAYLAND_ONLY now selects the LIST, not
# the file: %wayland-packages reaches only sessions whose record says
# (wayland? . #t).
#
# Note what WAYLAND_ONLY does NOT cover: firefox-style packages, gated on
# nonguix-substitutes? rather than wayland?, are wired in dotfiles-home by
# hand -- they are a conditional in code, not a member of either list, and a
# package that must not reach foreign-distro daemons needs that treatment,
# not a list entry.  See the firefox conditional in common.scm.
#
# The spec is resolved against channels.scm -- the pin `make apply-guix-packages' pulls --
# rather than against whatever guix happens to be on PATH. Those differ, and the
# difference is not academic: on this box the ambient root guix has nonguix and
# resolves "firefox" happily, while channels.scm may not, so an ambient check
# would accept a spec that then fails the reconfigure. That is the trap
# common.scm documents in its librewolf comment. FAST=1 uses the
# ambient guix when you would rather have the seconds back; SKIP_CHECK=1 skips
# resolution entirely, which is what you want when adding a package from a
# channel you are adding in the same commit.
ADD_PKG_FILES := home/common.scm
ADD_PKG_LIST := %base-packages
ifdef WAYLAND_ONLY
ADD_PKG_LIST := %wayland-packages
endif

add-pkg:
	@test -n "$(PKG)" || { \
	  echo "usage: make add-pkg PKG=<spec> [WAYLAND_ONLY=1] [FAST=1] [SKIP_CHECK=1]"; \
	  exit 2; \
	}
	@if [ -n "$(SKIP_CHECK)" ]; then \
	  echo "==> resolving \"$(PKG)\": skipped (SKIP_CHECK)"; \
	elif [ -n "$(FAST)" ]; then \
	  echo "==> resolving \"$(PKG)\" against the ambient guix (FAST)"; \
	  guix show $(PKG) >/dev/null 2>&1 || { \
	    echo "    \"$(PKG)\" does not resolve. Typo, or wrong channel."; exit 1; }; \
	else \
	  echo "==> resolving \"$(PKG)\" against channels.scm"; \
	  guix time-machine -C channels.scm -- show $(PKG) >/dev/null 2>&1 || { \
	    echo "    \"$(PKG)\" does not resolve against channels.scm."; \
	    echo "    A typo, or a package from a channel channels.scm does not declare."; \
	    echo "    Re-run with SKIP_CHECK=1 if you are adding that channel in this commit."; \
	    exit 1; }; \
	fi
	@echo "==> adding \"$(PKG)\" to $(ADD_PKG_FILES)"
	@t=$$(mktemp -d); trap 'rm -rf $$t' EXIT; \
	for f in $(ADD_PKG_FILES); do cp $$f $$t/$$(basename $$f); done; \
	for f in $(ADD_PKG_FILES); do \
	  guile --no-auto-compile -s build-aux/add-pkg.scm $$f "$(PKG)" "$(ADD_PKG_LIST)" || { \
	    echo "    failed on $$f -- restoring every file this target touched"; \
	    for g in $(ADD_PKG_FILES); do cp $$t/$$(basename $$g) $$g; done; \
	    exit 1; }; \
	done
	@# A spec whose NAME trips the compositor-coupling regex (gnome-tweaks,
	@# gdm-settings...) fails here, at add time, rather than at commit time --
	@# route it through the session record or tag the inserted line.
	@$(MAKE) --no-print-directory check-session-coupling
	@# Which config this machine deploys is a property of the MACHINE, not of the
	@# session: $$WAYLAND_DISPLAY is unset when you log into a tty on the very box
	@# that deploys wayland.scm, and would offer to apply the wrong config. The
	@# Guix System box is the one that deploys wayland.scm, so test for that.
	@# Gated on a tty so the pre-commit hook and any non-interactive caller do not
	@# hang waiting on a read that will never come.
	@if ! { $(CAN_PROMPT); }; then \
	  echo "==> not the foreground job; not offering to apply"; \
	elif [ -d /run/current-system ]; then \
	  printf '==> run `make apply-guix-desktop-gnome` now? [y/N] '; read r; \
	  case "$$r" in [Yy]*) $(MAKE) apply-guix-desktop-gnome ;; *) echo "    skipped" ;; esac; \
	else \
	  printf '==> run `make apply-guix-packages` now? [y/N] '; read r; \
	  case "$$r" in [Yy]*) $(MAKE) apply ;; *) echo "    skipped" ;; esac; \
	fi

# The host class configs -- every system/*.scm that is not a channel pin.
# Written as a filter-out over two wildcards rather than a `system/[!c]*' style
# glob so that a future class whose name happens to start with "c" is not
# silently dropped from every check below.
SYSTEM_PINS    := $(wildcard system/channels-*.scm)
SYSTEM_CONFIGS := $(filter-out $(SYSTEM_PINS),$(wildcard system/*.scm))

.PHONY: setup-espanso-windows check-espanso-windows

# espanso on a WSL machine runs on the WINDOWS side -- a Linux espanso cannot
# see keystrokes typed into Windows apps, which is why the espanso layer is
# off in %foreign-session and check-home-ownership reports its files as
# "absent -- OK".  The config is the one Proton Drive already syncs (the same
# folder bin/ensure-proton-and-espanso.sh points the Mac at), so all that is
# needed is to make Windows espanso read it instead of its own private copy in
# AppData\Roaming\espanso: ESPANSO_CONFIG_DIR, persisted with setx.
#
# Three things learned the hard way, each load-bearing below:
#   - cd /mnt/c first.  Windows programs inherit the cwd, a WSL cwd is a
#     \\wsl.localhost UNC path, and cmd.exe (espanso.cmd is a cmd script)
#     refuses UNC: "UNC paths are not supported".
#   - the restart is a detached Start-Process, never `espanso restart' in a
#     pipeline.  The daemon it spawns inherits the pipe and holds it open, so
#     the recipe would hang long after the restart itself had finished.
#   - the PowerShell lives in build-aux/*.ps1 and is fed on stdin
#     (-Command -).  Inlined in a recipe, make's backslash-newlines survive
#     inside the shell's single quotes and PowerShell chokes on every one;
#     -File is no better, since the script's path would be a UNC path too.
#   - setx only affects processes started LATER, so the variable is also set
#     in the PowerShell session that does the restart; otherwise the new
#     daemon would come up still reading the old directory until next login.
#
# The Proton folder is found by glob (Proton Drive\<account>\My files\espanso):
# this repo is public and the account name does not belong in it.
setup-espanso-windows:
ifeq ($(flavor),wsl)
	@cd /mnt/c && $(WIN_POWERSHELL) -NoProfile -Command - \
	  < "$(CURDIR)/build-aux/espanso-windows-setup.ps1"
	@$(MAKE) --no-print-directory check-espanso-windows
else
	@echo "setup-espanso-windows: WSL only ($(os)/$(flavor) here)."
endif

check-espanso-windows:
ifeq ($(flavor),wsl)
	@echo "==> espanso on the Windows side"
	@cd /mnt/c && $(WIN_POWERSHELL) -NoProfile -Command - \
	  < "$(CURDIR)/build-aux/espanso-windows-check.ps1"
else
	@echo "check-espanso-windows: WSL only ($(os)/$(flavor) here)."
endif

.PHONY: setup-conemu-windows check-conemu-windows

# ConEmu, the Windows terminal the WSL shells run in, keeps its settings in
# %APPDATA%\ConEmu.xml.  The one setting managed here is TabConsole, the tab
# title template, pinned to "%m■m %s".  Setup rewrites that value in place (or
# adds it under the first configuration key), writing UTF-8 without a BOM so
# the ■ survives; nothing else in the file is touched.  ConEmu only rereads its
# settings on restart, so setup says so when it is running.
#
# Same plumbing as the espanso targets above, for the same reasons: cd /mnt/c
# so Windows does not inherit a UNC cwd, and the PowerShell is fed on stdin
# from build-aux/*.ps1.  Not part of `make check': a machine without ConEmu
# would fail it.
setup-conemu-windows:
ifeq ($(flavor),wsl)
	@echo "==> ConEmu tab title on the Windows side"
	@cd /mnt/c && $(WIN_POWERSHELL) -NoProfile -Command - \
	  < "$(CURDIR)/build-aux/conemu-windows-setup.ps1"
	@$(MAKE) --no-print-directory check-conemu-windows
else
	@echo "setup-conemu-windows: WSL only ($(os)/$(flavor) here)."
endif

check-conemu-windows:
ifeq ($(flavor),wsl)
	@echo "==> ConEmu on the Windows side"
	@cd /mnt/c && $(WIN_POWERSHELL) -NoProfile -Command - \
	  < "$(CURDIR)/build-aux/conemu-windows-check.ps1"
else
	@echo "check-conemu-windows: WSL only ($(os)/$(flavor) here)."
endif

.PHONY: check-home-ownership

# Who actually owns each dotfile in $$HOME: Guix Home, the native symlinks, or
# neither.  The point is to make a half-migrated account visible, because that
# state is otherwise silent -- both kinds of link are just symlinks, and `ls'
# does not tell you which system intends to manage them.
#
# The claimed set is DERIVED, not restated, so this cannot drift as the config
# grows.  It is the union of three sources, because no single one is complete:
#
#   home/common.scm, grepped  home-files-service-type entries written as
#                            `(".aliases" ,(local-file ...)).  Works BEFORE the
#                            first apply, which is when it matters most, but
#                            misses any entry whose name is computed (the
#                            per-skill .claude/skills/<name> entries are).
#   ~/.guix-home/files       what the active generation really deployed: exact,
#                            computed entries included, but only exists once a
#                            generation has been activated.
#   GUIX_ZSH_OWNED           home-zsh-service-type SYNTHESISES its files out of
#                            the zshrc/zshenv/zprofile field lists, so before
#                            an apply they appear nowhere.  Note WHERE they
#                            land: under ~/.config/zsh, with only a
#                            ZDOTDIR-setting stub at ~/.zshenv.  ~/.zshrc is
#                            NOT claimed -- with ZDOTDIR set, zsh never reads
#                            it, so a leftover native ~/.zshrc is dead weight,
#                            not a conflict.  That layout is fixed by the
#                            service type, not by our config, so naming it here
#                            is a constant rather than a duplicated fact.
#
# Beyond ownership it reports two HAZARDS.  Both are states in which `guix home
# reconfigure' does damage or dies, both come from the symlink manager's backup
# step (gnu/home/services/symlink-manager.scm), and both were found the hard
# way on the first WSL apply:
#
#   symlinked ancestor   ~/.ipython -> ~/dot_files/.ipython, guix claims
#                        .ipython/profile_default/startup/x.py.  The manager
#                        backs up a colliding path only when it is NOT a
#                        directory, and it asks with file-is-directory?, which
#                        FOLLOWS symlinks.  So the symlink is kept, mkdir's
#                        EEXIST is swallowed, and the walk continues through it
#                        -- deleting the real files on the far side and leaving
#                        /gnu/store symlinks INSIDE THE GIT REPO.
#   real directory       guix wants a symlink where a real directory stands.
#                        The backup is a copy-file, which cannot copy a
#                        directory: "sendfile: Is a directory", and the
#                        activation aborts half-done, before ~/.guix-home
#                        exists, with some paths already switched over.
#
# And, once a generation is active, one kind of LEFTOVER: a $HOME symlink into
# this repo that Guix Home does not claim.  setup-non-guix-links made it; guix neither
# owns it nor replaces it, so it outlives the migration.  At best it is dead
# weight (~/.zshrc -- zsh reads $ZDOTDIR instead).  At worst something still
# reads it, and reads the LIVE repo alongside the deployed snapshot: a leftover
# ~/.shared.zshenv made .linux.zshenv's `source' line run .shared.zshenv a
# second time, so its edits took effect without an apply while nothing else's
# did.  The loop over claimed paths cannot see these -- by definition they are
# not claimed -- so this is a separate scan of $HOME's top level, which is the
# only place setup-non-guix-links links into.  Links that ARE ancestors of a claimed
# path are skipped here; the hazard check above already reports them.
#
# An ABSENT path gets one more distinction once a generation is active: if
# common.scm declares it but ~/.guix-home/files does not contain it, its layer
# is simply off for this session (espanso under %foreign-session, say), and the
# report says so instead of leaving a bare "absent" that reads like a fault.
# That is derived from the generation, not from a list of layers kept here.
#
# The path column is coloured (cyan) so the two columns stay apart even where a
# long path overruns its 28 characters and the padding disappears.  Only on a
# terminal, and never with NO_COLOR set or TERM=dumb: piped into a file, a
# pager or `grep', the output stays plain text with no escape codes in it.
# An absent path is printed dim instead, the whole row: nothing is there to
# look at, so it should not compete with the rows that are.
#
# Exit status.  Normally: non-zero only when a generation is active and
# something is wrong, so `make check' stays green on a native-only machine
# where none of this applies.  With PREFLIGHT=1 (how `apply' calls it):
# non-zero iff a hazard exists, active generation or not -- and conflicts are
# NOT fatal there, because applying is precisely what resolves a conflict.
GUIX_ZSH_OWNED := .zshenv .config/zsh/.zshenv .config/zsh/.zshrc .config/zsh/.zprofile

check-home-ownership:
	@GUIX_ZSH_OWNED="$(GUIX_ZSH_OWNED)" DOTFILES_HOME="$(DOTFILES_HOME)" FLAVOR="$(flavor)" PREFLIGHT="$(PREFLIGHT)" "$(CURDIR)/bin/check-home-ownership"

.PHONY: check-home-ownership-tests
check-home-ownership-tests:
	@"$(CURDIR)/tests/home/ownership-smoke.sh"

# check-protondrive earns its place here for the same reason check-tailscale
# does: it only probes.  `winget list' and a few [ -d ] tests read state and
# change none of it, so the no-side-effects contract below still holds, and off
# WSL the target degrades to a single printed line.  (check-guix-container is
# absent by contrast because it needs a running container, not because reaching
# across to Windows is itself disqualifying.)  check-radicle probes too (rad
# self, rad node status, herd/launchctl status) and is here so a machine whose
# rad:// remotes cannot fetch fails `make check' instead of a morning review.
# check-agent-permissions reads the grant files and runs a scratch-HOME smoke
# test; it writes nothing.  check-worktrees classifies scratch git repos.
# check-shell runs shellcheck over bin/ and writes nothing.
check: check-link-dotfile check-gemini-links check-claude-skill-links check-radicle-tests check-timezone check-system check-session-coupling check-shellcheck $(if $(filter $(FLAVOR_TERMUX),$(flavor)),check-tailscale-status,check-tailscale) check-orbstack check-protondrive check-espanso-windows check-home-ownership check-cloud-dirs check-radicle check-agent-permissions check-worktrees check-tmux-hygiene check-homebase check-shell check-zefr check-zefr-tests check-zefr-leaves check-zefr-hooks check-zefr-drift
	@echo "==> all checks passed"

check-system: check-system-hosts check-keyd-sync check-channels-sync check-system-secrets
	@echo "==> system/: all checks passed"

# Incoming remote access belongs to the host OS, not Guix Home.
# Not a prerequisite of `check': on macOS, reading Remote Login state goes
# through sudo, and `check' must stay runnable without a prompt.
.PHONY: setup-sshd-for-ingress check-sshd-for-ingress check-sshd-for-ingress-tests
setup-sshd-for-ingress:
ifeq ($(os),$(OS_WINDOWS))
	@echo "SSH server bootstrap runs in WSL; native Windows setup is not supported."
else
	@python3 "$(CURDIR)/bin/sshd-setup" setup
endif
check-sshd-for-ingress:
ifeq ($(os),$(OS_WINDOWS))
	@echo "SSH server check runs in WSL; native Windows is skipped."
else
	@python3 "$(CURDIR)/bin/sshd-setup" check
endif
check-sshd-for-ingress-tests:
	@python3 "$(CURDIR)/tests/ssh/bootstrap.py"

# Passwordless login: cat the public key over ssh into the remote authorized_keys.
.PHONY: ssh-copy check-ssh-copy-tests
ssh-copy:
	@test -n "$(HOST)" || { echo "usage: make ssh-copy HOST=hostname [SSH_USER=durant] [KEY=path/to/key.pub] [YES=1] [DRY=1]"; exit 2; }
	@sh "$(CURDIR)/bin/ssh-copy" $(if $(DRY),-n) $(if $(YES),-y) $(if $(SSH_USER),-u "$(SSH_USER)") $(if $(KEY),-k "$(KEY)") "$(HOST)"
check-ssh-copy-tests:
	@sh "$(CURDIR)/tests/ssh-copy-smoke.sh"

# Passwordless ssh in both directions with the other machines in machines.toml.
# A machine whose account has another name sets `user = "..."` in its table.
.PHONY: setup-ssh-mesh check-ssh-mesh-tests
setup-ssh-mesh:
	@python3 "$(CURDIR)/bin/ssh-mesh" $(if $(DRY),-n) $(if $(YES),-y) $(if $(ALLOW_UNREACHABLE),--allow-unreachable) $(if $(PENDING_FILE),--pending-file "$(PENDING_FILE)") $(if $(SSH_USER),-u "$(SSH_USER)") $(HOSTS)
check-ssh-mesh-tests:
	@python3 "$(CURDIR)/tests/ssh/mesh.py"

# Task-runner and agent test targets: mk/zefr.mk (included here, in the place they sat).
# The path is relative to THIS Makefile, so `make -f /abs/Makefile` from another
# directory finds it too; the root Makefile stays first in MAKEFILE_LIST.
include $(dir $(abspath $(firstword $(MAKEFILE_LIST))))mk/zefr.mk

# bin/submodule-publish and the rewritten submodule-pull, against scratch repos
# built in a `mktemp -d' area the test removes again: a bare "remote", a clone
# acting as a submodule's origin, and superprojects carrying them.  No network,
# and this repo's own `claude' and `espanso/private' are never touched.
#
# Deliberately NOT a prerequisite of `check', for the same reason as check-tasks-tests:
# it makes commits and pushes (inside the scratch area), and `check' must stay
# something you can run on any machine at any time without side effects.
.PHONY: check-submodule-publish-tests check-remindme-tests
check-submodule-publish-tests:
	@./tests/submodule/publish-smoke.zsh

check-remindme-tests:
	@./tests/remindme/smoke.zsh

# The file name IS the host class, and a machine of that class takes the class
# name as its host name -- so you pick a config to reconfigure with by reading
# `hostname' and reaching for system/<that>.scm.  Nothing enforces the pairing at
# deploy time: `guix system reconfigure' will happily apply another class's
# config, which hardcodes disk labels, firmware and a bootloader target.  The
# naming convention is the only signal, so this check keeps it honest rather than
# letting a rename quietly point a name at the wrong hardware.
check-system-hosts:
	@echo "==> system/*.scm file name vs (host-name ...)"
	@rc=0; \
	for f in $(SYSTEM_CONFIGS); do \
	  want=$$(basename $$f .scm); \
	  got=$$(sed -n 's/^[[:space:]]*(host-name[[:space:]]*"\([^"]*\)").*/\1/p' $$f | head -1); \
	  if [ -z "$$got" ]; then \
	    rc=1; echo "    $$f: no (host-name ...) found"; \
	  elif [ "$$want" = "$$got" ]; then \
	    echo "    $$f: host-name \"$$got\""; \
	  else \
	    rc=1; \
	    echo "    $$f: MISMATCH -- host-name is \"$$got\", so this file should be system/$$got.scm"; \
	  fi; \
	done; \
	exit $$rc

# check-home-sync used to live here: home/wayland.scm was a divergent COPY of
# home/base.scm, and the check verified base SUBSET-OF wayland after packages
# kept landing in one file and silently never reaching the machine deploying
# the other (aspell a9503ff; cmake, openjdk, clojure-tools, just, the IPython
# startup files, claude-code-ide 6cae015).  The 2026-08-13 fold made both
# files three-line entries into home/common.scm, so there are no longer two
# copies to drift and nothing for the check to check.  If a second home
# variant ever grows back as a COPY rather than a session record in
# common.scm, resurrect this from git history -- or better, do not let it.

# core.hooksPath rather than copying into .git/hooks: the hook stays a tracked
# file, so editing githooks/pre-commit takes effect immediately with no second
# install step to forget.  It is repo-local config and therefore not something
# a fresh clone inherits -- run this once per clone.
#
# Safe here because .git/hooks holds nothing but the stock .sample files; if you
# ever add a hook of your own, put it in githooks/ too, since hooksPath replaces
# that directory wholesale rather than merging with it.
setup-hooks:
	@chmod +x githooks/pre-commit
	@git config core.hooksPath githooks
	@echo "==> core.hooksPath -> githooks"
	@echo "    pre-commit runs the checks when home/, system/, keyd.conf or the"
	@echo "    Makefile are staged; bypass with git commit --no-verify"

# Compares FUNCTIONAL lines only (comments and blanks stripped), so the two
# copies may explain themselves differently -- keyd.conf carries the long-form
# rationale -- while the bindings themselves must match exactly.
#
# Only configs that actually inline a keyd config are checked.  keyd is a laptop
# concern (it remaps a physical keyboard); a headless cloud machine has no
# %keyd-config and must not be reported as drifted for not having one.  If NO
# config inlines it, that is reported rather than passing silently -- a check
# that quietly matches nothing is worse than no check.
check-keyd-sync:
	@echo "==> keyd.conf vs %keyd-config in system/*.scm"
	@rc=0; found=0; \
	for f in $(SYSTEM_CONFIGS); do \
	  grep -q 'plain-file "keyd-default.conf"' $$f || continue; \
	  found=1; \
	  a=$$(mktemp); b=$$(mktemp); \
	  grep -vE '^[[:space:]]*#|^[[:space:]]*$$' keyd.conf > $$a; \
	  sed -n '/plain-file "keyd-default.conf"/,/^"))/p' $$f \
	    | sed '1d;$$d' | sed 's/^[[:space:]]*"//' \
	    | grep -vE '^[[:space:]]*#|^[[:space:]]*$$' > $$b; \
	  if diff -u $$a $$b > /dev/null 2>&1; then \
	    echo "    $$f: in sync"; \
	  else \
	    rc=1; \
	    echo "    $$f: DRIFT -- the deployed keyd config and the repo copy disagree:"; \
	    diff -u $$a $$b || true; \
	  fi; \
	  rm -f $$a $$b; \
	done; \
	if [ $$found -eq 0 ]; then \
	  echo "    NOTE: no system config inlines keyd; keyd.conf is unguarded"; \
	fi; \
	exit $$rc

# Staleness of everything this repo pins or installs: the channel pair, the
# firefox that pair produces, brew, submodules.  Read-only -- it pulls nothing
# and upgrades nothing.
#
# DELIBERATELY NOT PART OF `make check'.  check answers "is this machine
# correctly configured", and every answer it gives is actionable drift.  A
# three-month-old channel pin is not drift; it is the normal, intended state of
# a pin, and wiring it into check would make check fail on every machine
# forever, which is how a check stops being read.  This target is for a human
# or a cron asking a different question: is it time to decide?
#
# `make check-upgrades-nag' is the cron form: silent when fresh, exit 1 with a
# short list when not.  See bin/check-upgrades for the OrbStack `mac' bridge
# that lets a job inside the Linux VM ask the macOS host about brew.
check-upgrades:
	@bin/check-upgrades

# The nonzero exit is the whole signal, so cron calls bin/check-upgrades --nag
# directly.  Here it is translated into a line of text instead, because `make'
# answering a status question with "*** Error 1" reads as a broken Makefile.
check-upgrades-nag:
	@bin/check-upgrades --nag || echo "(exit 1 -- stale; that nonzero is what a cron job acts on)"

# Compares channel names, URLs, commits and fingerprints as an unordered set,
# so formatting and the (define ...) wrapper are free to differ.
#
# Each host class config pairs with system/channels-<class>.scm.  A missing pin
# is a FAILURE, not a skip: the pin is what `guix time-machine -C' consumes to
# rebuild a machine of that class from the installer ISO, and noticing it is
# absent on the ISO -- with no network and no editor -- is the worst possible
# time.
check-channels-sync:
	@echo "==> system/channels-<class>.scm vs %system-channels"
	@rc=0; \
	pat='\(name .[a-z]+|"[0-9a-f]{40}"|https://[^"]+|[0-9A-F]{4} [0-9A-F ]+[0-9A-F]{4}'; \
	for f in $(SYSTEM_CONFIGS); do \
	  host=$$(basename $$f .scm); pin=system/channels-$$host.scm; \
	  if [ ! -f $$pin ]; then \
	    rc=1; echo "    $$f: MISSING $$pin (the pin guix time-machine -C needs)"; \
	    continue; \
	  fi; \
	  a=$$(mktemp); b=$$(mktemp); \
	  grep -oE "$$pat" $$pin | sort > $$a; \
	  sed -n '/define %system-channels/,/^$$/p' $$f | grep -oE "$$pat" | sort > $$b; \
	  if [ ! -s $$b ]; then \
	    rc=1; echo "    $$f: no %system-channels found -- did the define get renamed?"; \
	  elif diff -u $$a $$b > /dev/null 2>&1; then \
	    echo "    $$f: in sync with $$pin"; \
	  else \
	    rc=1; \
	    echo "    $$f: DRIFT -- the install-time pin and the deployed pin disagree:"; \
	    diff -u $$a $$b || true; \
	  fi; \
	  rm -f $$a $$b; \
	done; \
	exit $$rc

# Anything an operating-system record puts in the store is world-readable ON THE
# MACHINE -- activation scripts included -- so an inlined secret leaks to every
# local user no matter who can read this repo.  Secrets get referenced by path
# and deployed out of band; see the table in system/README.md.
#
# The field is `password', NOT `hashed-password' -- that is NixOS's name, and
# grepping for it catches nothing on Guix.  See (gnu system accounts) line 75:
#
#   (password  user-account-password (default #f))
#
# `(password #f)' is the safe value and the default, so the pattern below
# deliberately allows `#' after the field name and rejects everything else.
# `(crypt ...)' gets its own alternative because the common idiom embeds the
# PLAINTEXT: (password (crypt "hunter2" "$6$salt")).
#
# The leading ^[^;]* confines the match to code: a Scheme comment starts with
# `;', which the character class cannot cross, so documentation like the nmcli
# example in geeeks.scm does not trip it.
check-system-secrets:
	@echo "==> system/*.scm for inlined credentials"
	@if grep -nE '^[^;]*(\(password[[:space:]]+[^#)[:space:]]|\(crypt[[:space:]]|hashed-password|private-key|psk|BEGIN [A-Z ]*PRIVATE KEY)' system/*.scm; then \
	  echo ""; \
	  echo "    FAIL: that belongs on the machine, not in a config."; \
	  echo "    Whatever goes here is spliced into an activation gexp"; \
	  echo "    (gnu/system/shadow.scm:422) and lands in /gnu/store, which is"; \
	  echo "    world-readable -- so this leaks locally even in a private repo."; \
	  echo ""; \
	  echo "    account password -> leave (password #f), set it with passwd"; \
	  echo "    wifi PSK         -> NetworkManager keeps it in /etc/NetworkManager/system-connections/"; \
	  echo "    private keys     -> reference a path, deploy the file separately"; \
	  exit 1; \
	else \
	  echo "    clean"; \
	fi

# check-session-coupling -- compositor reliance stays behind the session
# records in home/common.scm.
#
# The trap this guards is a GNOME assumption that works today and fails only
# when the session changes -- silently, months later, with nothing connecting
# the symptom to the cause.  The espanso backend was the motivating case: on
# GNOME Wayland, Mutter lacks wlr-data-control, so espanso's clipboard path
# pastes stale clipboard contents instead of the expansion.  The fix is one
# YAML line, and NOTHING about that line says "GNOME" -- under a compositor
# that has the protocol it becomes wrong in the opposite direction, and grep
# would never find it.  docs/EWM_TRIAL_PLAN.md used to carry the inventory as prose;
# prose drifts, so this makes it mechanical, same as check-keyd-sync.
#
# The contract: every CODE line (comments stripped) matching the coupling
# pattern must carry a `[session]' tag in a comment on that same line.  The
# tag asserts "this line is session-aware" -- it is either part of the
# %session record itself, or a consumer gated through session-ref.  An
# untagged match is a new naked coupling: route it through %session, or tag
# it if it genuinely is the switch.
#
# Two scope notes, said out loud rather than discovered:
#
#   - Comment-stripping is the same `;.*' heuristic check-system-secrets
#     uses, so a `;' inside a code string false-strips the rest of that line.
#     That can only HIDE a coupling on such lines, never false-fail, which is
#     the right direction for a lint.
#   - ALL of home/*.scm is walked since the 2026-08-13 fold: base.scm and
#     wayland.scm are three-line entries into common.scm now, and the session
#     records all live in common.scm, so the old base.scm exemption has
#     nothing left to exempt.
#   - The [ -e ] guard keeps the hook's staged-tree runs honest: a commit
#     touching only system/ exports no home/, and an unexpanded home/*.scm
#     glob would otherwise hand awk a nonexistent file.
check-session-coupling:
	@echo "==> compositor coupling confined to [session]-tagged lines"
	@rc=0; \
	for f in home/*.scm $(SYSTEM_CONFIGS); do \
	  [ -e "$$f" ] || continue; \
	  hits=$$(awk '{ orig=$$0; code=$$0; sub(/;.*/, "", code); \
	    if (tolower(code) ~ /gnome|gsettings|gdm|mutter|wlr-data|desktop-services|pinentry-gnome/ \
	        && orig !~ /\[session\]/) \
	      printf "    %s:%d: %s\n", FILENAME, FNR, orig }' $$f); \
	  if [ -n "$$hits" ]; then rc=1; echo "$$hits"; fi; \
	done; \
	if [ $$rc -eq 0 ]; then \
	  echo "    clean"; \
	else \
	  echo ""; \
	  echo "    FAIL: naked compositor coupling."; \
	  echo "    Route it through the session records in home/common.scm (facts"; \
	  echo "    in the record, consequences at the consumer), or tag the line"; \
	  echo "    with ;[session] if it IS the switch or a gated consumer."; \
	fi; \
	exit $$rc

# reconfigure -- deploy this machine's host class config.
#
# The `guix home' counterpart is `make apply-guix-packages'. This is the system half, and it
# stayed prose in system/README.md for a while because three of its details are
# easy to get wrong in a way that either fails loudly at the worst moment or,
# worse, succeeds against the wrong config:
#
#   sudo -i, not sudo   There are two guix installations on a Guix System box.
#                       Root's is pulled at install time from
#                       system/channels-<class>.scm and therefore has nonguix;
#                       a user's has whatever that user last pulled. Every
#                       config here needs nonguix for `linux' and
#                       `linux-firmware', so the wrong one dies with
#                       "no code for module (nongnu packages linux)". `-i'
#                       starts a root LOGIN shell, which resolves `guix' to
#                       root's regardless of the invoker's PATH.
#   $(CURDIR), not a    `sudo -i' also cds to /root, so a relative
#   relative path       system/geeeks.scm is simply not there. CURDIR is
#                       already absolute and already resolved, so this works
#                       through the ~/dot_files symlink too.
#   uname -n, not a     `guix system reconfigure' applies whatever config you
#   hardcoded class     hand it, and a config hardcodes disk labels, firmware
#                       and a bootloader target. check-system-hosts asserts
#                       that system/<x>.scm calls itself <x> -- it cannot
#                       assert that <x> is the machine you are sitting at,
#                       because it does not know. Selecting the file FROM the
#                       running host name is what closes that gap, and it is
#                       why this target takes no argument to override it.
#
# `uname -n' rather than `hostname': coreutils is guaranteed here and this
# Makefile already leans on uname for OS detection, whereas `hostname' comes
# from inetutils and is one more thing to be absent in a rescue shell.
#
# check-system runs first as a prerequisite, so a drifted keyd config or an
# inlined credential stops the deploy rather than being baked into a generation.
reconfigure: check-system
	@if [ -z "$(GUIX_SYSTEM)" ]; then \
	  echo ""; \
	  echo "  *** make reconfigure is only for Guix System ***"; \
	  echo ""; \
	  echo "  /run/current-system does not exist here, so there is no"; \
	  echo "  operating-system generation to replace. Guix as a PACKAGE"; \
	  echo "  MANAGER on Pop!_OS or Ubuntu still gets you 'make apply-guix-packages'"; \
	  echo "  (guix home); it does not get you this."; \
	  echo ""; \
	  exit 1; \
	fi
	@host=$$(uname -n); \
	config="$(CURDIR)/system/$$host.scm"; \
	if [ ! -f "$$config" ]; then \
	  echo ""; \
	  echo "  no host class config for this machine"; \
	  echo ""; \
	  echo "    uname -n says:  $$host"; \
	  echo "    looked for:     $$config"; \
	  echo ""; \
	  echo "  Host classes present:"; \
	  for f in $(SYSTEM_CONFIGS); do echo "    $$(basename $$f .scm)"; done; \
	  echo ""; \
	  echo "  Either this machine belongs to an existing class and its host"; \
	  echo "  name is wrong, or it is a new class needing system/$$host.scm"; \
	  echo "  and system/channels-$$host.scm (see system/README.md)."; \
	  echo ""; \
	  exit 1; \
	fi; \
	echo "==> sudo -i guix system reconfigure $$config"; \
	sudo -i guix system reconfigure "$$config"; \
	if grep -q '(keyboard-layout "us")' "$$config" && command -v dumpkeys >/dev/null 2>&1; then \
	  if dumpkeys 2>/dev/null | grep -q '^keycode[[:space:]]*29[[:space:]]*=[[:space:]]*Caps_Lock'; then \
	    echo "==> clearing stale kernel ctrl:swapcaps keymap so keyd swap works on VTs"; \
	    printf 'keycode 29 = Control\nkeycode 58 = Caps_Lock\n' | sudo loadkeys - 2>/dev/null || true; \
	  fi; \
	fi
	@echo "==> done (system reconfigured)"
	@echo ""
	@echo "--- NEXT STEPS ---"
	@echo "A reconfigure builds and activates the new generation, but it does"
	@echo "not restart already-running services onto their new config:"
	@echo "  sudo herd restart keyd     # if %keyd-config changed"
	@echo "  sudo herd status           # what is running now"
	@echo ""
	@echo "The previous generation stays in the GRUB menu, so a bad boot is a"
	@echo "reboot away from being undone."

# ---------------------------------------------------------------------------
# Emacs daemon for remote (ssh) terminal clients
#
#   make emacs-serve   - start the daemon here, then print how to attach to it
#   make emacs-unserve - shut the daemon down
#
# Run this on the machine that HOLDS the Emacs session (the main desktop);
# other machines attach with `ssh -t <host> emacsclient -t`.
# ---------------------------------------------------------------------------
.PHONY: emacs-serve emacs-receive-ssh emacs-unserve emacs-attach emacs-connect-ssh

# The home base, named by ROLE rather than by mechanism.
#
#   HOMEBASE       the MACHINE: the ssh target, the one with uptime, the
#                  fallback for anything that just needs a host.
#   HOMEBASE_GUIX  where guix work happens -- the emacs daemon, the
#                  hygiene jobs.  Today a CONTAINER, because HOMEBASE is a
#                  Mac and cannot run guix natively.
#
# The fallback is the whole point.  `?=' leaves an exported value alone and
# home/common.scm exports HOMEBASE_GUIX=orb-guix, so today it resolves to
# the container.  Give the home base a machine that runs guix natively --
# a Guix System desktop -- and you delete that one env entry: HOMEBASE_GUIX
# collapses to HOMEBASE here, with no rename anywhere else.  That is why it
# is not HOMEBASE_CONTAINER (names the mechanism, which is the part meant to
# disappear) and not HOMEBASE_MACHINE (a second name for the same host, which
# would outlive the Mac).
#
# Known inconsistency, accepted deliberately: bin/homebase already owns a
# HOMEBASE_* namespace of SERVICE knobs (HOMEBASE_STATE,
# HOMEBASE_HYGIENE_MINUTES, HOMEBASE_AUTOSAVE_REPO -- paths and numbers), so
# a hostname joining it reads slightly oddly either way.
#
# Override either: make emacs-attach HOMEBASE_GUIX=geeeks
HOMEBASE ?= minius
HOMEBASE_GUIX ?= $(HOMEBASE)

# Host running `make emacs-serve`. Override: make emacs-attach EMACS_HOST=geeeks
# The daemon lives where guix lives, so this follows HOMEBASE_GUIX.
EMACS_HOST ?= $(HOMEBASE_GUIX)
# The account to ssh in as on EMACS_HOST: that machine's `user = "..."` in
# machines.toml (as bin/ssh-mesh reads it), else a User that ~/.ssh/config
# sets for the host, else root for orb-guix (the OrbStack container runs as
# root; it has no machines.toml table because gpg-hub and register-machine
# expect a signing_subkey in every one), else durant. Without it ssh sends
# THIS machine's name, which is wrong from popowl (durants) to minius (durant).
# Override: make emacs-attach EMACS_USER=someone
emacs-toml-user = $(shell awk -v h='[machines.$(EMACS_HOST)]' \
  '/^\[/ { t = ($$1 == h) } t && /^user[ \t]*=/ { gsub(/"/, "", $$3); print $$3; exit }' \
  $(CURDIR)/machines.toml 2>/dev/null)
emacs-ssh-config-user = $(filter-out $(USER),$(shell ssh -G $(EMACS_HOST) 2>/dev/null | awk '$$1 == "user" { print $$2; exit }'))
EMACS_USER ?= $(or $(emacs-toml-user),$(emacs-ssh-config-user),$(if $(filter orb-guix,$(EMACS_HOST)),root),durant)
# Use a full path here if ssh's non-interactive shell can't find emacsclient,
# e.g. make emacs-attach REMOTE_EMACSCLIENT=/opt/homebrew/bin/emacsclient
REMOTE_EMACSCLIENT ?= emacsclient
# What emacs-attach runs on EMACS_HOST. An ssh command gets a non-interactive
# shell: no Guix Home profile on PATH, and inside the orb-guix container no
# XDG_RUNTIME_DIR (compose.guix.yaml gives it only to the container's own
# processes, so Shepherd's daemon listens in /tmp/xdg-runtime-root/emacs while
# a bare emacsclient over ssh looks elsewhere). So: add the usual bin dirs,
# use the first server socket found, else plain emacsclient -t (its own
# lookup, which is what macOS needs). When the DAEMON has no terminfo for
# TERM (Ghostty's xterm-ghostty on orb-guix: "Terminal type ... is not
# defined") it attaches again as xterm-256color. Only the daemon's answer
# counts: an infocmp in the ssh shell can find an entry (/etc/terminfo) that
# the daemon's ncurses never searches.
emacs-attach-remote = PATH=$$HOME/.guix-home/profile/bin:/opt/homebrew/bin:/usr/local/bin:$$PATH; \
  u=$$(id -u); set --; \
  for d in $${XDG_RUNTIME_DIR:-/nonexistent}/emacs /tmp/xdg-runtime-root/emacs /run/user/$$u/emacs $${TMPDIR:-/tmp}/emacs$$u; do \
    if [ -S $$d/server ]; then set -- -s $$d/server; break; fi; \
  done; \
  err=$$(mktemp); $(REMOTE_EMACSCLIENT) "$$@" -t 2>$$err; rc=$$?; \
  if grep -q "is not defined" $$err; then \
    TERM=xterm-256color $(REMOTE_EMACSCLIENT) "$$@" -t; rc=$$?; \
  else cat $$err >&2; fi; \
  rm -f $$err; exit $$rc

# Kept as an alias because "receive ssh" describes the intent.
emacs-receive-ssh: emacs-serve
emacs-connect-ssh: emacs-attach

emacs-serve:
	@EMACS_BIN="$$(command -v emacs 2>/dev/null)"; \
	if [ -z "$$EMACS_BIN" ] && [ -x /Applications/Emacs.app/Contents/MacOS/Emacs ]; then \
	  EMACS_BIN=/Applications/Emacs.app/Contents/MacOS/Emacs; \
	fi; \
	EMACSCLIENT_BIN="$$(command -v emacsclient 2>/dev/null)"; \
	SHORT_HOST="$$(hostname -s 2>/dev/null || hostname)"; \
	TS_BIN="$$(command -v tailscale 2>/dev/null)"; \
	if [ -z "$$TS_BIN" ] && [ -x /Applications/Tailscale.app/Contents/MacOS/Tailscale ]; then \
	  TS_BIN=/Applications/Tailscale.app/Contents/MacOS/Tailscale; \
	fi; \
	echo ""; \
	echo "=== Starting Emacs daemon on $$SHORT_HOST ==="; \
	if [ -z "$$EMACS_BIN" ]; then \
	  echo "  ERROR: no emacs binary found (brew install emacs-plus / guix install emacs)"; \
	  exit 1; \
	fi; \
	answers() { [ -n "$$EMACSCLIENT_BIN" ] && "$$EMACSCLIENT_BIN" -a false -e '(emacs-version)' >/dev/null 2>&1; }; \
	if answers; then \
	  echo "  Daemon already running - leaving it alone."; \
	elif command -v herd >/dev/null 2>&1 && herd status emacs >/dev/null 2>&1; then \
	  echo "  herd start emacs   (Guix Home's Shepherd owns the daemon: %emacs-layer)"; \
	  herd start emacs >/dev/null || { echo "  ERROR: herd start emacs failed; see: herd status emacs"; exit 1; }; \
	  i=0; until answers || [ $$i -ge 120 ]; do sleep 1; i=$$((i+1)); done; \
	  answers || { echo "  ERROR: emacs service started but no server answered in 120s; see: herd status emacs"; exit 1; }; \
	  echo "  Daemon ready after $${i}s."; \
	else \
	  echo "  $$EMACS_BIN --daemon"; \
	  if ! "$$EMACS_BIN" --daemon; then \
	    if answers; then echo "  Another Emacs started the server first - using that one."; \
	    else echo "  ERROR: daemon failed to start (see output above)"; exit 1; fi; \
	  fi; \
	fi; \
	echo ""; \
	echo "=== Requirements ==="; \
	echo "  [ok] emacs       : $$EMACS_BIN"; \
	if [ -n "$$EMACSCLIENT_BIN" ]; then \
	  echo "  [ok] emacsclient : $$EMACSCLIENT_BIN"; \
	else \
	  echo "  [--] emacsclient : NOT on PATH (needed on BOTH ends)"; \
	fi; \
	SSHD_OK=no; \
	if command -v nc >/dev/null 2>&1; then \
	  nc -z -w 1 127.0.0.1 22 >/dev/null 2>&1 && SSHD_OK=yes; \
	elif command -v ss >/dev/null 2>&1; then \
	  ss -ltn 2>/dev/null | grep -q ':22 ' && SSHD_OK=yes; \
	fi; \
	if [ "$$SSHD_OK" = yes ]; then \
	  echo "  [ok] sshd        : listening on port 22"; \
	else \
	  echo "  [--] sshd        : not listening on port 22 - enable it:"; \
	  if [ "$(os)" = "$(OS_MAC)" ]; then \
	    echo "         sudo systemsetup -setremotelogin on"; \
	    echo "         (or System Settings > General > Sharing > Remote Login)"; \
	  else \
	    echo "         sudo systemctl enable --now sshd    # or: herd start sshd"; \
	  fi; \
	fi; \
	TS_HOST=""; TS_FQDN=""; \
	if [ -n "$$TS_BIN" ]; then \
	  TS_IP="$$("$$TS_BIN" ip -4 2>/dev/null | head -1)"; \
	  if [ -n "$$TS_IP" ]; then \
	    TS_HOST="$$("$$TS_BIN" status 2>/dev/null | awk -v ip="$$TS_IP" '$$1==ip {print $$2; exit}')"; \
	    TS_FQDN="$$("$$TS_BIN" status --json 2>/dev/null | tr ',' '\n' | grep -m1 '"DNSName"' | sed 's/.*: *"//; s/\.*"$$//')"; \
	    echo "  [ok] tailscale   : up as $$TS_HOST ($$TS_IP)"; \
	  else \
	    echo "  [--] tailscale   : installed but not connected - run: $$TS_BIN up"; \
	  fi; \
	else \
	  echo "  [--] tailscale   : not installed (only needed to reach this box off-LAN)"; \
	fi; \
	echo ""; \
	echo "=== Attach from another machine ==="; \
	echo "  # Same LAN:"; \
	echo "  ssh -t $$SHORT_HOST.local emacsclient -t"; \
	if [ -n "$$TS_HOST" ]; then \
	  echo ""; \
	  echo "  # Anywhere, over Tailscale (both machines must be on the tailnet):"; \
	  echo "  ssh -t $$TS_HOST emacsclient -t"; \
	  [ -n "$$TS_FQDN" ] && echo "  ssh -t $$TS_FQDN emacsclient -t   # if MagicDNS short names are off"; \
	fi; \
	echo ""; \
	echo "  # Or, from a checkout of this repo on the other machine:"; \
	TARGET_HOST="$${TS_HOST:-$$SHORT_HOST.local}"; \
	if [ "$$TARGET_HOST" = "$(HOMEBASE_GUIX)" ]; then \
	  echo "  make emacs-attach EMACS_HOST=$$TARGET_HOST"; \
	  echo "  # (EMACS_HOST=$$TARGET_HOST is the default because HOMEBASE_GUIX is $(HOMEBASE_GUIX) on all tailscale machines: bare 'make emacs-attach' works directly)"; \
	else \
	  echo "  make emacs-attach EMACS_HOST=$$TARGET_HOST"; \
	  echo "  # (EMACS_HOST defaults to $(HOMEBASE_GUIX) on all tailscale machines; override with EMACS_HOST=$$TARGET_HOST)"; \
	fi; \
	echo ""; \
	echo "=== Read-only peek (no attaching, no stray keystrokes) ==="; \
	if [ -n "$$TS_HOST" ]; then TRAMP_HOST="$$TS_HOST"; else TRAMP_HOST="$$SHORT_HOST.local"; fi; \
	echo "  # From your local Spacemacs, TRAMP into the session logs:"; \
	echo "  C-x C-f /ssh:$$TRAMP_HOST:~/.claude/projects/"; \
	echo "  # In dired: 's' then 't' sorts by time -> newest sessions are the active ones."; \
	echo "  # Open a .jsonl, then M-x auto-revert-tail-mode to follow it live."; \
	echo "  # If a transcript gets unwieldy: ~/.claude/bin/claude-slim-transcript <file>"; \
	echo ""; \
	echo "=== Notes ==="; \
	echo "  * -t forces a tty; without it emacsclient -t cannot open a terminal frame."; \
	echo "  * C-x C-c closes the remote frame only; the daemon keeps running."; \
	echo "  * ssh runs a non-interactive shell, so ~/.zshrc PATH edits may not apply."; \
	echo "    If 'command not found', use the full path:"; \
	echo "      ssh -t $$SHORT_HOST.local $$EMACSCLIENT_BIN -t"; \
	echo "  * The daemon must be started by the SAME user you ssh in as (socket is"; \
	echo "    per-user under \$$TMPDIR/emacs\$$UID/)."; \
	echo "  * Stop it with: make emacs-unserve"; \
	echo ""

# Run this on the machine you are sitting at; it attaches to EMACS_HOST's daemon.
emacs-attach:
	@echo ""
	@echo "=== Attaching to the Emacs daemon on $(EMACS_HOST) ==="
	@if [ "$(EMACS_HOST)" = "$(HOMEBASE_GUIX)" ]; then \
	  echo "  (using default HOMEBASE_GUIX=$(HOMEBASE_GUIX); override with EMACS_HOST=<host>)"; \
	fi
	@echo ""
	@echo "  ssh -t $(EMACS_USER)@$(EMACS_HOST) $(REMOTE_EMACSCLIENT) -t"
	@echo "    (run with Guix Home's bin on PATH and -s <the server socket it finds>)"
	@echo ""
	@echo "  ssh -t ......... force a tty, else emacsclient has no terminal to draw in"
	@echo "  emacsclient -t . open a terminal frame on the existing daemon"
	@echo "  C-x C-c ........ closes THIS frame only; the daemon keeps running"
	@echo ""
	@echo "  Other host?  make emacs-attach EMACS_HOST=geeeks"
	@echo "  Read-only?   C-x C-f /ssh:$(EMACS_USER)@$(EMACS_HOST):~/.claude/projects/   (TRAMP, no keystrokes sent)"
	@echo ""
	@ssh -t $(EMACS_USER)@$(EMACS_HOST) '$(emacs-attach-remote)'

# A daemon Guix Home's Shepherd runs (%emacs-layer) is stopped through herd,
# so Shepherd records it as stopped instead of seeing it die.
emacs-unserve:
	@if command -v herd >/dev/null 2>&1 && herd status emacs >/dev/null 2>&1; then \
	  herd stop emacs && echo "Emacs daemon stopped (herd stop emacs; make emacs-serve starts it again)."; \
	elif emacsclient -a false -e '(kill-emacs)' >/dev/null 2>&1; then \
	  echo "Emacs daemon stopped."; \
	else \
	  echo "No Emacs daemon was running."; \
	fi

# Refuse Guix home applies when / cannot hold the store and the download cache.
.PHONY: check-disk-floor check-disk-floor-tests guix-clean-1m check-guix-clean-tests
check-disk-floor:
	@bash "$(CURDIR)/bin/check-disk-floor" "$(firstword $(MAKECMDGOALS))"
check-disk-floor-tests:
	zsh tests/disk/floor.zsh

# Periodic Guix cleanup: delete >1m generations (package, home, pull, system),
# run guix gc (and restart user gpg-agent), deduplicate the store if >180 days
# since the last --optimize pass, and inspect active GC roots.
guix-clean-1m:
	@AGE="$${AGE:-1m}" OPTIMIZE_DAYS="$${OPTIMIZE_DAYS:-180}" bash "$(CURDIR)/bin/guix-clean"
check-guix-clean-tests:
	zsh tests/disk/guix-clean.zsh

# Rootless tests of the foreign-distro installer policy transaction.
.PHONY: check-guix-installer-tests
check-guix-installer-tests:
	bash -n guix-install.sh bin/seed-linux
	python3 tests/guix/apparmor.py
