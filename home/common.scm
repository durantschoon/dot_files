;;; home/common.scm --- THE home configuration: session facts + layers.
;;;
;;; This file replaced the divergent-copy pair base.scm/wayland.scm on
;;; 2026-08-13.  Those two files shared ~90% of their text, differed in six
;;; deliberate ways (emacs flavor, firefox and the default browser, espanso,
;;; the gsettings gate, the `make apply-guix-packages' hint strings, and the %session record
;;; itself), and drifted everywhere else: aspell, cmake, openjdk,
;;; clojure-tools, just, the IPython startup files and the claude-code-ide
;;; clone were each added to one file and silently never reached the machine
;;; deploying the other (a9503ff, 6cae015).  check-home-sync policed the drift
;;; at the NAME level; nothing policed content.  Folding both into one
;;; parameterized source removes the entire failure class, and check-home-sync
;;; with it.
;;;
;;; THE SHAPE.  Two axes, deliberately kept apart:
;;;
;;;   SESSION   facts about the machine's graphical session (which
;;;             compositor, which protocols it implements).  You do not
;;;             choose these; the machine does.  Entry files pick a record.
;;;   LAYERS    features you opt into (espanso, the emacs setup, the gpg
;;;             ssh-agent...).  You choose these; the default is all of
;;;             them, and a future machine wanting a subset passes its own
;;;             list to dotfiles-home #:layers.
;;;
;;; The entry files are what `make apply-guix-packages' / `make apply-guix-desktop-gnome' deploy, and
;;; they are three lines each: load this file, call (dotfiles-home <session>).
;;; The compositor-coupling rules apply here unchanged -- `make
;;; check-session-coupling' walks home/*.scm, and any code line naming a
;;; compositor outside a [session]-tagged line fails.
;;;
;;; WHY IS THIS NOT JUST RDE?  Ask it now, before reading further -- everyone
;;; does, including the author.  rde <https://git.sr.ht/~abcdw/rde> (Andrew
;;; Tropin) is the mature version of exactly this idea: `features' like
;;; (feature-emacs) that contribute to Guix Home and Guix System at once,
;;; maintained by people who are not me.  Not using it (yet) is deliberate,
;;; and the full answer -- with the pre-committed triggers for switching --
;;; lives in README.md's "Why not rde?" section.  The short form: this repo's
;;; configs are explanations as much as configuration, and a framework would
;;; own decisions these files currently explain; the layer machinery below is
;;; ~a hundred lines over Guix's own service extensions, which is a config to
;;; maintain, not a framework; and at two sessions and seven layers, rde's
;;; weight buys a feature library this setup would use three entries of.  If
;;; the machinery here ever grows framework-shaped, evaluate rde BEFORE
;;; adding to it -- the layer contract (session facts in, packages + services
;;; out) maps cleanly onto rde features, so the port is bounded.
;;;
;;; TWO LOAD-BEARING NAMES for tooling that reads this file textually:
;;;
;;;   %base-packages   build-aux/add-pkg.scm inserts new package specs by
;;;                    matching (define %base-packages '(...)) BY NAME.  Keep
;;;                    the define, keep the name, keep it a plain quoted list
;;;                    of strings, and keep at least one comment inside the
;;;                    list (the script inserts at the end of the leading
;;;                    uncommented run).
;;;   %wayland-packages  same script, WAYLAND_ONLY=1.
;;;
;;; LOCAL-FILE PATHS resolve relative to THIS file's directory (home/), same
;;; as they did in the old pair -- the local-file macro captures its source
;;; location.  The one cwd-dependent exception is the espanso/private probe,
;;; marked below; the Makefile's repo-root warning is what licenses it.

(use-modules (gnu home)
             (gnu home services)
             (gnu home services gnupg)
             (gnu home services shells)
             (gnu home services shepherd)
             (gnu packages)
             (gnu packages bash)        ;bash -- for the homebase-tick timer
             (gnu packages glib)
             (gnu services)            ;service-kind, service-type-name -- for
                                       ;the layer ownership check
             (guix download)
             (guix build-system copy)
             (guix build-system font)
             (guix build copy-build-system)
             (guix build utils)
             (guix packages)
             (guix gexp)
             (ice-9 format)
             (ice-9 ftw)               ;scandir -- for %claude-skill-entries
             (ice-9 rdelim)            ;read-line -- for orbstack-kernel?
             (srfi srfi-1)
             (srfi srfi-9))

;; One home-files entry per skill directory under claude/skills, so that
;; ~/.claude/skills is a real directory holding store symlinks rather than a
;; store symlink itself.  Declaring ".claude/skills" as a single recursive
;; local-file made the whole directory read-only, and Claude Code could no
;; longer write ~/.claude/skills/synced -- skills synced from claude.ai simply
;; stopped landing.  (It also made the first `guix home reconfigure' on a
;; machine that already HAD a ~/.claude/skills die in the symlink manager,
;; which backs up a colliding path with copy-file and so cannot back up a
;; directory: "sendfile: Is a directory".)
;;
;; The list is scanned at evaluation time rather than spelled out, so adding a
;; skill to the claude/ submodule needs no edit here.  Two consequences of
;; scanning:
;;
;;   - The path is computed, so it cannot be a literal for the local-file
;;     macro to resolve against this file's directory.  It is resolved the way
;;     home/base.scm finds this file -- (current-filename) with a repo-root
;;     fallback -- made absolute, and handed over as assume-valid-file-name,
;;     which is the documented way to say "already resolved, do not warn".
;;   - An uninitialized claude/ submodule yields an empty list here rather
;;     than an error.  That is fine: `make apply-guix-packages' initializes the submodule
;;     first and the literal claude/ local-files in the service below still
;;     fail loudly if it is missing.
(define (skill-directory-names source-dir)
  (if (file-exists? source-dir)
      (let ((root (canonicalize-path source-dir)))
        (filter-map
         (lambda (name)
           (let ((dir (string-append root "/" name)))
             (and (not (member name '("." "..")))
                  (eq? 'directory (stat:type (stat dir)))
                  name)))
         (scandir root)))
      '()))

(define (scan-skill-entries source-dir target-prefix store-prefix exclude)
  (if (file-exists? source-dir)
      (let ((root (canonicalize-path source-dir)))
        (filter-map
         (lambda (name)
           (let ((dir (string-append root "/" name)))
             (and (not (member name '("." "..")))
                  (not (member name exclude))
                  (eq? 'directory (stat:type (stat dir)))
                  `(,(string-append target-prefix "/" name)
                    ,(local-file (assume-valid-file-name dir)
                                 (string-append store-prefix "-" name)
                                 #:recursive? #t)))))
         (scandir root)))
      '()))

(define %claude-skills-directory
  (string-append (dirname (or (current-filename) "home/common.scm"))
                 "/../claude/skills"))

;; Skills that live in dot_files itself rather than in the claude/ submodule
;; (herdr-notify): the scan above never saw them, so they reached only the
;; machine where someone had linked them by hand.  claude/skills wins on any
;; name collision, as gemini/skills does below.
(define %dotfiles-skills-directory
  (string-append (dirname (or (current-filename) "home/common.scm"))
                 "/../skills"))

(define %claude-skill-entries
  (append
   (scan-skill-entries %claude-skills-directory
                       ".claude/skills"
                       "claude-skill"
                       '())
   (scan-skill-entries %dotfiles-skills-directory
                       ".claude/skills"
                       "dotfiles-skill"
                       (skill-directory-names %claude-skills-directory))))

;; One home-files entry per skill directory under gemini/skills, plus the
;; shared skills under claude/skills (with gemini/skills winning on any name
;; collision), so that ~/.gemini/config/skills is a real directory holding
;; store symlinks and Antigravity automatically picks up Claude skills on every
;; apply.  Reusing the "claude-skill-" store name deduplicates the store
;; derivations with %claude-skill-entries.
(define %gemini-skills-directory
  (string-append (dirname (or (current-filename) "home/common.scm"))
                 "/../gemini/skills"))

(define %gemini-skill-entries
  (let ((own-names (skill-directory-names %gemini-skills-directory)))
    (append
     (scan-skill-entries %gemini-skills-directory
                         ".gemini/config/skills"
                         "gemini-skill"
                         '())
     (scan-skill-entries %claude-skills-directory
                         ".gemini/config/skills"
                         "claude-skill"
                         own-names))))

;; Babashka: native Clojure interpreter (not in Guix, fetch binary from GitHub)
(define babashka
  (package
    (name "babashka")
    (version "1.12.216")
    (source (origin
              (method url-fetch)
              (uri (string-append "https://github.com/babashka/babashka/releases/download/v"
                                 version "/babashka-" version "-linux-amd64-static.tar.gz"))
              (sha256 (base32 "18vb8yw2y6kk1fydyw1wjm7ja4gqlfl56168rp62v2pi62dqb19y"))))
    (build-system copy-build-system)
    (arguments
     '(#:install-plan '(("bb" "bin/bb"))
       #:phases (modify-phases %standard-phases
                  (delete 'install-license-files))))
    (home-page "https://github.com/babashka/babashka")
    (synopsis "Native, fast starting Clojure interpreter for scripting")
    (description "Babashka is a native Clojure interpreter for scripting.")
    (license #f)))

;; GitHub CLI: Guix packages no "gh" (nor "github-cli") at the channels.scm
;; commit, so fetch the upstream release binary.  Unlike the Claude Code
;; binary (see bin/install-claude.sh) this one is a static Go build -- no
;; ld-linux loader, no shared libs -- so it runs on Guix unwrapped.
;; Installing it does NOT log it in: gh keeps its token in the OS keyring,
;; which nothing here tracks, so `gh auth login' is a one-time step per
;; machine -- the same deal as the `ssh-add' note on gpg-agent below.
(define github-cli
  (package
    (name "github-cli")
    (version "2.97.0")
    (source (origin
              (method url-fetch)
              (uri (string-append "https://github.com/cli/cli/releases/download/v"
                                  version "/gh_" version "_linux_amd64.tar.gz"))
              (sha256 (base32 "04l104py27lfx1cy8qg4p00qh29fc9d8pdzw1nnv318zgr4vijd2"))))
    (build-system copy-build-system)
    (arguments
     '(#:install-plan '(("bin/gh" "bin/gh")
                        ("share/man/" "share/man"))
       #:phases (modify-phases %standard-phases
                  (delete 'install-license-files))))
    (home-page "https://cli.github.com")
    (synopsis "GitHub command-line tool")
    (description "The GitHub CLI, @command{gh}, brings pull requests, issues,
releases and other GitHub features to the terminal.")
    (license #f)))

;; Glow: Guix proper and Nonguix have no package at the pinned channels.scm
;; commits, so install Charmbracelet's static Go release binary.  Keep this
;; expression in sync with manifests/base.scm.
(define glow
  (package
    (name "glow")
    (version "3.0.0")
    (source (origin
              (method url-fetch)
              (uri (string-append
                    "https://github.com/charmbracelet/glow/releases/download/v"
                    version "/glow_" version "_Linux_x86_64.tar.gz"))
              (sha256
               (base32 "0y1zqcxqw3kqz861lqqv6bn7gc15cgzax4a2wjpd466c595mxq0k"))))
    (build-system copy-build-system)
    (arguments
     '(#:install-plan '(("glow" "bin/glow")
                        ("completions/glow.bash"
                         "share/bash-completion/completions/glow")
                        ("completions/glow.zsh" "share/zsh/site-functions/_glow")
                        ("completions/glow.fish"
                         "share/fish/vendor_completions.d/glow.fish")
                        ("manpages/glow.1.gz" "share/man/man1/glow.1.gz"))
       #:phases (modify-phases %standard-phases
                  (delete 'install-license-files))))
    (home-page "https://github.com/charmbracelet/glow")
    (synopsis "Render Markdown in the terminal")
    (description "Glow is a terminal-based Markdown reader with a TUI.")
    (license #f)))

;; Freeplane: mind mapping.  Guix packages neither this nor FreeMind, which it
;; forked from and whose .mm files it still reads -- FreeMind itself has had no
;; release since 2014, so the fork is the live one.
;;
;; THE JAVA VERSION IS PINNED, and that is the part a version bump will break.
;; freeplane.sh refuses to launch outside Java 8 or 11-23:
;;
;;   Currently, freeplane requires java version 8 or from 11 to 23
;;
;; while Guix's plain `openjdk' is 25 -- out of range, and already on PATH here
;; because %base-packages installs it for the SankeyFin toolchain.  So the
;; launcher sets FREEPLANE_JAVA_HOME to openjdk@21 (an LTS, mid-range)
;; explicitly rather than letting freeplane.sh search PATH and find the 25.
;;
;; That pin is invisible to everything else: it is an environment variable set
;; inside this one wrapper, so `java' on your PATH stays whatever the profile
;; says.  Two JDKs coexisting is the normal case in Guix, not a workaround.
;;
;; FREEPLANE_USE_UNSUPPORTED_JAVA_VERSION=1 is upstream's escape hatch and is
;; deliberately NOT used -- it silences the check rather than satisfying it,
;; and a mind map is not where you want to discover an incompatibility.
;;
;; PATH is set in the wrapper too, and is not optional: freeplane.sh shells out
;; to grep/awk/sed/tr/which just to parse `java -version'.  With an empty PATH it
;; fails in the version check, before Java is ever invoked.
;;
;; TEXT SIZE is not a packaging concern, but this is where you will come looking
;; for it.  The knob is `display_scale' (a percentage) in
;; ~/.config/freeplane/1.12.x/auto.properties -- 1.13 keeps using the 1.12.x
;; profile deliberately, see the README.txt it drops in 1.13.x.  UITools scales
;; by user_defined_screen_resolution * display_scale / 7200, so one number moves
;; node text, icons, map and chrome together.  (~/.config/freeplane is where
;; freeplane.sh puts the profile, for this package and for ZPlane, the fork
;; build, on the Mac.  The stock Freeplane.app on the Mac uses ~/.freeplane
;; instead -- not ~/Library/Application Support/freeplane, which only the
;; source build ever wrote; see docs/FREEPLANE_PROFILES.md.)
;;
;; `defaultfontsize' LOOKS like the knob and is not: NodeStyleController falls
;; back to it only when no style names a size, and both the stock
;; standard-1.6.mm template and the existing maps in ~/MindMaps pin SIZE="10" in
;; their default style, so changing it does nothing visible.
;;
;; One zoom-in step is one entry along predefined_zoom_levels
;; (...,90%,100%,110%,120%,...) -- MapViewController.zoomIn walks that list --
;; so display_scale=120 is "zoomed in twice", made permanent.
;;
;; auto.properties is per-machine and Freeplane rewrites it wholesale from
;; memory on exit, which is why it is not deployed from this repo: edit it only
;; while Freeplane is shut down, or set it in Tools > Preferences > Appearance >
;; Display scale (%).
(define freeplane
  (package
    (name "freeplane")
    (version "1.13.3")
    (source (origin
              (method url-fetch)
              (uri (string-append "https://github.com/freeplane/freeplane/releases/download/"
                                  "release-" version "/freeplane_bin-" version ".zip"))
              (sha256 (base32 "115s2h95m4bqzymhcslxw7cwwhgx6cjzpyr9rb84f32fx7nl1b7i"))))
    (build-system copy-build-system)
    ;; The release is a .zip, so the unpack phase needs unzip; tar cannot read it.
    (native-inputs (list (specification->package "unzip")))
    (arguments
     (list
      #:install-plan #~'(("." "share/freeplane"))
      #:phases
      #~(modify-phases %standard-phases
          ;; Prebuilt jars and a shell script: nothing to strip, and no ELF
          ;; RUNPATH for validate-runpath to walk.
          (delete 'strip)
          (delete 'validate-runpath)
          (add-after 'install 'make-launcher
            (lambda _
              (let* ((share (string-append #$output "/share/freeplane"))
                     (bin   (string-append #$output "/bin")))
                (chmod (string-append share "/freeplane.sh") #o555)
                (mkdir-p bin)
                (call-with-output-file (string-append bin "/freeplane")
                  (lambda (port)
                    (format port "#!~a/bin/sh
export FREEPLANE_JAVA_HOME=~a
export PATH=~a/bin:~a/bin:~a/bin:~a/bin:~a/bin:$PATH
exec ~a/freeplane.sh \"$@\"
"
                            #$(specification->package "bash-minimal")
                            #$(specification->package "openjdk@21")
                            #$(specification->package "coreutils")
                            #$(specification->package "grep")
                            #$(specification->package "gawk")
                            #$(specification->package "sed")
                            #$(specification->package "which")
                            share)))
                (chmod (string-append bin "/freeplane") #o555)))))))
    (home-page "https://www.freeplane.org")
    (synopsis "Mind mapping and knowledge management (FreeMind's successor)")
    (description "Freeplane is a Java mind-mapping application, the actively
maintained fork of FreeMind.  It reads and writes FreeMind's @file{.mm} files.
Licensed GPLv2+; the field below follows the @code{babashka}/@code{github-cli}
convention in this file of not importing @code{(guix licenses)}.")
    (license #f)))

;; CaskaydiaCove: Cascadia Code patched with Nerd Font glyphs, the terminal
;; font the starship prompt is written for (starship/starship.toml's package
;; and python symbols live in the Nerd Font private-use area).  Guix has
;; `font-microsoft-cascadia', but that is the unpatched font: the prompt's
;; icons would still render as `?'.  Pinned to a Nerd Fonts release rather
;; than "latest" because url-fetch needs a fixed hash.
;;
;; This only matters where Guix's fontconfig is what DRAWS the terminal -- a
;; Linux desktop.  Under WSL the terminal is Windows Terminal or ConEmu, which
;; read Windows fonts, so there the font is installed on the Windows side.
(define font-caskaydia-cove-nerd
  (package
    (name "font-caskaydia-cove-nerd")
    (version "3.5.1")
    (source (origin
              (method url-fetch)
              (uri (string-append "https://github.com/ryanoasis/nerd-fonts/releases/download/v"
                                  version "/CascadiaCode.tar.xz"))
              (sha256 (base32 "0sc3m8imzx4ii5vg0m2b9a20njg0bmqi6i9nxsinm17206a8wndf"))))
    (build-system font-build-system)
    (home-page "https://www.nerdfonts.com")
    (synopsis "Cascadia Code with Nerd Font icon glyphs")
    (description "CaskaydiaCove is Microsoft's Cascadia Code patched by the
Nerd Fonts project with icon glyphs used by shell prompts and editors, in
Nerd Font (NF), Mono (NFM) and Propo (NFP) variants.  Licensed OFL-1.1; the
field below follows this file's convention of not importing
@code{(guix licenses)}.")
    (license #f)))

;; ---------------------------------------------------------------------------
;; Session records -- the one place a session is described.         ;[session]
;;
;; An ENTRY FILE picks one of these and hands it to dotfiles-home; nothing
;; else may name a compositor (make check-session-coupling enforces it).
;; Entries are FACTS, not conclusions -- consumers inside the layers derive
;; the conclusions, so flipping a fact updates every consequence at once.
;;
;; The facts:
;;
;;   wayland?             A Wayland compositor is the session.  Drives espanso
;;                        (packages, shepherd service, config files -- espanso
;;                        reads evdev and speaks the virtual-keyboard
;;                        protocol, useless without a compositor) and the
;;                        emacs flavor (pgtk talks Wayland natively; the
;;                        plain build is for hosts with no session to talk to).
;;   nonguix-substitutes? The deploying host's DAEMON carries nonguix's
;;                        substitute URL and signing key.  This is a HOST
;;                        guarantee, not taste: nonguix's firefox resolves
;;                        anywhere channels.scm is pulled, but without the
;;                        daemon config the machine quietly COMPILES FIREFOX
;;                        FROM SOURCE.  Drives whether firefox is installed,
;;                        and with it the default-browser choice.
;;   pinentry-*           Which pinentry, as package name AND binary name --
;;                        Guix does not keep those in sync across flavours
;;                        (pinentry-gtk2 ships bin/pinentry-gtk-2).
;;   wslg-pinentry        #f, or a (PACKAGE . BINARY) pair naming the pinentry
;;                        to run when the host turns out to be WSL with WSLg.
;;                        Only a session that CAN land on WSL names one: the
;;                        foreign record is shared by Pop!_OS, Docker and WSL,
;;                        and which of those it is cannot be known until the
;;                        agent asks for a prompt.  See session-pinentry.
;;   has-gsettings?     gsettings reaches a schema daemon here.  The
;;                        foreign session keeps #t deliberately: base.scm ran
;;                        unGated on Pop!_OS-with-GNOME for years, and the
;;                        call is best-effort -- on a truly headless host it
;;                        fails without aborting activation, which is the
;;                        historical behavior, preserved.
;;   never-suspend-on-ac? Disable GNOME's automatic AC suspend policy.  This
;;                        is true only for the managed GNOME session; battery
;;                        suspend and explicit user-requested suspend remain.
;;   wlr-data-control?    The compositor implements the wlr-data-control
;;                        protocol.  THE espanso fact: without it espanso's
;;                        clipboard backend silently pastes stale clipboard
;;                        contents (observed 2026-08-13), so the generated
;;                        espanso config forces backend Inject.  GNOME's
;;                        Mutter does not implement it.  Under EWM: UNVERIFIED,
;;                        likely #t (Smithay implements it) -- but leave #f
;;                        until proven, because a wrong #t re-breaks expansion
;;                        silently while a wrong #f is merely conservative.
;;   radicle?             This machine runs Radicle (rad, git-remote-rad and a
;;                        radicle-node service).  #f only on orb-guix
;;                        (%orb-guix-session): minius, the Mac hosting it,
;;                        does all Radicle work, so the container carries
;;                        neither the tools nor a node (durant, 2026-11-20).
;;   wayland-display      The socket name the compositor binds in
;;                        XDG_RUNTIME_DIR; espanso's service falls back to it
;;                        when shepherd's environment lacks WAYLAND_DISPLAY.
;;
;; The EWM session record is real (below, after %foreign-session), deployed
;; by home/ewm.scm via `make apply-guix-desktop' -- see docs/EWM_TRIAL_PLAN.md for the
;; trial this serves.
(define %gnome-wayland-session                                      ;[session]
  '((name                 . gnome-wayland)                          ;[session]
    (wayland?             . #t)
    (nonguix-substitutes? . #t)
    (pinentry-package     . "pinentry-gnome3")                      ;[session]
    (pinentry-binary      . "pinentry-gnome3")                      ;[session]
    (wslg-pinentry        . #f)                                     ;[session]
    (has-gsettings?       . #t)                                     ;[session]
    (never-suspend-on-ac? . #t)                                     ;[session]
    (wlr-data-control?    . #f)                                     ;[session]
    (local-gpg-agent?     . #t)
    (radicle?             . #t)
    (wayland-display      . "wayland-0")))

;; The foreign-distro session: guix home as a package manager on someone
;; else's OS (Pop!_OS with GNOME, Docker, WSL; Pop!_OS with COSMIC is
;; %cosmic-session, below).  No espanso (needs a compositor this
;; config does not manage), no firefox (see nonguix-substitutes? above),
;; plain emacs.
;;
;;   wslg-pinentry      pinentry-gtk2, measured on barnowl (WSL 2) 2026-09-30:
;;                      WSLg offers a display but no gcr system prompter, so
;;                      the pinentry above announces "No Gcr System Prompter
;;                      available, falling back to curses" and can then only
;;                      prompt in the terminal last registered with
;;                      updatestartuptty -- a push from anywhere else dies
;;                      with "agent refused operation".  pinentry-gtk-2 and
;;                      pinentry-qt both opened a window on :0; gtk2 is the
;;                      one kept, for a closure a fraction the size of Qt's.
(define %foreign-session
  '((name                 . foreign)
    (wayland?             . #f)
    (nonguix-substitutes? . #f)
    (pinentry-package     . "pinentry-gnome3")                      ;[session]
    (pinentry-binary      . "pinentry-gnome3")                      ;[session]
    (wslg-pinentry        . ("pinentry-gtk2" . "pinentry-gtk-2"))   ;[session]
    (has-gsettings?       . #t)                                     ;[session]
    (never-suspend-on-ac? . #f)                                     ;[session]
    (wlr-data-control?    . #f)                                     ;[session]
    (local-gpg-agent?     . #t)
    (radicle?             . #t)
    (wayland-display      . "wayland-0")))

;; The Guix container, wherever Docker runs it (OrbStack on the Mac, Docker on
;; WSL): the foreign session minus a local gpg-agent.  Under OrbStack the
;; container is named orb-guix and uses %orb-guix-session, below.
;;
;;   local-gpg-agent?   #f here.  The container signs through the Mac's agent
;;                      (build-aux/guix-container-gpg-bridge.sh), which writes
;;                      no-autostart to ~/.gnupg/common.conf so no local agent
;;                      takes over its socket.  A shepherd gpg-agent reads the
;;                      same file and exits on every start ("not starting in
;;                      supervised mode due to no-autostart", 2026-10-09), so
;;                      the gpg-ssh-agent layer is left out.  ssh in the
;;                      container uses per-forge key files instead
;;                      (build-aux/setup-guix-github-key.sh).
(define %container-session
  (map (lambda (entry)
         (case (car entry)
           ((name) '(name . container))
           ((local-gpg-agent?) '(local-gpg-agent? . #f))
           (else entry)))
       %foreign-session))

;; orb-guix: the Guix container under OrbStack on minius, minus Radicle.
;; minius does all Radicle work, so the container gets neither the tools nor a
;; radicle-node service (durant, 2026-11-20).  The Makefile's RADICLE_SKIP
;; turns the Radicle make targets into no-ops on the same host.
(define %orb-guix-session
  (map (lambda (entry)
         (case (car entry)
           ((name) '(name . orb-guix))
           ((radicle?) '(radicle? . #f))
           (else entry)))
       %container-session))

;; Pop!_OS 24.04 with System76's COSMIC desktop (popowl): still guix home on a
;; foreign distro, so everything the foreign record says about the HOST holds
;; (no nonguix substitutes in the daemon, the distro owns the login), but the
;; session IS a Wayland compositor -- so the wayland? layers (espanso, the pgtk
;; emacs, %wayland-packages) belong here, where %foreign-session leaves them
;; out.  Measured on popowl 2026-12-14:
;;
;;   wayland-display    "wayland-1": cosmic-comp binds that name in
;;                      XDG_RUNTIME_DIR with no second compositor running.
;;   wlr-data-control?  #t: `guix shell wayland-utils -- wayland-info' lists
;;                      zwlr_data_control_manager_v1 (and ext_data_control,
;;                      zwp_virtual_keyboard_manager_v1).  Unlike Mutter, so
;;                      espanso's clipboard backend is safe here.
;;   has-gsettings?,    kept from %foreign-session: what popowl ran with before
;;   pinentry-*         this record existed.
;;
;; espanso also needs the `input' group to read /dev/input/event* (root:input
;; 0660 on Pop!_OS); /dev/uinput is already granted to the seat user by
;; logind's uaccess ACL.  The espanso layer's activation says when the group
;; is missing.
(define %cosmic-session                                             ;[session]
  '((name                 . cosmic)
    (wayland?             . #t)
    (nonguix-substitutes? . #f)
    (pinentry-package     . "pinentry-gnome3")                      ;[session]
    (pinentry-binary      . "pinentry-gnome3")                      ;[session]
    (wslg-pinentry        . #f)                                     ;[session]
    (has-gsettings?       . #t)                                     ;[session]
    (never-suspend-on-ac? . #f)                                     ;[session]
    (wlr-data-control?    . #t)                                     ;[session]
    (local-gpg-agent?     . #t)
    (radicle?             . #t)
    (wayland-display      . "wayland-1")))

;; True where COSMIC's compositor is installed by the distro.  A file test,
;; not $XDG_CURRENT_DESKTOP, so `make apply-guix-packages' over ssh or from a
;; TTY picks the same record as one run inside the desktop.
(define (cosmic-host?)                                              ;[session]
  (file-exists? "/usr/bin/cosmic-comp"))

;; True under an OrbStack kernel: its /proc/version names orbstack, the same
;; test the Makefile's ORBSTACK_CHECK makes.
(define (orbstack-kernel?)
  (and (file-exists? "/proc/version")
       (string-contains-ci (call-with-input-file "/proc/version" read-line)
                           "orbstack")
       #t))

;; The EWM trial session (docs/EWM_TRIAL_PLAN.md), deployed by home/ewm.scm.
;;
;; This record describes the COEXISTENCE trial -- EWM on its own VT while
;; GNOME keeps running under GDM -- not an adopted EWM desktop.  Both facts
;; that differ from a post-adoption record are consequences of that:
;;
;;   wayland-display    "wayland-1", NOT wayland-0: GNOME already holds
;;                      wayland-0 in XDG_RUNTIME_DIR, so EWM, the second
;;                      concurrent compositor, binds the next free name.
;;                      At adoption (GDM gone) this becomes wayland-0.
;;   has-gsettings?     #f.  gnome-settings-daemon serves the GNOME session,
;;                      not the EWM VT; the keybindings activation prints its
;;                      skip note instead of half-working.  (GNOME's own
;;                      settings persist -- they were set on earlier applies.)
;;
;; Two TRIAL QUESTIONS are encoded here conservatively, per the convention
;; that guesses are labelled:
;;
;;   pinentry-*         pinentry-gnome3 prompts via the gcr system prompter
;;                      over D-Bus, which GNOME Shell provides and EWM likely
;;                      does not.  Its curses fallback still works, so the
;;                      trial keeps it and OBSERVES: run `ssh-add' or a gpg
;;                      sign from the EWM VT and see what prompts.  The trial
;;                      plan argues allow-emacs-pinentry (already in
;;                      extra-content) is the better endpoint there anyway.
;;   wlr-data-control?  UNVERIFIED, likely #t -- Smithay implements the
;;                      protocol; whether EWM enables it is THE question for
;;                      espanso's clipboard backend.  Check from the EWM VT:
;;                      guix shell wayland-utils -- wayland-info, looking for
;;                      zwlr_data_control_manager_v1.  Flip only after seeing
;;                      it; a wrong #t re-breaks expansion silently.
;;
;; Espanso is deliberately ABSENT from the trial anyway -- excluded by
;; #:layers in home/ewm.scm, not by a fact here.  Its requires (wayland?)
;; WOULD be satisfied under EWM; the problem is the trial's two concurrent
;; compositors: espanso detects keystrokes globally via evdev but injects
;; through whichever Wayland socket it connected to, so a trigger typed on
;; the EWM VT could paste into a GNOME window on the other VT.  Re-add the
;; layer at adoption, together with the wlr-data-control? answer.
(define %ewm-session                                                ;[session]
  '((name                 . ewm)
    (wayland?             . #t)
    (nonguix-substitutes? . #t)
    (pinentry-package     . "pinentry-gnome3")                      ;[session]
    (pinentry-binary      . "pinentry-gnome3")                      ;[session]
    (wslg-pinentry        . #f)                                     ;[session]
    (has-gsettings?       . #f)                                     ;[session]
    (never-suspend-on-ac? . #f)                                     ;[session]
    (wlr-data-control?    . #f)                                     ;[session]
    (local-gpg-agent?     . #t)
    (radicle?             . #t)
    (wayland-display      . "wayland-1")))

;; assq rather than assq-ref, so a mistyped key errors instead of returning
;; #f -- a silent #f reads as "capability absent" and misconfigures the
;; consumer, which is exactly the hidden-coupling failure this file exists
;; to end.
(define (session-ref session key)
  (let ((entry (assq key session)))
    (unless entry
      (error "session-ref: no such session fact" key))
    (cdr entry)))

;; Session-derived values used by more than one layer.  Plain named functions,
;; on purpose: when two layers need the same derivation (the zsh layer's
;; $BROWSER and the browser layer's xdg handler must name the SAME browser),
;; they call the same function with the session in hand.  Contrast rde, where
;; features share values through a config-wide get-value registry -- an
;; implicit channel where a missing or misspelled key surfaces far from its
;; cause.  Here the dependency is an ordinary identifier: mistype it and the
;; file does not evaluate.

(define (session-apply-command session)
  "The make target that deploys SESSION -- so every best-effort message names
the command that actually redeploys the config it appears in."
  ;; By entry file, not by wayland?: COSMIC is Wayland but deploys through
  ;; home/base.scm, as the foreign session does.
  (case (session-ref session 'name)
    ((gnome-wayland) "make apply-guix-desktop-gnome")                ;[session]
    ((ewm) "make apply-guix-desktop")
    (else "make apply-guix-packages")))

(define (session-emacs-package session)
  "emacs-pgtk on Wayland: the pgtk build talks Wayland natively instead of
going through the compositor's XWayland, and it is what EWM requires should
that experiment go anywhere (docs/EWM_TRIAL_PLAN.md).  Same 30.2 as the plain
build, so Spacemacs is unaffected.  The foreign session stays on plain emacs
-- headless and Docker hosts have no use for a GTK-linked Emacs.  The emacs
layer uses this ONE function for both the profile package and the daemon
service, which is what guarantees the daemon and `emacs' on PATH are the same
build."
  (if (session-ref session 'wayland?) "emacs-pgtk" "emacs"))

(define (session-browser session)
  "The default browser: firefox when the host can substitute it, else
librewolf.  Firefox earns the default on two measured counts -- the profiles
migrated from Pop!_OS live in ~/.config/mozilla/firefox, the XDG path Firefox
reads and librewolf (~/.librewolf) does not; and librewolf.cfg's
privacy.resistFingerprinting blanks the canvas that 1Password's sign-in QR
code is drawn on, while sanitizeOnShutdown drops the site storage its Secret
Key is cached in.  Both bite hardest through the default handler, where you
do not get to pick the browser at the point of use.  LibreWolf stays
installed either way."
  (if (session-ref session 'nonguix-substitutes?) "firefox" "librewolf"))

(define (session-browser-candidates session)
  "Browsers to try for the default, most preferred first, resolved on the
HOST at activation and shell start rather than at build time.  Firefox leads
for the reasons session-browser gives, and it need not come from Guix: Pop!_OS
ships it from apt (/usr/bin/firefox, /usr/share/applications/firefox.desktop),
which the foreign session cannot know about when it is built.  session-browser
is the last entry, so a host with no Firefox of its own still gets librewolf."
  (delete-duplicates (list "firefox" (session-browser session))))

(define (session-pinentry session)
  "The file gpg-agent.conf names as pinentry-program: pinentry-auto, a chooser
that decides per request (the Linux sibling of bin/pinentry-auto, which makes
the same kind of choice for macOS):

  PINENTRY_USER_DATA=USE_TTY=1  pinentry-curses from the session's pinentry
                               package (every flavour ships it), on the
                               requesting terminal.  .zshrc.starship sets the
                               variable for ssh logins.
  WSLg present                 the wslg-pinentry window, with DISPLAY
                               defaulted to WSLg's :0 -- shepherd starts the
                               agent with no DISPLAY, and an ssh request
                               carries none.  Only for a session that names a
                               wslg-pinentry pair: the foreign record cannot
                               know at build time whether it landed on WSL.
  anything else                the session's own pinentry.

The USE_TTY=1 branch is for EVERY session, measured on geeeks 2026-09-30:
over ssh, the gcr-based pinentry still finds the desktop's gcr prompter on the
default D-Bus socket, and with that desktop locked or idle it gets `Timeout:
the Gcr system prompter was already in use' and fails with `pinentry error'
-- it only falls back to curses when there is no prompter at all.

WSLg is recognized by /mnt/wslg plus the X socket it serves, not by the X
socket alone, which any Linux X session has."
  (let* ((pinentry-package (specification->package
                            (session-ref session 'pinentry-package)))
         (session-program
          (file-append pinentry-package
                       (string-append "/bin/"
                                      (session-ref session 'pinentry-binary))))
         (tty-program (file-append pinentry-package "/bin/pinentry-curses"))
         (wslg-pinentry (session-ref session 'wslg-pinentry))
         (wslg-program
          (and wslg-pinentry
               (file-append (specification->package (car wslg-pinentry))
                            (string-append "/bin/" (cdr wslg-pinentry))))))
    (program-file
     "pinentry-auto"
     #~(let* ((wslg-display ":0")
              (tty-requested?
               (string-contains (or (getenv "PINENTRY_USER_DATA") "")
                                "USE_TTY=1"))
              (window? (and #$(and wslg-pinentry #t)
                            (not tty-requested?)
                            (file-exists? "/mnt/wslg")
                            (file-exists? "/tmp/.X11-unix/X0")))
              (program (cond (tty-requested? #$tty-program)
                             (window? #$wslg-program)
                             (else #$session-program))))
         (when (and window? (not (getenv "DISPLAY")))
           (setenv "DISPLAY" wslg-display))
         (apply execl program program (cdr (command-line)))))))

;; Packages every session gets.  `make add-pkg PKG=<spec>' edits this list
;; (the define's name and quoted-list shape are its anchor -- see the header
;; before "improving" either).  Grouped by purpose IN COMMENTS rather than
;; split into layers: a package-only group is not a feature, and a layer must
;; earn its name with behavior -- services, activation, session logic.  (This
;; is a deliberate lesson from Spacemacs, where trivial one-package layers
;; multiplied until the layer list said little; see the layer-system notes
;; below.)
(define %base-packages
  '("git"
    "zsh"
    "starship"
    "grep"
    "shellcheck"
    "python" ; Python 3, including the python3 executable.
    "ripgrep"
    "fd"
    "fzf"
    "eza"
    "jq"
    "rclone"
    "rsync"
    "sox"
    "age"
    ;; alsa-utils is here for `arecord', which is what Claude Code's voice mode
    ;; needs.  It picks a capture backend in three steps: a bundled native NAPI
    ;; module, then arecord, then sox `rec'.  The native one cannot load on
    ;; Guix -- bin/install-claude.sh runs the binary through the Guix loader
    ;; with --library-path pointing at ~/.guix-profile/lib, which has no
    ;; libasound -- and it is caught and skipped silently.  Without arecord
    ;; that leaves the sox path, which appends
    ;;
    ;;     silence 1 0.1 3% 1 2.0 3%
    ;;
    ;; and so throws away everything below 3% amplitude.  This laptop's
    ;; internal mic idles at 0.43% and ordinary speech barely clears 3%, so the
    ;; whole stream was being discarded and voice reported "No speech
    ;; detected" -- with a working microphone.  The arecord path streams raw
    ;; with no silence gate at all, which is the actual fix.
    "alsa-utils"
    ;; Guix has a real fastfetch, so no shim is needed here.  .aliases only
    ;; defines its neofetch fallback when fastfetch is absent from PATH.
    "fastfetch"
    "file"
    "go"
    "qemu"
    "direnv"
    "emacs-vterm"
    ;; mg: the microscopic Emacs clone, for edits too small to wake the
    ;; Spacemacs daemon for.  It writes foo~ backups next to the file, which is
    ;; what `clean' in .aliases sweeps.
    "mg"
    "cmake"
    "glibc-locales"
    "keyd"
    "font-adobe-source-code-pro"
    "font-fira-code"
    "font-cica"
    ;; font-google-noto-emoji: the only emoji font here.  Until it was added,
    ;; every emoji on this machine rendered out of font-cica, which ships
    ;; monochrome emoji as a side effect of being a Japanese programming font.
    ;; Anything newer than Cica's coverage had nothing to fall back to and drew
    ;; as a replacement box -- which is how the prompt's purple circle
    ;; (U+1F7E3, Emoji 12.0) was lost.  Check coverage before blaming a font:
    ;;   fc-list ':charset=1F7E3' family    # empty => no font has it
    ;; This installs NotoColorEmoji.ttf, so the glyphs are colour bitmaps.
    ;; It is not what fixes the prompt: starship/starship.toml deliberately
    ;; stays inside the BMP so the prompt also survives clients without this
    ;; font, ConEmu above all.  This is for emoji everywhere else.
    "font-google-noto-emoji"
    "nss-certs"
    "myrepos"
    "moreutils"
    "autojump"
    ;; The tmux- runner verbs in .jobs.zsh and their smoke test need it on
    ;; every machine, not just the Mac (stage 08 found this host without it).
    "tmux"
    ;; Spell-checking backend for Emacs ispell/flyspell (same profile so
    ;; ASPELL_DICT_DIR resolves the dictionary)
    "aspell" "aspell-dict-en"
    ;; SankeyFin dev toolchain (see sankeyfin/scripts/guix-manifest.scm)
    "openjdk" "clojure-tools" "just"
    ;; bat: `h' in .aliases pages shell history through it with bash syntax
    ;; colouring.  Guix and Homebrew install it as `bat', Debian/Ubuntu apt as
    ;; `batcat'; the alias takes whichever is there.
    "bat"
    ;; Yazi's preview and open helpers (yazi itself is not in Guix:
    ;; bin/install-yazi.sh puts the GitHub release in ~/.local/bin).  ffmpeg:
    ;; video thumbnails; 7zip: archive listings (Guix ships `7z', which yazi
    ;; takes when there is no `7zz'); poppler: pdftoppm for PDF pages; chafa:
    ;; the text-art fallback when the terminal shows no images; zoxide: its
    ;; `z' jump; unzip: bin/install-yazi.sh unpacks the release with it.  Images themselves need
    ;; none of these -- yazi decodes them and sends them with the kitty
    ;; graphics protocol (Ghostty, through herdr; tmux needs allow-passthrough).
    ;; Not imagemagick: Guix's is 6.x, with no `magick' for yazi to call.
    "ffmpeg" "7zip" "poppler" "chafa" "zoxide" "unzip"
    ;; uv: the Python package/venv manager the mkvirtualenv-style wrappers in
    ;; .aliases call.  Packaged in Guix proper (rust-apps) with substitutes,
    ;; so no Rust build.  Non-Guix hosts get it from `make setup-uv'.
    "uv"
    ;; node: `make update-codex' installs Codex with npm, and npm's codex
    ;; launcher is a node script that execs the bundled native binary.
    "node"
    ;; For bin/install-claude.sh: curl fetches the Claude Code binary, and
    ;; glibc provides the ld-linux loader its wrapper uses to run the
    ;; unmodified binary (no FHS /lib64 on Guix)
    "curl" "glibc"
    ;; LibreWolf is installed for EVERY session: upstream Firefox with the
    ;; telemetry stripped, packaged in Guix proper, so it never needs nonguix
    ;; substitutes.  Whether branded firefox joins it -- and which of the two
    ;; becomes the default handler -- is decided per session; see
    ;; session-browser above and the browser layer below.  (IceCat is the
    ;; third packaged option and is unusable here: its LibreJS blocks the
    ;; nonfree JavaScript claude.ai is built from.)
    "librewolf"
    ;; xdg-open, which is how Claude Code (and most CLI tools) turn "open
    ;; this URL" into a running browser.  Neither %base-packages upstream nor
    ;; guix home supplies it; without it the OAuth login prints a URL and
    ;; silently opens nothing.  See the browser layer, which also has to name
    ;; a handler for it to find.
    "xdg-utils"
    ;; gpg CLI, matching the gpg-agent the gpg-ssh-agent layer runs
    "gnupg"
    "perl"
    "tree"
    "zig"
    ;; emacs-guix: M-x guix, the Emacs front-end for Guix itself.  Every
    ;; session, because every host this config deploys to runs a local guix
    ;; daemon -- `guix home' needs one -- and .spacemacs.d/init.el warns at
    ;; startup whenever `guix' is on PATH and (require 'guix) fails.  It was
    ;; Wayland-only until 2026-12-07 on the premise that foreign hosts have
    ;; no daemon to drive; the orb-guix container has one, and its Emacs
    ;; printed that warning on every start.  From Guix and NOT from
    ;; MELPA/package.el -- upstream warns a mixed install desyncs the Scheme
    ;; sources from the compiled .go files, and Guix builds this against its
    ;; own guix so the two stay in ABI lockstep (the failure mode of Guix
    ;; bug #59864).
    "emacs-guix"
    ;; wl-copy/wl-paste: the Wayland clipboard CLI.  Needed on foreign
    ;; Wayland distros (e.g. Pop!_OS 24.04) deployed with `make apply-guix-packages`,
    ;; useful on its own for piping between a terminal and GUI apps, and
    ;; required by EWM for clipboard integration.  Harmless on non-Wayland
    ;; or headless hosts.
    "wl-clipboard"))

;; Wayland-session-only packages (make add-pkg PKG=<spec> WAYLAND_ONLY=1).
(define %wayland-packages
  '("espanso-wayland"
    ;; Nonguix desktop application. Foreign hosts do not guarantee Nonguix;
    ;; on macOS, Obsidian runs as a native app outside the Guix container.
    "obsidian"
    ;; Permit explicitly authorized rootless containers to display GUI apps
    ;; through the GNOME session's XWayland server.
    "xhost"
    ;; emacs-pinentry: minibuffer pinentry for GnuPG inside Emacs.
    ;; Resolves the TTY / headless pinentry failure under EWM and Wayland
    ;; when GNOME's Gcr System Prompter is absent.
    "emacs-pinentry"))

;; ===========================================================================
;; The layer system
;;
;; A LAYER is a named feature: the packages, services, files and activation
;; logic for one capability, kept together and toggled as one thing.  The
;; name is Spacemacs's -- its layers (packages.el + config.el + funcs.el
;; bundled under one symbol in dotspacemacs-configuration-layers) are the
;; direct model, and `#:layers' below plays the role of that list.
;;
;; RDE EXISTS, AND I KNOW IT -- see WHY IS THIS NOT JUST RDE? in the file
;; header and README.md's "Why not rde?" for the full answer and the
;; pre-committed switching triggers.  Evaluate rde before adding machinery
;; here; rolling our own first was a considered choice, not ignorance of
;; prior art.
;;
;; Where the names come from, and where this deliberately differs:
;;
;;   layer          Spacemacs.  rde calls the same idea a `feature'.
;;   synopsis       Guix package vocabulary, for the one-line description.
;;   requires       neither system has this, and both hurt for it.  A list
;;                  of session facts (by key) that must be truthy for the
;;                  layer to activate.  In Spacemacs, cross-layer and
;;                  layer-to-environment dependencies are implicit -- load
;;                  order, hooks, configuration-layer/package-usedp -- and
;;                  toggling a layer breaks others silently.  In rde,
;;                  features read a config-wide value registry (get-value)
;;                  and a missing value fails far from its cause.  Here the
;;                  dependency is DECLARED, and because it is checked with
;;                  session-ref, a typo'd fact name is an immediate error,
;;                  not a silently-inactive layer.
;;   ownership      Spacemacs has package ownership by convention (one layer
;;                  "owns" a package; a second configurer wins silently by
;;                  load order).  Here it is ENFORCED: dotfiles-home errors
;;                  at evaluation time if two layers instantiate the same
;;                  service type, naming both layers -- turning Guix's late
;;                  "more than one target service" reconfigure failure (and
;;                  Spacemacs's silent last-wins) into an immediate, located
;;                  error.  Layers share a target the Guix way instead:
;;                  simple-service EXTENSIONS, which compose without limit.
;;
;; The contract for writing a layer:
;;
;;   - `packages' and `services' are each either a plain list or a procedure
;;     of the session; procedures for anything session-dependent.
;;   - A layer may INSTANTIATE a service type only if it owns it outright
;;     (home-zsh belongs to the zsh layer, home-files to the dotfiles layer).
;;     To contribute to someone else's target -- another shepherd daemon,
;;     more home files, extra zshrc lines -- use a simple-service extension.
;;     The ownership check enforces the difference.
;;   - Package-only groups are NOT layers; they are commented groups in
;;     %base-packages.  A layer must bring behavior.
;;
;; Escape hatch, stated so nobody reverse-engineers it: dotfiles-home
;; #:extra-services appends raw Guix services after the layer fold.  Anything
;; a layer cannot express is still just Guix underneath.

(define-record-type <layer>
  (%make-layer name synopsis requires packages services)
  layer?
  (name     layer-name)                 ;symbol
  (synopsis layer-synopsis)             ;one line, package-style
  (requires layer-requires)             ;session fact keys that must be truthy
  (packages layer-packages)             ;session -> list of specs/packages
  (services layer-services))            ;session -> list of services

(define* (layer #:key name synopsis (requires '())
                (packages '()) (services '()))
  "Construct a layer.  PACKAGES and SERVICES accept a plain list (for the
static case) or a procedure of the session; both are normalized to
procedures."
  (define (->thunk v) (if (procedure? v) v (lambda (_session) v)))
  (unless (symbol? name) (error "layer: #:name must be a symbol" name))
  (%make-layer name (or synopsis "") requires
               (->thunk packages) (->thunk services)))

(define (layer-active? l session)
  "A layer is active when every fact it requires is truthy in SESSION.
session-ref errors on an unknown key, so a typo in #:requires fails the
build instead of quietly deactivating the layer."
  (every (lambda (key) (session-ref session key)) (layer-requires l)))

(define (assert-service-ownership contributions)
  "CONTRIBUTIONS is a list of (layer-name . services).  Error if two layers
instantiate the same service TYPE -- the home-shepherd double-instantiation
class of failure, caught here with both layers named instead of at
reconfigure time with neither.  simple-service creates a fresh type per
call, so extensions never collide; only genuine double ownership does."
  (fold (lambda (contribution seen)
          (let ((owner (car contribution)))
            (fold (lambda (svc seen)
                    (let* ((type (service-kind svc))
                           (prev (assq type seen)))
                      (when prev
                        (error (format #f "layer service collision: layers '~a' and '~a' both instantiate service type '~a'; one must own it and the other extend it via simple-service"
                                       (cdr prev) owner
                                       (service-type-name type))))
                      (cons (cons type owner) seen)))
                  seen
                  (cdr contribution))))
        '()
        contributions)
  #t)

;; ---------------------------------------------------------------------------
;; The layers

;; power: keep long-running work alive whenever the managed GNOME laptop is
;; plugged in.  elogind handles the AC lid switch at the system layer; GNOME's
;; own idle policy lives in dconf and must be set in the user's live session.
;; Battery policy and the explicit Suspend action are deliberately untouched.
(define %power-layer
  (layer
   #:name 'power
   #:synopsis "disable automatic suspend on AC power"
   #:requires '(has-gsettings? never-suspend-on-ac?)                 ;[session]
   #:services
   (lambda (session)
     (list
      (simple-service 'power-policy-activation home-activation-service-type
                      #~(begin
                          (use-modules (ice-9 format))
                          (let ((schema "org.gnome.settings-daemon.plugins.power")) ;[session]
                            (unless (zero? (system* (string-append #$glib:bin "/bin/gsettings") ;[session]
                                                    "set" schema
                                                    "sleep-inactive-ac-type"
                                                    "nothing"))
                              (error "failed to disable GNOME AC suspend")) ;[session]
                            (unless (zero? (system* (string-append #$glib:bin "/bin/gsettings") ;[session]
                                                    "set" schema
                                                    "sleep-inactive-ac-timeout"
                                                    "0"))
                              (error "failed to clear GNOME AC suspend timeout")) ;[session]
                            (format #t "power: automatic suspend on AC disabled; battery policy unchanged~%"))))))))

;; GNOME-based desktops, including Pop!_OS 22.04: apply the preference
;; for both mice and touchpads, and read it back to detect dconf failures.
(define %natural-scrolling-layer
  (layer
   #:name 'natural-scrolling
   #:synopsis "enable natural scrolling for mouse and touchpad"
   #:requires '(has-gsettings?)                                      ;[session]
   #:services
   (lambda (session)
     (list
      (simple-service
       'natural-scrolling-activation home-activation-service-type
       #~(begin
           (use-modules (ice-9 format) (ice-9 popen) (ice-9 rdelim))
           (let ((gsettings (string-append #$glib:bin "/bin/gsettings"))) ;[session]
             (for-each
              (lambda (schema)
                (system* gsettings "set" schema "natural-scroll" "true") ;[session]
                (let* ((port (open-input-pipe
                              (string-append gsettings " get " schema ;[session]
                                             " natural-scroll")))
                       (got (read-line port)))
                  (close-pipe port)
                  (if (equal? got "true")
                      (format #t "natural-scrolling: enabled for ~a~%" schema)
                      (format #t "natural-scrolling: could not enable for ~a; run in your desktop session:~%  gsettings set ~a natural-scroll true~%" schema schema))))
              '("org.gnome.desktop.peripherals.mouse"                 ;[session]
                "org.gnome.desktop.peripherals.touchpad")))))))))    ;[session]

;; console-font: GNOME Console (kgx) has no per-profile font setting; it
;; renders in the system monospace font, so that key is what puts
;; CaskaydiaCove (the ligature-keeping cut -- CaskaydiaMono is the same face
;; with ligatures removed) in the terminal.  The font files come from
;; font-caskaydia-cove-nerd in %dotfiles-layer; this layer only selects them.
;; dconf state lives in the user session, not in any file guix home can
;; write, hence gsettings at activation, as in %power-layer.
;;
;; Verified by reading the key back, not by exit status: `gsettings set'
;; exits 0 even when it cannot reach dconf -- measured 2026-09-28, it prints
;; a dconf-WARNING to stderr and returns success -- so the exit code proves
;; nothing.  And unlike %power-layer this never errors: a font is not worth
;; aborting a reconfigure over, so the failure announces itself and moves on.
(define %console-font-layer
  (layer
   #:name 'console-font
   #:synopsis "select CaskaydiaCove Nerd Font as the system monospace font"
   #:requires '(has-gsettings?)                                      ;[session]
   #:services
   (lambda (session)
     (list
      (simple-service
       'console-font-activation home-activation-service-type
       #~(begin
           (use-modules (ice-9 format) (ice-9 popen) (ice-9 rdelim))
           (let ((gsettings (string-append #$glib:bin "/bin/gsettings")) ;[session]
                 (want "'CaskaydiaCove Nerd Font 12'"))
             (system* gsettings "set" "org.gnome.desktop.interface" ;[session]
                      "monospace-font-name" "CaskaydiaCove Nerd Font 12")
             (let* ((port (open-input-pipe
                           (string-append
                            gsettings                               ;[session]
                            " get org.gnome.desktop.interface monospace-font-name"))) ;[session]
                    (got (read-line port)))
               (close-pipe port)
               (if (and (string? got) (string=? got want))
                   (format #t "console-font: monospace-font-name is ~a~%" want)
                   (format #t "console-font: could not set monospace-font-name (no session bus?); run by hand:~%  gsettings set org.gnome.desktop.interface monospace-font-name ~s~%" "CaskaydiaCove Nerd Font 12"))))))))))

;; dotfiles: baseline packages and the core dotfile symlinks.  Owns the
;; home-files instance; other layers extend it via simple-service.
(define %dotfiles-layer
  (layer
   #:name 'dotfiles
   #:synopsis "baseline packages and dotfile symlinks"
   #:packages
   (lambda (session)
     (append %base-packages
             (if (session-ref session 'wayland?) %wayland-packages '())
             ;; Package OBJECTS (defined above), not specs -- the fold
             ;; resolves both.
             (list github-cli glow freeplane babashka
                   font-caskaydia-cove-nerd
                   ;; Zone files for TZDIR below.
                   (specification->package "tzdata"))))
   #:services
   (lambda (session)
     (list
      (simple-service 'dotfiles-environment-variables
                      home-environment-variables-service-type
                      (append
                       '(("PATH" . "$HOME/.local/bin:$HOME/.juliaup/bin:$HOME/bin:$PATH")
                        ;; Role-named; see the HOMEBASE block in the Makefile.
                        ;; HOMEBASE is the MACHINE (ssh target, uptime,
                        ;; fallback); HOMEBASE_GUIX is where guix work
                        ;; happens.  They differ today only because minius
                        ;; is a Mac and needs a container for guix; when the
                        ;; home base runs guix natively, delete the
                        ;; HOMEBASE_GUIX line and the Makefile falls back to
                        ;; HOMEBASE.
                        ("HOMEBASE" . "minius")
                        ("HOMEBASE_GUIX" . "orb-guix")
                        ("TZ" . "America/New_York")
                        ;; Guix's glibc has no built-in zoneinfo path, so
                        ;; without TZDIR every Guix program (tmux, whose
                        ;; status-right clock is the one Herdr panes show,
                        ;; and coreutils' date) prints UTC with the bogus
                        ;; zone name "America".  Debian's /usr/bin/date
                        ;; looked right only because it uses Debian's glibc
                        ;; and /usr/share/zoneinfo (problem stack ps-t3by).
                        ("TZDIR" . "$HOME/.guix-home/profile/share/zoneinfo")
                        ;; Cap JVM heap for background test runners and builds
                        ("_JAVA_OPTIONS" . "-Xmx1200m"))
                       ;; The make target that redeploys THIS session, so a
                       ;; shell can name it without keeping its own table.
                       ;; .zshrc.starship's chpwd hint used to hardcode a
                       ;; hostname -> target map beside session-apply-command's:
                       ;; correct only while each host stays on the session it
                       ;; had when the map was written, and silently wrong
                       ;; after -- on geeeks it would still say
                       ;; apply-guix-desktop-gnome once EWM was deployed,
                       ;; telling you to clobber the desktop you adopted.
                       ;; Unset on hosts with no guix home (framepop, minius,
                       ;; Termux), where the hint falls back to its own table.
                       (list (cons "DOTFILES_APPLY_COMMAND"
                                   (session-apply-command session)))
                       ;; ps-q0um (durant, 2026-11-28): geeeks and framepop are
                       ;; two OSes on one Framework that never run at once, so
                       ;; they share ONE Radicle home (one key, one node ID, one
                       ;; storage) on the shared /data partition.  Set only where
                       ;; that directory exists at reconfigure time, so no other
                       ;; machine (minius, popowl, barnowl, containers) is touched.
                       (if (file-exists? "/data/durant/.radicle")
                           '(("RAD_HOME" . "/data/durant/.radicle"))
                           '())))
      (simple-service 'local-bin-activation home-activation-service-type
                      #~(begin
                          (let* ((home (getenv "HOME"))
                                 (local (string-append home "/.local"))
                                 (local-bin (string-append local "/bin")))
                            (unless (file-exists? local) (mkdir local))
                            (unless (file-exists? local-bin) (mkdir local-bin)))))
      (simple-service 'bitbucket-ssh-activation home-activation-service-type
                      #~(unless
                         (zero?
                          (system* #$(file-append (specification->package "coreutils") "/bin/env")
                                   (string-append
                                    "PATH=" #$(file-append (specification->package "coreutils") "/bin")
                                    ":" #$(file-append (specification->package "grep") "/bin")
                                    ":" #$(file-append (specification->package "diffutils") "/bin")
                                    ":" #$(file-append (specification->package "gawk") "/bin"))
                                   #$(file-append (specification->package "bash") "/bin/sh")
                                   #$(local-file "../bin/setup-bitbucket-ssh")))
                         (error "Bitbucket SSH activation failed")))
      (simple-service 'ssh-identities-activation home-activation-service-type
                      #~(unless
                         (zero?
                          (system* #$(file-append (specification->package "coreutils") "/bin/env")
                                   (string-append "PATH=" #$(file-append (specification->package "coreutils") "/bin")
                                                  ":" #$(file-append (specification->package "gawk") "/bin")
                                                  ":" #$(file-append (specification->package "diffutils") "/bin"))
                                   #$(file-append (specification->package "bash") "/bin/sh")
                                   #$(local-file "../bin/setup-ssh-identities")))
                         (error "SSH identities activation failed")))
      ;; Codex rewrites ~/.codex/config.toml itself, so the repo merges in
      ;; only the keys it owns (daemon_auto_start = false; see the header of
      ;; bin/codex-defaults).  PATH is passed through env so the script's
      ;; awk/cmp/mktemp come from the store, without leaking into the
      ;; activations that run after this one.
      (simple-service 'codex-defaults-activation home-activation-service-type
                      #~(system* #$(file-append (specification->package "coreutils")
                                                "/bin/env")
                                 (string-append
                                  "PATH="
                                  #$(file-append (specification->package "coreutils") "/bin")
                                  ":" #$(file-append (specification->package "diffutils") "/bin")
                                  ":" #$(file-append (specification->package "gawk") "/bin"))
                                 #$(file-append bash "/bin/bash")
                                 #$(local-file "../bin/codex-defaults")))
      ;; Link repo-managed Codex skills without replacing local directories.
      (simple-service 'codex-skills-activation home-activation-service-type
                      #~(system* #$(file-append bash "/bin/bash")
                                 (string-append (getenv "HOME") "/dot_files/bin/setup-codex-skills")))
      ;; Worktree-cleanup grants (git branch -D, git worktree remove/prune).
      ;; Claude Code and the Cursor CLI rewrite their JSON configs, and Codex
      ;; owns the rest of rules/, so this merges rather than linking.  See
      ;; bin/agent-permissions.
      (simple-service 'agent-permissions-activation home-activation-service-type
                      #~(unless
                         (zero?
                          (system* #$(file-append (specification->package "python")
                                                  "/bin/python3")
                                   #$(local-file "../bin/agent-permissions")))
                         (error "agent-permissions activation failed")))
      (service home-files-service-type
               (list `(".aliases" ,(local-file "../.aliases" "aliases"))
                     ;; Global Codex instructions.  Codex does not write this file.
                     `(".codex/AGENTS.md" ,(local-file "../codex/AGENTS.md" "codex-agents.md"))
                     `(".tmux.conf" ,(local-file "../.tmux.conf" "tmux.conf"))
                     ;; Bazel limits: server heap, idle timeout, half the
                     ;; CPUs/RAM for local actions.  An unbounded build
                     ;; once exhausted orb-guix's memory; see bazel/bazelrc.
                     `(".bazelrc" ,(local-file "../bazel/bazelrc" "bazelrc"))
                     `(".config/herdr/config.toml"
                       ,(local-file "../herdr/config.toml" "herdr-config.toml"))
                     ;; Ghostty: Linux gets it from here, macOS from
                     ;; setup-non-guix-links.  setup-ghostty installs the
                     ;; program (apt or snap) on a Linux desktop.
                     `(".config/ghostty/config"
                       ,(local-file "../ghostty/config" "ghostty-config"))
                     `(".config/yazi/keymap.toml"
                       ,(local-file "../yazi/keymap.toml" "yazi-keymap.toml"))
                     ;; mg's startup file: backup-to-home-directory, so mg's
                     ;; foo~ backups land in ~/.mg.d rather than beside the
                     ;; file.  Emacs needs no counterpart -- .spacemacs.d sets
                     ;; backup-directory-alist itself.
                     `(".mg" ,(local-file "../.mg" "mg"))
                     `(".config/direnv/direnvrc" ,(local-file "../direnv/direnvrc" "direnvrc"))
                     ;; Overrides Starship's emoji symbols, which ConEmu
                     ;; can't draw -- see the header of starship.toml.
                     `(".config/starship.toml" ,(local-file "../starship/starship.toml" "starship.toml"))
                     ;; Git identity (name/email) comes up declaratively with
                     ;; the system.  Deployed as a read-only store symlink, so
                     ;; `git config --global' would silently replace the
                     ;; symlink with a detached regular file -- edit
                     ;; dot_files/.gitconfig and re-apply instead.
                     `(".gitconfig" ,(local-file "../.gitconfig" "gitconfig"))
                     ;; myrepos: `mr status/update/push' over every repo
                     ;; listed in ~/.mrconfig.  Same read-only caveat as
                     ;; .gitconfig: `mr register' cannot append to a store
                     ;; symlink, so host-only repos go to ~/.mrconfig.local
                     ;; through `mr-register' in .aliases (docs/MYREPOS.md).
                     `(".mrconfig" ,(local-file "../.mrconfig" "mrconfig"))
                     `(".wayland.zshenv" ,(local-file "../.wayland.zshenv" "wayland.zshenv"))
                     `("bin" ,(local-file "../bin" "dotfiles-bin" #:recursive? #t))
                     `(".ipython/profile_default/startup/money_value.py"
                       ,(local-file "../.ipython/profile_default/startup/money_value.py"))
                     `(".ipython/profile_default/startup/pretty_rich.py"
                       ,(local-file "../.ipython/profile_default/startup/pretty_rich.py"))))))))

;; zsh: owns the home-zsh instance.  Other layers append zshrc fragments by
;; extending home-zsh-service-type -- see the espanso... no: see the browser
;; layer's $BROWSER fragment and the ordering note inside it.
(define %zsh-layer
  (layer
   #:name 'zsh
   #:synopsis "zsh + starship prompt + editor aliases"
   #:services
   (lambda (session)
     (list
      (service home-zsh-service-type
        (home-zsh-configuration
         (zshrc
          (list
           (plain-file "zsh-extra-config"
                       (string-append
                        "export EDITOR='emacsclient -c -a \"\"'\n"
                        "export VISUAL=\"$EDITOR\"\n"
                        "export SPACEMACSDIR=\"$HOME/.spacemacs.d\"\n"
                        "eval \"$(starship init zsh)\"\n"
                        ;; direnv: per-directory guix environments.  Hooked
                        ;; AFTER starship because both wrap precmd, and direnv
                        ;; must run last to export into the prompt it is about
                        ;; to draw.  See direnv/direnvrc.
                        "eval \"$(direnv hook zsh)\"\n"
                        "alias e='emacsclient -c -a \"\"'\n"
                        "alias ec='emacsclient -t -a \"\"'\n"
                        ;; Guix's ls is GNU coreutils, so --color needs no
                        ;; probe here.  ~/.aliases, sourced below, redefines
                        ;; ll with the cross-platform probe and wins; this
                        ;; stays as the base for a shell without ~/.aliases.
                        "alias ll=\"ls -lah --color=always\"\n"
                        "[[ -f ~/.aliases ]] && source ~/.aliases\n"))
           (local-file "../.zshrc.starship" "zshrc.starship")
           (local-file "../.shared.zshrc" "shared.zshrc")
           ;; (local-file "../.work.zshrc" "work.zshrc") ;; Uncomment if needed
           ))
         ;; NOTE: .linux.zshenv ends with `return 0' when $SSH_CLIENT is set to
         ;; short-circuit upstream Guix's hardcoded trailing
         ;; `[ -n "$SSH_CLIENT" ] && source /etc/profile' (zsh-file-zshenv in
         ;; gnu/home/services/shells.scm).  Keep .linux.zshenv last here and do
         ;; not add home-zsh-configuration `environment-variables' or zshenv
         ;; extensions that must run over SSH.
         (zshenv
          (list
           (local-file "../.shared.zshenv" "shared.zshenv")
           (local-file "../.linux.zshenv" "linux.zshenv")
           ;; (local-file "../.mac.zshenv" "mac.zshenv") ;; Uncomment if needed
           ))
         (zprofile
          (list
           (local-file "../.zprofile" "zprofile")))))))))

;; gpg-ssh-agent: gpg-agent doubling as the SSH agent (ssh-support? #t):
;; every login shell gets SSH_AUTH_SOCK pointed at gpg-agent's socket, so one
;; unlock per cache-TTL covers git push from any terminal -- including Claude
;; Code sessions, which otherwise have no agent at all.  `ssh-add
;; ~/.ssh/id_ed25519_ds' imports the key into ~/.gnupg/sshcontrol: a one-time
;; step per machine, NOT per reconfigure -- ~/.gnupg is not managed by Guix,
;; so the key survives every reconfigure and reboot.  Later reboots only
;; re-unlock it, once per cache-TTL.
(define %gpg-ssh-agent-layer
  (layer
   #:name 'gpg-ssh-agent
   #:synopsis "gpg-agent as the one agent for gpg AND ssh"
   #:requires '(local-gpg-agent?)
   #:services
   (lambda (session)
     (list
      (service home-gpg-agent-service-type
        (home-gpg-agent-configuration
         ;; The gnome3 pinentry rather than plain `pinentry' (a symlink to
         ;; pinentry-gtk-2): shepherd starts gpg-agent before the graphical
         ;; session exists, so the agent's environment has no DISPLAY,
         ;; WAYLAND_DISPLAY or XAUTHORITY -- and the ssh-agent protocol,
         ;; unlike gpg's assuan channel, carries no display info to fall back
         ;; on.  gtk-2 therefore cannot open a window for ssh requests and
         ;; dies with "Inappropriate ioctl for device", which ssh-add reports
         ;; as the useless "agent refused operation".  The gnome3 flavour
         ;; reaches the desktop over D-Bus (DBUS_SESSION_BUS_ADDRESS *is* in
         ;; the agent's environment) and falls back to curses on a bare TTY.
         ;; WHICH pinentry is a session fact; both name entries exist because
         ;; Guix's package and binary names do not always agree.  WSL is the
         ;; exception to all of the above -- no gcr prompter, but one fixed
         ;; display -- and session-pinentry is where that is handled.
         (pinentry-program (session-pinentry session))
         (ssh-support? #t)
         (default-cache-ttl 57600)
         (max-cache-ttl 86400)
         (default-cache-ttl-ssh 57600)
         (max-cache-ttl-ssh 86400)
         ;; Let unlock prompts land in Emacs (M-x pinentry-start) instead of a
         ;; GTK popup when a request originates from an Emacs subprocess.
         (extra-content "allow-emacs-pinentry\nallow-loopback-pinentry\n")))))))

;; emacs: the session-flavored emacs package, the daemon, the Spacemacs
;; checkout, and the GTK keybindings activation.
(define %emacs-layer
  (layer
   #:name 'emacs
   #:synopsis "emacs daemon + Spacemacs + system-wide Emacs keys"
   #:packages
   (lambda (session) (list (session-emacs-package session)))
   #:services
   (lambda (session)
     (list
      ;; The daemon, as an EXTENSION of the shepherd instance dotfiles-home
      ;; provides -- see the ownership rules in the layer-system notes.
      (simple-service 'emacs-daemon home-shepherd-service-type
                      (list
                       (shepherd-service
                        (provision '(emacs))
                        (documentation "Emacs user daemon.")
                        (start #~(make-forkexec-constructor
                                  (list #$(file-append
                                           (specification->package
                                            (session-emacs-package session))
                                           "/bin/emacs")
                                        "--fg-daemon")))
                        (stop #~(make-kill-destructor))
                        (auto-start? #t))))

      ;; System-wide Emacs keybindings (activation)
      ;;
      ;; Gated on the session having gsettings; the skip announces itself
      ;; instead of failing quietly.  GTK apps get their Emacs keys from
      ;; gtk-key-theme; Emacs and readline implement them natively and never
      ;; needed it.
      (simple-service 'emacs-keybindings-activation home-activation-service-type
                      #~(begin
                          (use-modules (ice-9 format))
                          (if #$(session-ref session 'has-gsettings?)     ;[session]
                              ;; Set GTK key theme to Emacs
                              (system* (string-append #$glib:bin "/bin/gsettings") ;[session]
                                       "set"
                                       "org.gnome.desktop.interface"      ;[session]
                                       "gtk-key-theme" "Emacs")
                              (format #t "session: no gsettings here; GTK key theme not set~%")) ;[session]

                          ;; keyd controls a host's input devices. A foreign
                          ;; OrbStack container cannot do that, so do not emit
                          ;; a sudo/setup prompt there.
                          (unless (or (memq '#$(session-ref session 'name) '(foreign container))
                                      (file-exists? "/etc/keyd/default.conf"))
                            (format #t "--- KEYD SETUP REQUIRED ---~%")
                            (format #t "To enable system-wide Emacs keys, run:~%")
                            (format #t "  sudo make setup-keyd~%~%"))))

      ;; Ensure Spacemacs and config are present
      (simple-service 'spacemacs-activation home-activation-service-type
                      #~(begin
                          (let* ((emacs-d (string-append (getenv "HOME") "/.emacs.d"))
                                 (spacemacs-d (string-append (getenv "HOME") "/.spacemacs.d"))
                                 (git (string-append #$(specification->package "git") "/bin/git"))
                                 (certs (string-append #$(specification->package "nss-certs")
                                                       "/etc/ssl/certs/ca-certificates.crt")))
                            ;; Clone Spacemacs (upstream)
                            (unless (file-exists? (string-append emacs-d "/.git"))
                              (format #t "Cloning Spacemacs to ~a...~%" emacs-d)
                              (system* git "-c" (string-append "http.sslCAInfo=" certs)
                                       "clone" "-b" "develop"
                                       "https://github.com/syl20bnr/spacemacs" emacs-d))
                            ;; Clone User Config.  Test for .git, not the
                            ;; directory: the claude-code-ide clone below (or
                            ;; `make emacs-env') can create ~/.spacemacs.d
                            ;; first, and a bare existence test then skipped
                            ;; this clone forever, leaving Spacemacs to write
                            ;; a default ~/.spacemacs (seen on popowl).  When
                            ;; the directory exists without .git, clone with
                            ;; --no-checkout beside it and move .git in, so
                            ;; local/ and .spacemacs.env (gitignored) stay.
                            (unless (file-exists? (string-append spacemacs-d "/.git"))
                              (format #t "Cloning local Spacemacs config to ~a...~%" spacemacs-d)
                              (if (file-exists? spacemacs-d)
                                  (let ((tmp (string-append spacemacs-d ".clone-tmp")))
                                    (when (zero? (system* git "-c" (string-append "http.sslCAInfo=" certs)
                                                          "clone" "--no-checkout"
                                                          "https://github.com/durantschoon/.spacemacs.d"
                                                          tmp))
                                      (rename-file (string-append tmp "/.git")
                                                   (string-append spacemacs-d "/.git"))
                                      (rmdir tmp)
                                      (system* git "-C" spacemacs-d "checkout" "-f" "HEAD" "--" ".")
                                      (system* git "-C" spacemacs-d "reset" "-q")))
                                  (system* git "-c" (string-append "http.sslCAInfo=" certs)
                                           "clone" "https://github.com/durantschoon/.spacemacs.d"
                                           spacemacs-d)))
                            ;; A ~/.spacemacs wins over $SPACEMACSDIR/init.el.
                            (when (file-exists? (string-append (getenv "HOME") "/.spacemacs"))
                              (format #t "WARNING: ~~/.spacemacs shadows ~a/init.el; move it aside.~%"
                                      spacemacs-d))
                            ;; Vendored GitHub-only packages: local/ is
                            ;; gitignored in .spacemacs.d (Spacemacs would prune
                            ;; them from elpa, and in-config install recurses --
                            ;; see clean-install.sh, which this mirrors), so the
                            ;; config clone above never brings them along.
                            ;; init.el points at these paths with a string
                            ;; :location, and Emacs fails at startup without
                            ;; them.  git clone creates the leading local/
                            ;; directory itself.
                            (let ((claude-ide (string-append spacemacs-d "/local/claude-code-ide")))
                              (unless (file-exists? (string-append claude-ide "/.git"))
                                (format #t "Cloning claude-code-ide to ~a...~%" claude-ide)
                                (system* git "-c" (string-append "http.sslCAInfo=" certs)
                                         "clone"
                                         "https://github.com/manzaltu/claude-code-ide.el"
                                         claude-ide))))))))))

;; browser: firefox where the host daemon can substitute it, the xdg default
;; handler, and $BROWSER -- all derived from the SAME session-browser /
;; session-browser-candidates pair, which is the point of having the functions.
(define %browser-layer
  (layer
   #:name 'browser
   #:synopsis "session browser: xdg handler + $BROWSER, firefox where substitutable"
   #:packages
   (lambda (session)
     ;; librewolf and xdg-utils are in %base-packages (every session);
     ;; branded firefox only where nonguix substitutes exist.
     (if (session-ref session 'nonguix-substitutes?) '("firefox") '()))
   #:services
   (lambda (session)
     (let* ((browser (session-browser session))
            (candidates (session-browser-candidates session))
            (desktop-files (map (lambda (name) (string-append name ".desktop"))
                                candidates))
            (apply-cmd (session-apply-command session)))
       (list
        ;; Register the session's browser as the https:/http: handler.
        ;;
        ;; Installing a browser is not enough for `claude' (or any tool that
        ;; shells out to xdg-open) to launch one.  On a fresh install there is
        ;; no default for x-scheme-handler/https, so xdg-open exits non-zero
        ;; and the caller has nothing to report -- the login flow just prints
        ;; its URL and appears to hang.  xdg-settings writes
        ;; ~/.config/mimeapps.list, a real writable file, so this does not
        ;; fight the store-symlink rules elsewhere.
        ;;
        ;; Best-effort on purpose: on a first-ever reconfigure the profile may
        ;; not be on XDG_DATA_DIRS yet, so the .desktop file is unfindable and
        ;; this is a no-op.  Re-running the apply command settles it; the
        ;; $BROWSER fragment below covers the gap.
        ;;
        ;; The handler is the first of session-browser-candidates whose
        ;; .desktop file is actually installed, so a host Firefox (Pop!_OS's
        ;; apt package) wins over librewolf.  The search is done here because
        ;; xdg-settings cannot do it: its generic backend writes whatever name
        ;; it is given into mimeapps.list and reports success, installed or not.
        (simple-service 'default-browser-activation home-activation-service-type
                        #~(let* ((data-dirs (string-append
                                             (getenv "HOME") "/.guix-home/profile/share:"
                                             (or (getenv "XDG_DATA_DIRS")
                                                 "/usr/local/share:/usr/share")))
                                 (search-dirs (cons (string-append (getenv "HOME") "/.local/share")
                                                    (string-split data-dirs #\:)))
                                 (installed? (lambda (desktop-file)
                                               (let loop ((dirs search-dirs))
                                                 (and (pair? dirs)
                                                      (or (file-exists? (string-append
                                                                         (car dirs) "/applications/"
                                                                         desktop-file))
                                                          (loop (cdr dirs)))))))
                                 (chosen (let loop ((files '#$desktop-files))
                                           (cond ((null? files) #$(string-append browser ".desktop"))
                                                 ((installed? (car files)) (car files))
                                                 (else (loop (cdr files)))))))
                            (setenv "XDG_DATA_DIRS" data-dirs)
                            (unless (zero? (system* #$(file-append
                                                       (specification->package "xdg-utils")
                                                       "/bin/xdg-settings")
                                                    "set" "default-web-browser"
                                                    chosen))
                              (display #$(string-append
                                          "browser: could not set the default handler yet; re-run `"
                                          apply-cmd "`\n")))))

        ;; $BROWSER, as a zshrc FRAGMENT extending the zsh layer's instance --
        ;; the second route to a browser, for tools that consult $BROWSER
        ;; before falling back to xdg-open.  Belt and braces with the handler
        ;; above; both walk the same session-browser-candidates list, so they
        ;; agree on any host where the candidate's binary and .desktop file
        ;; come together (a package that installs one installs the other).
        ;; A $BROWSER already set (WSL's wslview, from .linux.zshenv) wins.  Extensions append AFTER the zsh layer's base zshrc,
        ;; which is fine here: a bare export has no ordering constraints
        ;; (unlike the starship/direnv pair, which is why THOSE stay together
        ;; in the base fragment).
        (simple-service 'browser-env home-zsh-service-type
                        (home-zsh-extension
                         (zshrc (list (plain-file
                                       "zshrc-browser"
                                       (string-append
                                        "if [[ -z $BROWSER ]]; then\n"
                                        "  for candidate_browser in " (string-join candidates " ") "; do\n"
                                        "    if (( $+commands[$candidate_browser] )); then\n"
                                        "      export BROWSER=$candidate_browser\n"
                                        "      break\n"
                                        "    fi\n"
                                        "  done\n"
                                        "  unset candidate_browser\n"
                                        "  export BROWSER=\"${BROWSER:-" browser "}\"\n"
                                        "fi\n")))))))))))

;; espanso: the text expander, Wayland only -- it reads evdev and injects
;; through the virtual-keyboard protocol, both meaningless without a
;; compositor.  #:requires replaces the wayland? conditionals that used to be
;; scattered through the monolithic dotfiles-home: on the foreign session the
;; whole layer is inactive, and the note printed at build time says so.
(define %espanso-layer
  (layer
   #:name 'espanso
   #:synopsis "espanso text expander: daemon + generated config"
   #:requires '(wayland?)
   ;; The espanso-wayland package itself rides in %wayland-packages (the
   ;; WAYLAND_ONLY add-pkg anchor) rather than here; this layer brings the
   ;; behavior.
   #:services
   (lambda (session)
     ;; espanso's config, with the injection backend DERIVED rather than
     ;; written.  The fact consulted is `wlr-data-control?' -- see its entry
     ;; in the session-record documentation for the silent wrong-paste
     ;; failure this prevents.  Generated as base-file-plus-appended-key so
     ;; espanso/config/default.yml stays the plain YAML espanso's docs
     ;; describe, editable without touching Scheme.
     (define espanso-default-yml
       (computed-file
        "espanso-default.yml"
        #~(begin
            (use-modules (ice-9 textual-ports))
            (call-with-output-file #$output
              (lambda (out)
                (put-string out (call-with-input-file
                                    #$(local-file "../espanso/config/default.yml"
                                                  "espanso-default-base.yml")
                                  get-string-all))
                (put-string out #$(string-append
                                   "\n# --- appended by home/common.scm from the session record"
                                   " -- do not edit here ---\n"
                                   "backend: "
                                   (if (session-ref session 'wlr-data-control?) ;[session]
                                       "Auto" "Inject")
                                   "\n")))))))
     (list
      ;; Config files, extending the dotfiles layer's home-files instance.
      (simple-service 'espanso-config home-files-service-type
                      (append
                       (list
                        `(".config/espanso/config/default.yml" ,espanso-default-yml)
                        `(".config/espanso/match/base.yml"
                          ,(local-file "../espanso/match/base.yml" "espanso-base.yml")))
                       ;; private.yml from the espanso/private submodule, only
                       ;; when initialized.  This probe is CWD-DEPENDENT (a
                       ;; bare relative path, not a local-file) -- the
                       ;; Makefile's repo-root warning is what makes that
                       ;; safe, as documented in the header.
                       (if (file-exists? "espanso/private/private.yml")
                           (list `(".config/espanso/match/private.yml"
                                   ,(local-file "../espanso/private/private.yml"
                                                "espanso-private.yml")))
                           '())))

      ;; Say so at apply time when this account is not in the `input' group,
      ;; rather than leaving the panic in daemon.log as the first sign.  Guix
      ;; System grants it in system/geeeks.scm; on a foreign distro (COSMIC on
      ;; Pop!_OS) the distro owns /etc/group, so this only prints the command.
      ;; Reads the group database, not getgroups(): a usermod already done
      ;; but not yet effective gets the "log out and back in" line instead.
      (simple-service 'espanso-input-group-note home-activation-service-type
                      #~(let* ((user (passwd:name (getpwuid (getuid))))
                               (gr (false-if-exception (getgrnam "input"))))
                          (when gr
                            (cond
                             ((not (member user (group:mem gr)))
                              (format #t "espanso: ~a is not in the input group, so the daemon cannot read keystrokes.~%  Run: sudo usermod -aG input ~a   (then log out and back in)~%"
                                      user user))
                             ((not (memv (group:gid gr) (vector->list (getgroups))))
                              (format #t "espanso: ~a is in the input group, but not in this login yet; log out and back in.~%"
                                      user))))))

      ;; The daemon, extending the shepherd instance.
      ;;
      ;; `espanso daemon' rather than `espanso start': start is a launcher
      ;; that hands off to a system service manager and exits, which on Guix
      ;; fails outright with "unable to start service: systemd not found" --
      ;; espanso only knows systemd, and its suggested `--unmanaged'
      ;; workaround means nothing supervises it and you restart it by hand
      ;; every login.  `espanso daemon' is documented as "start the daemon
      ;; without spawning a new process", exactly the foreground process a
      ;; supervisor wants.  Shepherd IS the service manager espanso could not
      ;; find.
      ;;
      ;; Requires membership in the `input' group, granted in
      ;; system/geeeks.scm and effective only at the NEXT LOGIN.  Without it
      ;; the worker panics at startup with "Unable to open EVDEV devices" --
      ;; espanso reads /dev/input/event* directly on Wayland, there being no
      ;; X11-style global grab.
      (simple-service 'espanso-daemon home-shepherd-service-type
                      (list
                       (shepherd-service
                        (provision '(espanso))
                        (documentation "espanso text expander daemon.")
                        (start
                         #~(make-forkexec-constructor
                            (list #$(file-append
                                     (specification->package "espanso-wayland")
                                     "/bin/espanso")
                                  "daemon")
                            #:log-file (string-append (getenv "HOME")
                                                      "/.cache/espanso/daemon.log")
                            ;; #:environment-variables REPLACES the
                            ;; environment, so everything espanso needs has to
                            ;; be rebuilt here.
                            ;;
                            ;; WAYLAND_DISPLAY is the one that actually bites.
                            ;; This user's shepherd has XDG_RUNTIME_DIR,
                            ;; XDG_SESSION_TYPE and DBUS_SESSION_BUS_ADDRESS
                            ;; but NOT WAYLAND_DISPLAY -- verified by reading
                            ;; /proc/<shepherd>/environ -- and espanso needs a
                            ;; Wayland connection to INJECT text (the
                            ;; virtual-keyboard protocol), even though it
                            ;; DETECTS through evdev without one.  So it would
                            ;; sit there recognising triggers and typing
                            ;; nothing.  Inherit it when present, else fall
                            ;; back to the socket name the session records.
                            ;;
                            ;; XDG_DATA_DIRS and GDK_PIXBUF_MODULE_FILE are
                            ;; for espanso's GTK tray icon, which crashed the
                            ;; tray process on every start without them
                            ;; ("Failed to load .../image-missing.png" --
                            ;; /org/gtk/libgtk/... is a GResource compiled
                            ;; INTO libgtk, so that error is never a missing
                            ;; icon package: image-missing IS the fallback,
                            ;; already the second failure.  Both were
                            ;; casualties of this list replacing the
                            ;; environment).  Only the tray died, never
                            ;; expansion -- a regression here is cosmetic, not
                            ;; a reason to stop espanso.
                            #:environment-variables
                            (let* ((home (getenv "HOME"))
                                   (runtime (or (getenv "XDG_RUNTIME_DIR")
                                                (string-append "/run/user/"
                                                               (number->string (getuid)))))
                                   (dbus (getenv "DBUS_SESSION_BUS_ADDRESS"))
                                   (data-dirs (getenv "XDG_DATA_DIRS"))
                                   ;; 2.10.0 is gdk-pixbuf's module ABI
                                   ;; directory, not its package version -- it
                                   ;; has not moved in years.  Probed rather
                                   ;; than assumed, so a miss degrades to the
                                   ;; old cosmetic breakage instead of a bad
                                   ;; env.
                                   (pixbuf (string-append
                                            home "/.guix-home/profile/lib"
                                            "/gdk-pixbuf-2.0/2.10.0/loaders.cache")))
                              (append
                               (list (string-append "HOME=" home)
                                     (string-append "XDG_RUNTIME_DIR=" runtime)
                                     (string-append "WAYLAND_DISPLAY="
                                                    (or (getenv "WAYLAND_DISPLAY")
                                                        #$(session-ref session 'wayland-display)))
                                     "XDG_SESSION_TYPE=wayland"
                                     (string-append "PATH=" home "/.guix-home/profile/bin"))
                               (if dbus
                                   (list (string-append "DBUS_SESSION_BUS_ADDRESS=" dbus))
                                   '())
                               (if data-dirs
                                   (list (string-append "XDG_DATA_DIRS=" data-dirs))
                                   '())
                               (if (file-exists? pixbuf)
                                   (list (string-append "GDK_PIXBUF_MODULE_FILE=" pixbuf))
                                   '())))))
                        (stop #~(make-kill-destructor))
                        ;; Shepherd may well win the race against the
                        ;; compositor at login, in which case the socket does
                        ;; not exist yet and the first start fails.  respawn?
                        ;; covers that; shepherd's own throttle stops it
                        ;; becoming a tight loop if the real problem is the
                        ;; missing `input' group instead.  If it does get
                        ;; disabled for respawning too fast, the log named
                        ;; above says which of the two it was, and `herd start
                        ;; espanso' recovers without a reconfigure.
                        (respawn? #t)
                        (auto-start? #t))))))))

;; claude-code: the files Claude Code reads (store symlinks, extending the
;; dotfiles layer's home-files) and the files it WRITES (seeded as real
;; copies by activation -- Claude Code rewrites config atomically via temp
;; file + rename, which would replace a store symlink with a regular file and
;; silently void the declaration).
(define %claude-code-layer
  (layer
   #:name 'claude-code
   #:synopsis "Claude Code config: read-only links + writable seeds"
   #:services
   (lambda (session)
     (let ((apply-cmd (session-apply-command session)))
       (list
        ;; Part 1 of 2: the files Claude Code never writes.  Safe as
        ;; read-only store symlinks.  Declaring these as entries UNDER
        ;; .claude (rather than declaring ".claude" itself) is what keeps
        ;; ~/.claude a real writable directory -- Claude Code stores
        ;; projects/, sessions/ and history.jsonl there at runtime.
        ;; Declaring ".claude" as one recursive local-file would make the
        ;; whole tree a store symlink and break it, the same way ~/bin is
        ;; read-only and defeats installers that target it.  #:recursive? #t
        ;; on the directories is load-bearing: it preserves the executable
        ;; bit on bin/, which a plain local-file drops to 0444.
        ;;
        ;; skills/ gets the same treatment one level further down, for the
        ;; same reason: Claude Code WRITES ~/.claude/skills/synced (its cache
        ;; of skills synced from claude.ai), so ~/.claude/skills must stay a
        ;; real directory.  Each repo skill is its own entry -- see
        ;; %claude-skill-entries.
        (simple-service 'claude-code-files home-files-service-type
                        (append
                         (list
                          `(".claude/agent-roles.conf" ,(local-file "../claude/agent-roles.conf"))
                          `(".claude/agent-templates" ,(local-file "../claude/agent-templates"
                                                                   "claude-agent-templates"
                                                                   #:recursive? #t))
                          `(".claude/bin" ,(local-file "../claude/bin" "claude-bin" #:recursive? #t)))
                         %claude-skill-entries))

        ;; Part 2 of 2: the files Claude Code DOES write.
        (simple-service 'claude-writable-config home-activation-service-type
                        #~(begin
                            ;; Core Guile only.  A gexp does not automatically
                            ;; get (guix build utils) in its build
                            ;; environment, so mkdir-p would fail at
                            ;; activation time with "no code for module".
                            (let* ((claude (string-append (getenv "HOME") "/.claude"))
                                   (agents (string-append claude "/agents")))
                              (unless (file-exists? claude) (mkdir claude))
                              (unless (file-exists? agents) (mkdir agents))
                              ;; settings.json: seed-if-absent.  /config owns
                              ;; it once it exists; copy changes back to the
                              ;; claude/ submodule by hand.
                              (let ((dest (string-append claude "/settings.json")))
                                (unless (file-exists? dest)
                                  (copy-file #$(local-file "../claude/settings.json") dest)
                                  (chmod dest #o644)))
                              ;; CLAUDE.md: /memory writes it, so it cannot be
                              ;; a store symlink, but the repo's copy is the
                              ;; shared one.  Follow the repo while the local
                              ;; file is untouched: .CLAUDE.md.seeded is the
                              ;; repo copy this machine last installed; a local
                              ;; file that still equals it has no edits to lose.
                              ;; A locally edited file is never overwritten.
                              (let* ((slurp (lambda (f)
                                              (call-with-input-file f
                                                (lambda (p)
                                                  (let lp ((acc '()))
                                                    (let ((c (read-char p)))
                                                      (if (eof-object? c)
                                                          (list->string (reverse acc))
                                                          (lp (cons c acc)))))))))
                                     (src #$(local-file "../claude/CLAUDE.md"))
                                     (dest (string-append claude "/CLAUDE.md"))
                                     (seeded (string-append claude "/.CLAUDE.md.seeded"))
                                     (install (lambda ()
                                                (when (file-exists? dest) (delete-file dest))
                                                (copy-file src dest)
                                                (chmod dest #o644)))
                                     (record (lambda ()
                                               (when (file-exists? seeded) (delete-file seeded))
                                               (copy-file src seeded)
                                               (chmod seeded #o644))))
                                (cond
                                 ((not (file-exists? dest)) (install) (record))
                                 ((string=? (slurp dest) (slurp src)) (record))
                                 ((and (file-exists? seeded)
                                       (string=? (slurp dest) (slurp seeded)))
                                  (install) (record)
                                  (display "claude: ~/.claude/CLAUDE.md updated from the repo\n"))
                                 (else
                                  (display (string-append
                                            "claude: ~/.claude/CLAUDE.md differs from the repo and "
                                            "was edited here; not overwritten.  Merge by hand: diff "
                                            src " " dest "\n")))))
                              ;; Hand-maintained and written by nothing on
                              ;; this machine, so the repo stays
                              ;; authoritative: overwrite every time.
                              (let ((dest (string-append claude "/agents/stage-executor.md")))
                                (copy-file #$(local-file "../claude/agents/stage-executor.md") dest)
                                (chmod dest #o644))
                              ;; agents/committer.md is generated from
                              ;; agent-templates/ + agent-roles.conf, so it is
                              ;; not stored in the repo.  Guarded because
                              ;; activation ordering against the symlink
                              ;; manager is not guaranteed: on a first-ever
                              ;; reconfigure the symlinks above may not be in
                              ;; place yet.  Re-running the apply command
                              ;; settles it.
                              (let ((gen (string-append claude "/bin/generate-agents.sh")))
                                (if (and (file-exists? gen)
                                         (file-exists? (string-append claude "/agent-templates")))
                                    (system* gen)
                                    (display #$(string-append
                                                "claude: skipping generate-agents.sh "
                                                "(inputs not linked yet); re-run `"
                                                apply-cmd "`\n"))))))))))))

;; gemini: Antigravity/Gemini configuration (global skills, hooks, and scripts).
(define %gemini-layer
  (layer
   #:name 'gemini
   #:synopsis "Antigravity/Gemini config: global skills, hooks, and scripts"
   #:services
   (lambda (session)
     (list
      (simple-service 'gemini-files home-files-service-type
                      (append
                       (list
                        `(".gemini/config/hooks.json" ,(local-file "../gemini/hooks.json"))
                        `(".gemini/config/scripts" ,(local-file "../gemini/scripts"
                                                                "gemini-scripts"
                                                                #:recursive? #t)))
                       %gemini-skill-entries))
      ;; GEMINI.md: Gemini's memory feature appends to it, so it cannot be a
      ;; store symlink, but the repo's copy is the shared one.  Same scheme as
      ;; CLAUDE.md in the claude layer: follow the repo while the local file
      ;; is untouched (.GEMINI.md.seeded is the repo copy this machine last
      ;; installed); a locally edited file is never overwritten.
      (simple-service 'gemini-writable-config home-activation-service-type
                      #~(let* ((gemini (string-append (getenv "HOME") "/.gemini"))
                               (slurp (lambda (f)
                                        (call-with-input-file f
                                          (lambda (p)
                                            (let lp ((acc '()))
                                              (let ((c (read-char p)))
                                                (if (eof-object? c)
                                                    (list->string (reverse acc))
                                                    (lp (cons c acc)))))))))
                               (src #$(local-file "../gemini/GEMINI.md"))
                               (dest (string-append gemini "/GEMINI.md"))
                               (seeded (string-append gemini "/.GEMINI.md.seeded"))
                               (install (lambda ()
                                          (when (file-exists? dest) (delete-file dest))
                                          (copy-file src dest)
                                          (chmod dest #o644)))
                               (record (lambda ()
                                         (when (file-exists? seeded) (delete-file seeded))
                                         (copy-file src seeded)
                                         (chmod seeded #o644))))
                          (unless (file-exists? gemini) (mkdir gemini))
                          (cond
                           ((not (file-exists? dest)) (install) (record))
                           ((string=? (slurp dest) (slurp src)) (record))
                           ((and (file-exists? seeded)
                                 (string=? (slurp dest) (slurp seeded)))
                            (install) (record)
                            (display "gemini: ~/.gemini/GEMINI.md updated from the repo\n"))
                           (else
                            (display (string-append
                                      "gemini: ~/.gemini/GEMINI.md differs from the repo and "
                                      "was edited here; not overwritten.  Merge by hand: diff "
                                      src " " dest "\n"))))))))))

;; homebase: the scheduled hygiene jobs (bin/homebase -- mr-hygiene hourly,
;; media-announce autosave).  The timer is declared on every machine, but each
;; tick is a no-op unless `homebase on' was said HERE, so the homebase moves
;; with `homebase off' / `homebase on' (agent-stash-all / agent-stash-pop do
;; both) instead of a reconfigure.  python: mr-hygiene, tmux-hygiene and the
;; media-announce queue applier are standard-library Python 3.
(define %homebase-layer
  (layer
   #:name 'homebase
   #:synopsis "hygiene timer, gated by `homebase on' (bin/homebase)"
   #:packages '("python")
   #:services
   (list
    (simple-service 'homebase-tick home-shepherd-service-type
                    (list
                     (shepherd-timer
                      '(homebase-tick)
                      "*/10 * * * *"
                      ;; bash -c for $HOME: the command list is not a shell.
                      ;; ~/bin is this repo's bin/, deployed by the dotfiles
                      ;; layer.
                      #~(#$(file-append bash "/bin/bash") "-c"
                         "exec \"$HOME/bin/homebase\" tick")
                      #:documentation
                      "Run `homebase tick' every 10 minutes; a no-op unless this machine is the homebase."))))))

;; radicle: rad, radicle-node and git-remote-rad, for rad://... remotes (the
;; GIPS submodule of Repos/enveloped/eGIPS; without git-remote-rad, `git
;; fetch' there dies with "remote helper 'rad' aborted session").  The node
;; runs as a Shepherd service -- the counterpart of the mac LaunchAgent that
;; `make setup-radicle' installs.  The identity (`rad auth') is made once per
;; person, interactively, so the start is gated on the key existing: without
;; it the service stays stopped, and `make check-radicle' plus the login
;; warning in .shared.zshrc say what to run.  A passphrase-protected key uses
;; a user-only passphrase file, created interactively by setup-radicle.
(define %radicle-layer
  (layer
   #:name 'radicle
   #:synopsis "Radicle CLI + git-remote-rad, and radicle-node under Shepherd"
   #:requires '(radicle?)
   #:packages '("radicle")
   #:services
   (list
    (simple-service 'radicle-node home-shepherd-service-type
                    (list
                     (shepherd-service
                      (provision '(radicle-node))
                      (documentation "Radicle node for rad:// remotes; needs `rad auth' first.")
                      (start #~(lambda args
                                 (let* ((home (or (getenv "RAD_HOME")
                                                  (string-append (getenv "HOME") "/.radicle")))
                                        (key (string-append home "/keys/radicle")))
                                   (if (file-exists? key)
                                       (apply (make-forkexec-constructor
                                               ;; #:recursive? #t keeps the executable bit; a
                                               ;; flat local-file is interned 0444 and fails to exec.
                                               (list #$(local-file "../bin/radicle-node-service"
                                                                   #:recursive? #t)
                                                     #$(file-append (specification->package "radicle")
                                                                    "/bin/radicle-node")))
                                              args)
                                       (begin
                                         (format #t "radicle-node: no identity at ~a; run `rad auth', then `make setup-radicle'~%" key)
                                         #f)))))
                      (stop #~(make-kill-destructor))
                      (respawn? #t)
                      (auto-start? #t)))))))

;; Enabled layers, in service order.  A machine wanting a subset passes its
;; own list: (dotfiles-home %foreign-session #:layers (list %dotfiles-layer ...)).
(define %default-layers
  (list %power-layer
        %natural-scrolling-layer
        %console-font-layer
        %dotfiles-layer
        %zsh-layer
        %gpg-ssh-agent-layer
        %emacs-layer
        %browser-layer
        %espanso-layer
        %claude-code-layer
        %gemini-layer
        %homebase-layer
        %radicle-layer))

(define* (dotfiles-home session #:key (layers %default-layers)
                        (extra-services '()))
  "Return the home-environment for SESSION with LAYERS applied.

Inactive layers (unmet #:requires) contribute nothing; a note on stderr says
which, so a layer silently missing from the result is impossible to confuse
with one that was never listed.  EXTRA-SERVICES is the escape hatch: raw Guix
services appended after the fold, for anything not worth a layer."
  (let* ((active   (filter (lambda (l) (layer-active? l session)) layers))
         (inactive (filter (lambda (l) (not (layer-active? l session))) layers))
         (contributions (map (lambda (l)
                               (cons (layer-name l)
                                     ((layer-services l) session)))
                             active)))
    ;; Build-time visibility, following the precedent of the Pop!_OS probe in
    ;; system/geeeks.scm: notes to stderr during evaluation.
    (format (current-error-port) "note: session '~a': layers: ~{~a~^, ~}~%"
            (session-ref session 'name) (map layer-name active))
    (unless (null? inactive)
      (format (current-error-port)
              "note: inactive (unmet session facts): ~{~a~^, ~}~%"
              (map layer-name inactive)))
    (assert-service-ownership contributions)
    (home-environment
     (packages
      (map (lambda (p) (if (string? p) (specification->package p) p))
           (append-map (lambda (l) ((layer-packages l) session)) active)))
     (services
      (append
       ;; Scaffolding dotfiles-home itself provides: the ONE shepherd
       ;; instance every layer's daemons extend.  A layer must never
       ;; instantiate this type (the ownership check would name it) --
       ;; extend it with (simple-service 'name home-shepherd-service-type
       ;; (list <shepherd-service> ...)).
       (list (service home-shepherd-service-type
                      (home-shepherd-configuration)))
       (append-map cdr contributions)
       extra-services)))))
