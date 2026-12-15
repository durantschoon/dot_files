;; home/base.scm -- entry point: foreign-distro hosts (guix home as a
;; package manager on Pop!_OS, Docker, WSL).
;;
;; The file keeps its historical name because `make apply-guix-packages' and years of docs
;; point here, but it is three lines now: all content lives in
;; home/common.scm, parameterized by a session record, and this file only
;; picks one.  %foreign-session means: no espanso (needs a compositor this
;; config does not manage), no branded firefox (the deploying host's daemon
;; has no nonguix substitutes and would compile it from source), plain emacs
;; rather than pgtk.  A Pop!_OS host running COSMIC (popowl) gets
;; %cosmic-session instead: the same foreign host, but a Wayland session, so
;; espanso and the pgtk emacs come back.  See the records and their
;; documentation in common.scm.
;;
;; The (or (current-filename) ...) fallback covers Guile builds where
;; current-filename answers #f at load time: the relative path then assumes
;; the repo root, which the Makefile already enforces for other reasons.
(load (string-append
       (dirname (or (current-filename) "home/base.scm"))
       "/common.scm"))

;; Inside the Guix container (JOB_CONTAINER_SELF from compose, or /.dockerenv
;; for a container created before compose set it, as the Makefile's
;; IN_CONTAINER does) the session drops the local gpg-agent; see
;; %container-session.  Under OrbStack that container is orb-guix, which also
;; drops Radicle; see %orb-guix-session.
(dotfiles-home (if (or (getenv "JOB_CONTAINER_SELF")
                       (file-exists? "/.dockerenv"))
                   (if (orbstack-kernel?) %orb-guix-session %container-session)
                   (if (cosmic-host?) %cosmic-session %foreign-session)))     ;[session]
