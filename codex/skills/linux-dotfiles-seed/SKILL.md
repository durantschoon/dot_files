---
name: linux-dotfiles-seed
description: Bootstrap a new Linux machine for durantschoon's Guix Home dotfiles before Guix or SSH Git access exists.
---
Use the maintained script `bin/seed-linux` and checklist in
`docs/LINUX_SEED.md` in the dot_files repository. It must be runnable before
cloning the repository. Preserve the regular-user HOME; never run the whole
script as root. GitHub key registration requires the user's browser and access
to the private claude-config repository. Do not overwrite existing keys or
checkouts. Installing Guix means the package manager on an existing distro;
installing Guix System is a separate task. Creating or maintaining this workflow
does not authorize executing its machine-changing steps locally.
