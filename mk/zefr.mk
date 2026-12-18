# mk/zefr.mk -- the task-runner and agent test targets (check-tasks-tests and
# friends). The first group lifted out of the root Makefile (see
# docs/MAKEFILE_STRUCTURE.md); recipe text is unchanged, and the root Makefile
# includes this file in the place the group used to sit, so parse order is the
# same. Paths are relative to the repository root, where make is run.

# The end-to-end gate for .tasks.zsh and bin/task-tee.  Deliberately NOT a
# prerequisite of `check': every other check above only reads files, while this
# one starts two tmux servers, a container and a launchd agent (all under a
# per-run scratch $TMPDIR that its EXIT trap removes).  `check' must stay
# something you can run on any machine at any time without side effects.
# tee-smoke.zsh goes first because it is the only one of the three that runs
# ANYWHERE: bin/task-tee needs a scratch directory, a real /bin/sh and a signal,
# none of which are a machine's to refuse, while the two below need tmux and
# launchd. It is also the layer underneath them, so a failure there explains
# failures in the others rather than being explained by them. It runs twice:
# the second time against bin/job-tee, the old name launchd plists written
# before 2026-12-06 still run, which must behave exactly like bin/task-tee.
# compat-smoke.zsh proves the other old names (files, commands, variables,
# live state) still work, with a scratch HOME and a private tmux server, and
# no-job-word.zsh that no `job' is left outside its allowlist.
#
# check-jobs-tests and check-jobs-live-tests are the targets' names before the
# rename, kept as aliases.
.PHONY: check-tasks-tests check-jobs-tests
check-tasks-tests:
	@python3 tests/tasks/mr-agents.py
	@./tests/tasks/tee-smoke.zsh
	@TEE_SMOKE_TEE=bin/job-tee ./tests/tasks/tee-smoke.zsh
	@./tests/tasks/compat-smoke.zsh
	@./tests/tasks/no-job-word.zsh
	@./tests/tasks/smoke.zsh
	@./tests/tasks/claude-smoke.zsh
	@./tests/tasks/hibernate-smoke.zsh
	@./tests/tasks/watchdog-smoke.zsh
	@./tests/tasks/no-herdr-smoke.sh
	@./tests/tasks/zefr-home-smoke.zsh
	@./tests/tasks/engine-wrappers-smoke.zsh
check-jobs-tests: check-tasks-tests

# bin/agent-state-probe against fake agents on a private tmux server (through
# tests/tasks/private-tmux) and a stub herdr, then the state files
# (bin/agent-state-write in panes of a private server, bin/claude-launch and
# bin/check-claude-launcher against stubs and fixtures). Like check-tasks-tests,
# kept out of `check': it starts tmux servers and burns CPU for a few seconds.
# Then the reader (stage 45): the probe reading state records from a scratch
# --state-dir, against fake agents and the real writer in private panes.
.PHONY: check-agent-state-tests
check-agent-state-tests:
	@./tests/agent-state/smoke.zsh
	@./tests/agent-state/state-smoke.zsh
	@./tests/agent-state/reader-smoke.zsh

# Read-only watcher for "every Claude launch goes through the wrapper": exit 0
# when ~/.claude/local/claude execs bin/claude-launch, 1 for the stock wrapper
# (the agent-state hooks are not injected), 2 when it is missing or something
# else; a second install at ~/.local/bin/claude is a warning. Not part of
# `check': the answer is machine-specific.
.PHONY: check-claude-launcher
check-claude-launcher:
	@./bin/check-claude-launcher

# The container half of .tasks.zsh against a REAL engine -- the one thing
# check-tasks-tests above cannot do, because its `docker' and `podman' are scratch-dir
# scripts that record argv and so can only prove what was ASKED, never what was
# ANSWERED.  Needs a live container engine (podman or docker); without one the
# script prints one SKIP line and exits 0, so it is safe to invoke anywhere.
# Like check-tasks-tests, deliberately NOT a prerequisite of `check': it starts real
# containers, and `check' must stay something you can run on any machine at any
# time without side effects.
.PHONY: check-tasks-live-tests check-jobs-live-tests
check-tasks-live-tests:
	@./tests/tasks/podman-live.zsh
check-jobs-live-tests: check-tasks-live-tests

# The zefr checkout against the lock file: a warning, never a failure, and a SKIP
# where zefr is not cloned. Part of `check'. bin/check-zefr; docs/ZEFR_INVENTORY.md 11.6.
.PHONY: check-zefr check-zefr-tests
check-zefr:
	@./bin/check-zefr

# The dispatcher bin/zefr and the forwarding stubs, in a scratch HOME.
check-zefr-tests:
	@./tests/zefr/dispatch-smoke.sh
	@./tests/zefr/stubs-smoke.sh

# Run a target of the zefr checkout's own Makefile; SKIP where there is no
# checkout (the scripts below moved to zefr, and their tests with them).
define zefr_make
	@z=$$("$(CURDIR)/bin/zefr" where home 2>/dev/null); \
	if [ -n "$$z" ]; then $(MAKE) --no-print-directory -C "$$z" $(1); else echo "SKIP: no zefr checkout ($(1))"; fi
endef

# git-worktree-prune-safe, shared-dirs, mr-deregister, pushahead-private and
# launchd-login-ls live in zefr now; bin/ here holds forwarding stubs. Part of `check'.
.PHONY: check-zefr-leaves
check-zefr-leaves:
	$(call zefr_make,check-leaves)

# The owner's zefr hooks (zefr-hooks/): autosave, the loose-end writer, the tick's
# queue drain. In `check'.
.PHONY: check-zefr-hooks
check-zefr-hooks:
	@./tests/zefr-hooks/hooks-smoke.sh

# How far dot_files' live copies of the not-yet-moved scripts have drifted from zefr's
# (a warning, never a failure; SKIP without a zefr checkout). Part of `check'.
.PHONY: check-zefr-drift
check-zefr-drift:
	@./bin/check-zefr-drift

