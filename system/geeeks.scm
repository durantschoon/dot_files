;; geeeks -- Framework 13 AMD (Ryzen AI 300 / Strix Point), dual-booting Pop!_OS
;; Revised 2026-08-02.
;;
;; `geeeks' is a HOST CLASS, not one particular laptop: a name for the set of
;; installs similar enough to share this config -- same silicon, same firmware,
;; same disk layout, same answer to "what does any user need here".  What belongs
;; in here is decided by the hardware and by needs every user has (it boots, it
;; reaches a network, it is secure); what one person happens to prefer belongs in
;; home/ instead.  See system/README.md for the test.
;;
;; The file name is the class name and matches (host-name "geeeks") below, which
;; `make check-system-hosts' enforces.  It is not decoration: this record
;; hardcodes disk labels, firmware and a bootloader target, and `guix system
;; reconfigure' will apply any config you hand it, so the file name is what tells
;; you which one belongs to the box you are sitting at.  Another class (a cloud
;; VM, say) gets its own system/<class>.scm beside this.
;;
;; Changes from the previously deployed /etc/config.scm:
;;
;;   1. kernel-arguments now APPENDS to %default-kernel-arguments instead of
;;      replacing it, and "nomodeset" is gone.
;;
;;      %default-kernel-arguments is (list "modprobe.blacklist=usbmouse,usbkbd"
;;      "quiet").  Replacing it dropped the usbkbd blacklist, which upstream
;;      sets because usbkbd races usbhid (bugs.gnu.org/35574).
;;
;;      "nomodeset" disabled kernel modesetting while this same config loads
;;      amdgpu and linux-firmware.  It cannot supply missing firmware; it only
;;      guarantees an unaccelerated console.
;;
;;   2. initrd-modules is now %base-initrd-modules, unmodified.
;;
;;      - "amdgpu" removed: not needed to mount root, and loading the GPU
;;        driver from the initrd also requires its firmware in the initrd,
;;        which is a second way to fail before any console exists.
;;      - "usbhid" removed: already in %base-initrd-modules.  Also irrelevant
;;        to this laptop's internal keyboard, which is i8042
;;        ("AT Translated Set 2 keyboard", IRQ 1), not USB.
;;      - "i2c_piix4" removed: SMBus for sensors, nothing to do with booting.
;;      - The (remove ...) filter on "nvme" / "xhci_pci" was a no-op: neither
;;        name appears in %base-initrd-modules (see default-initrd-modules in
;;        gnu/system/linux-initrd.scm).  Hardcoding "built into 6.6.16" is also
;;        a claim about one pinned kernel; under a newer pin it would
;;        eventually strip a module needed to mount root.
;;
;;   3. Everything else is unchanged, deliberately -- including
;;      (initrd microcode-initrd), which is correct on AMD, and the /data
;;      file-system using (flags '(no-atime)) rather than (options "noatime").
;;
;; Build with the pinned channels, NOT with the host guix:
;;   guix time-machine -C system/channels-geeeks.scm -- \
;;     system init system/geeeks.scm /mnt/guixroot

(use-modules (gnu)
             (gnu packages base)       ;glibc, for the ld.so compatibility symlink
             (gnu packages linux)      ;alsa-lib, keyd, iptables, iproute2
             (gnu packages shells)     ;zsh, for the declared login shell
             (gnu packages ssh)        ;openssh
             (gnu packages version-control) ;git
             (gnu services base)       ;udev-service-type, udev-rule
             (gnu services containers) ;rootless-podman-service-type
             (gnu services desktop)    ;%desktop-services, gnome-desktop-service-type,
                                       ;bluetooth-service-type, bluetooth-configuration,
                                       ;elogind-service-type, elogind-configuration
             (gnu services linux)      ;kernel-module-loader-service-type
             (gnu services shepherd)   ;shepherd-service, shepherd-root-service-type
             (gnu services ssh)        ;openssh-service-type, openssh-configuration
             (gnu system accounts)     ;subid-range, for rootless Podman
             (gnu system nss)
             (guix build-system copy)  ;copy-build-system, for the tailscale tarball
             (guix channels)           ;channel, make-channel-introduction
             (guix download)           ;url-fetch
             (guix gexp)               ;#~, file-append
             (guix packages)           ;package, origin, base32
             ((guix licenses) #:prefix license:)
             (nongnu packages linux)
             (nongnu system linux-initrd)
             (srfi srfi-1))

;; Channels pinned 2026-08-01, mirrored from the installer into this system.
;; The guix service writes these to /etc/guix/channels.scm at activation.
;;
;; Named %system-channels rather than %geeeks-channels so every host class config
;; in system/ uses the same identifier: `make check-channels-sync' is then one
;; loop over system/*.scm pairing each with its system/channels-<class>.scm,
;; instead of a pattern that has to be edited for every new class.
(define %system-channels
  (list (channel
         (name 'guix)
         (url "https://git.savannah.gnu.org/git/guix.git")
         (branch "master")
         (commit "df2d121208127ac22f10e0f7c2f38d6c74e106a3")
         (introduction
          (make-channel-introduction
           "9edb3f66fd807b096b48283debdcddccfea34bad"
           (openpgp-fingerprint
            "BBB0 2DDF 2CEA F6A8 0D1D  E643 A2A0 6DF2 A33A 54FA"))))
        (channel
         (name 'nonguix)
         (url "https://gitlab.com/nonguix/nonguix")
         (branch "master")
         (commit "73baab37361b3a81f326aa3fdec78840f5acc577")
         (introduction
          (make-channel-introduction
           "897c1a470da759236cc11798f4e0a5f7d4d59fbc"
           (openpgp-fingerprint
            "2A39 3FFF 68F4 EF7A 3D29  12AF 6F51 20A0 22FB B2D5"))))))

;; The nonguix substitute server's signing key, verbatim from
;; https://substitutes.nonguix.org/signing-key.pub -- embedded rather than
;; fetched so the config evaluates on a machine with no network yet.
(define %nonguix-signing-key
  (plain-file "nonguix.pub"
              "(public-key
 (ecc
  (curve Ed25519)
  (q #C1FD53E5D4CE971933EC50C9F307AE2171A2D3B52C804642A7A35F84F3A4EA98#)
  )
 )"))

;; Tailscale, from upstream's prebuilt static binaries.
;;
;; WHY A LOCAL PACKAGE.  Guix has no `tailscale' package and no
;; tailscale-service-type at the pinned commit -- `guix search tailscale'
;; returns only go-github-com-tailscale-* library modules.  Building the real
;; thing from source with go-build-system would mean packaging tailscale's
;; entire (unvendored) module graph, which is not a weekend.  So this takes the
;; same shape nonguix already established on this machine: ship upstream's
;; binary, pinned by hash.
;;
;; This is LESS invasive than the /lib64 shim below, not more.  Both binaries
;; are `statically linked' Go executables -- no INTERP header, no libc, nothing
;; resolved outside the store at exec time -- so no loader symlink and no
;; patchelf are involved.  The tradeoff is only that the bits are trusted rather
;; than built: the sha256 below is upstream's own published
;; tailscale_1.102.2_amd64.tgz.sha256, checked against the downloaded tarball.
;;
;; Bumping the version means changing BOTH strings.  Get the new hash with:
;;   guix download https://pkgs.tailscale.com/stable/tailscale_<ver>_amd64.tgz
;;
;; x86_64 only, stated rather than implied -- the URI hardcodes _amd64, so on
;; any other architecture this must fail to evaluate rather than fetch a tarball
;; of the wrong binaries.
(define %tailscale-version "1.102.2")

(define tailscale-bin
  (package
    (name "tailscale-bin")
    (version %tailscale-version)
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://pkgs.tailscale.com/stable/tailscale_"
                           version "_amd64.tgz"))
       (sha256
        (base32 "1n04mcwfnh8pzcrhmmmr88yn0719abk0210y7awzg5fyz09dwb5d"))))
    (build-system copy-build-system)
    (arguments
     (list
      ;; sbin/ for the daemon, bin/ for the CLI -- matching upstream's own
      ;; split, which is what tailscaled's baked-in default paths assume.
      #:install-plan
      #~'(("tailscale"  "bin/tailscale")
          ("tailscaled" "sbin/tailscaled"))
      #:phases
      #~(modify-phases %standard-phases
          ;; Nothing to strip or check: Go emits its own symbol table (which
          ;; `tailscale bug' reports leans on) and static binaries have no
          ;; RUNPATH for validate-runpath to walk.
          (delete 'strip)
          (delete 'validate-runpath))))
    (supported-systems '("x86_64-linux"))
    (home-page "https://tailscale.com")
    (synopsis "Tailscale node agent and CLI (upstream static binaries)")
    (description
     "Prebuilt, statically linked @command{tailscaled} and @command{tailscale}
from @url{https://pkgs.tailscale.com}, repacked into a Guix package.  Guix
packages neither the daemon nor a service type, and Tailscale's Go module graph
is not vendored, so upstream's release tarball is used instead of a source
build.")
    (license license:bsd-3)))

;; Pop!_OS chainload entry, emitted only when Pop!_OS is actually installed.
;;
;; Decided at CONFIG EVALUATION time, not at boot: `file-exists?' runs on
;; whichever machine is evaluating this file, so the ESP has to be reachable
;; from here.  That is two different paths depending on when you run:
;;
;;   /boot/efi                  a running, installed system (guix system reconfigure)
;;   /mnt/guixroot/boot/efi     the installer, mid `guix system init'
;;
;; so both are probed.  Getting it wrong is cosmetic rather than fatal -- a
;; stale entry only makes GRUB report "file not found" when you pick it -- but
;; a Framework WITHOUT Pop!_OS should not advertise a Pop!_OS entry at all.
;;
;; The check FAILS OPEN, and the distinction is not academic.  An ESP is vfat
;; mounted umask=0077, so only root can stat anything under it -- `file-exists?'
;; answers #f for "not there" and for "you may not look" alike.  reconfigure and
;; init both run as root and see the truth, but a user-level `guix system build'
;; does not, and would quietly produce a system with no way back to Pop!_OS from
;; GRUB.  So three states, not two: present and unknown both keep the entry,
;; only a definite ENOENT drops it.  A spurious entry costs a "file not found"
;; at the GRUB prompt; a missing one costs the boot menu route to your other OS.
;; keyd: Caps<->Control swap, and nothing else.  Inlined rather than read from
;; ~/dot_files/keyd.conf: a system config that reaches into a user's home to
;; build cannot be evaluated by root during `guix system init', and would
;; silently change meaning if the checkout moved.  Keep this in sync by hand
;; with dot_files/keyd.conf, which carries the same content and the long-form
;; version of the note below.
(define %keyd-config
  (plain-file "keyd-default.conf"
              "[ids]
*
# Exclude \"Espanso virtual device\" (uinput 1234:5678).  Without this exclusion,
# keyd grabs Espanso's injector device via EVIOCGRAB and echoes every injected
# keystroke out through \"keyd virtual keyboard\" (0fac:0ade), where Espanso's
# EVDEVSource is listening -- causing any trigger contained in its own
# replacement (e.g. s@p -> simulu[s@p]rotonmail.com) to loop infinitely, and
# remapping any injected KEY_LEFTCTRL to CapsLock.
-1234:5678

[main]
# Swap CapsLock and Control.  \"capslock = control\" is NOT valid keyd --
# 2.6 skips the line (\"invalid key or action\"), which is how Control got
# lost entirely on first rollout: only the reverse mapping applied.
# layer(control) makes held CapsLock a real Control.
capslock = layer(control)
leftcontrol = capslock

# NO [control:C] Emacs layer here, deliberately.
#
# There used to be one (n/p/f/b -> arrows, a/e -> home/end, h -> backspace,
# d -> delete, k -> S-end).  keyd rewrites keys at the evdev level, below
# the compositor and below every application, so a C-f consumed here is not
# \"C-f plus a helpful default\" -- the control character never exists, and
# nothing downstream can recover it.  That cost C-x C-f in Emacs, rang the
# terminal bell on C-a, and took out the C-h help prefix, C-d and C-k.
#
# It was redundant besides: Emacs and readline implement all of those
# natively, and GTK applications get them from gtk-key-theme=Emacs, which
# guix home sets in emacs-keybindings-activation.
"))

(define %popos-boot-loader "/EFI/systemd/systemd-bootx64.efi")

(define %esp-mount-candidates
  '("/boot/efi" "/mnt/guixroot/boot/efi" "/mnt/boot/efi"))

(define (popos-loader-state esp)
  "Return 'present, 'absent, or 'unknown for the Pop!_OS loader under ESP."
  (catch 'system-error
    (lambda ()
      (stat (string-append esp %popos-boot-loader))
      'present)
    (lambda args
      (if (= (system-error-errno args) ENOENT) 'absent 'unknown))))

(define %popos-menu-entries
  (let ((states (map popos-loader-state %esp-mount-candidates)))
    (cond
     ((memq 'present states)
      (list (menu-entry
             (label "Pop!_OS 24.04 LTS")
             ;; The ESP is matched by LABEL, not device path: partition
             ;; numbering on a dual-boot disk is whatever the other OS's
             ;; installer left behind.  GRUB renders this as `search --label'
             ;; followed by `chainloader'.
             (device (file-system-label "EFI"))
             (chain-loader %popos-boot-loader))))
     ((memq 'unknown states)
      (format (current-error-port)
              "note: cannot read the ESP (run as root to check); keeping the Pop!_OS entry~%")
      (list (menu-entry
             (label "Pop!_OS 24.04 LTS")
             (device (file-system-label "EFI"))
             (chain-loader %popos-boot-loader))))
     (else
      (format (current-error-port)
              "note: no Pop!_OS boot loader under ~a; omitting its GRUB entry~%"
              %esp-mount-candidates)
      '()))))

(operating-system
 (host-name "geeeks")
 (timezone "America/New_York")
 (locale "en_US.utf8")

 (keyboard-layout
  (keyboard-layout "us"))

 ;; Linux kernel with proprietary firmware support (from nonguix).
 ;; At the pinned nonguix commit this is 7.1, well past the 6.10 that
 ;; gfx11.5 (Radeon 890M, 1002:1114) support requires.
 (kernel linux)
 (initrd microcode-initrd)
 (firmware (list linux-firmware))

 ;; The initrd only has to mount root; udev loads everything else once the
 ;; real system is up.  See note 2 in the header.
 (initrd-modules %base-initrd-modules)

 ;; APPEND, never replace.  See note 1 in the header.
 (kernel-arguments (append '("loglevel=3") %default-kernel-arguments))

 (bootloader
  (bootloader-configuration
   (bootloader grub-efi-bootloader)
   (targets '("/boot/efi"))
   (timeout 5)
   ;; Chainload Pop!_OS's systemd-boot from Guix's GRUB, so switching back does
   ;; not require the firmware boot menu.  Guix and Pop!_OS live in separate
   ;; directories on the one shared ESP (\EFI\Guix\ and \EFI\systemd\), so this
   ;; just hands control to the other bootloader; it does not modify it.
   ;;
   ;; Conditional on Pop!_OS actually being present -- see %popos-menu-entries
   ;; above.  On a machine without it this is the empty list and GRUB shows
   ;; only the Guix generations.
   (menu-entries %popos-menu-entries)))

 (file-systems
  (cons* (file-system
          (mount-point "/")
          (device (file-system-label "GUIX_ROOT"))
          (type "ext4"))
         (file-system
          (mount-point "/boot/efi")
          (device (file-system-label "EFI"))
          (type "vfat"))
         (file-system
          (mount-point "/data")
          (device (file-system-label "DATA"))
          (type "ext4")
          ;; no-atime belongs in flags (mount(2) bits), never in options
          ;; (filesystem-specific data string).  "ext4: Unknown parameter
          ;; 'noatime'" makes file-system-/data fail, which fails the
          ;; file-systems target, which means no login ttys at all.
          (flags '(no-atime)))
         %base-file-systems))

 ;; Prefer compressed RAM under memory pressure, then spill to the existing
 ;; on-disk swap partition for large Guix builds instead of invoking the OOM
 ;; killer.  The priorities keep the much faster zram device ahead of disk.
 (swap-devices
  (list (swap-space
         (target (file-system-label "SWAP"))
         (priority 10))))

 (users (cons* (user-account
                (name "durant")
                (comment "Durant Schoon")
                (group "users")
                (home-directory "/home/durant")
                ;; "input" is for espanso, and it is a real privilege rather
                ;; than a formality: it grants read access to
                ;; /dev/input/event*, which is every keystroke on this machine,
                ;; from every application, including passwords.  Any process
                ;; running as this user can then keylog it.
                ;;
                ;; It is accepted here because espanso is a text expander --
                ;; reading every keystroke IS its function, and it cannot work
                ;; without this.  On Wayland there is no X11-style global grab
                ;; to fall back on, so espanso uses evdev directly and fails
                ;; with "Unable to open EVDEV devices" until this lands.  The
                ;; alternative espanso itself suggests is running it as root,
                ;; which is strictly worse.
                ;;
                ;; This is the one entry here driven by a USER preference
                ;; rather than by the hardware, and it is in the system config
                ;; only because group membership cannot be granted from `guix
                ;; home' -- the same "who can deploy decides" rule as keyd and
                ;; tailscaled (system/README.md).  A user of this class who
                ;; does not want espanso should drop "input".
                ;;
                ;; Takes effect at the NEXT LOGIN, not at reconfigure: groups
                ;; are resolved when the session starts.
                (supplementary-groups '("wheel" "netdev" "input"))
                ;; There is deliberately no (password ...) here.
                ;;
                ;; The field exists, defaults to #f, and setting it is the
                ;; obvious-looking way to make the account reproducible.  Do
                ;; not.  Whatever you put there is spliced verbatim into an
                ;; activation gexp -- (gnu system shadow), user-account->gexp --
                ;; which means it is materialised in /gnu/store.  The store is
                ;; world-readable, so the hash is legible to every local user on
                ;; this machine no matter who can read the git history.  Making
                ;; this repo private would not help.
                ;;
                ;; The idiom you will find in examples is worse than it looks:
                ;;
                ;;   (password (crypt "hunter2" "$6$somesalt"))
                ;;
                ;; `crypt' runs when the CONFIG is evaluated, so that form keeps
                ;; your plaintext password in this file, in git, forever.  (Note
                ;; the field is `password'; `hashed-password' is NixOS's name
                ;; and does nothing here.)
                ;;
                ;; Set it with `passwd' on the machine instead.  One command,
                ;; once, and nothing to leak.  `make check-system-secrets'
                ;; enforces this; system/README.md lists the same treatment for
                ;; wifi PSKs and private keys.
                ;; The login shell is a SYSTEM setting, declared here -- not
                ;; something guix home or chsh can provide.
                ;;
                ;; guix home installs zsh into ~/.guix-home/profile and writes
                ;; its config, but /etc/passwd still says bash until this field
                ;; changes it, so every login ignores that config.  And chsh is
                ;; futile on Guix: user accounts are regenerated from this
                ;; declaration on each reconfigure, which reverts any imperative
                ;; edit.
                ;;
                ;; file-append pulls zsh into the SYSTEM closure, so the shell
                ;; binary exists from first boot -- before guix home has ever
                ;; run.  Order matters on a fresh install: were the login shell
                ;; only present in the home profile, the account would briefly
                ;; point at a shell that does not exist yet.
                ;;
                ;; A user preferring a different shell changes this one field
                ;; (bash users delete it -- bash is the default and already in
                ;; %base-packages).
                (shell (file-append zsh "/bin/zsh")))
               %base-user-accounts))

 ;; Minimal packages, plus the two omissions that strand a fresh install.
 ;;
 ;; %base-packages is %base-packages-interactive + -linux + -networking +
 ;; -utils, and the networking set is exactly (inetutils isc-dhcp iproute wget
 ;; nss-certs iw wireless-tools).  It contains NEITHER git NOR openssh --
 ;; inetutils supplies telnet and ftp, not ssh.  A freshly booted system
 ;; therefore cannot clone a dotfiles repo over SSH, which is the first thing
 ;; you actually want to do, and the only way out is `guix install'.
 ;;
 ;; These belong in the SYSTEM profile rather than a user profile because the
 ;; user profile does not exist yet at that point: on this setup the user
 ;; profile is built by `guix home', from a repo that has to be cloned first.
 ;; Putting them here also keeps them available to root and in a rescue shell.
 ;;
 ;; gnu-make is the third omission: %base-packages has no make, and the very
 ;; first thing the dotfiles workflow runs on a fresh system is `make apply-guix-packages'.
 ;; (zsh is NOT needed here -- the login shell's file-append above already
 ;; pulls it into the system closure.)
 ;;
 ;; tailscale-bin is the fourth, and it is here for the CLI rather than the
 ;; daemon: the shepherd service below refers to the daemon by store path and
 ;; would work with this line deleted, but `tailscale status' and `tailscale up'
 ;; have to be typeable.  System profile rather than home profile for the same
 ;; reason as git and openssh -- root needs it too, and you may well be joining
 ;; the tailnet from a rescue shell precisely because the machine is otherwise
 ;; unreachable.
 ;;
 ;; Everything else stays out; `guix home' owns the user-level package set.
 (packages (append (list git openssh gnu-make tailscale-bin) %base-packages))

 ;; Desktop services: GNOME on Wayland, plus networking.
 ;;
 ;; This machine's only network interface is a MediaTek MT7925 wireless card
 ;; (14c3:0717, driver mt7925e).  There is no built-in ethernet -- Framework 13
 ;; uses expansion cards -- so without WiFi the installed system has no network
 ;; at all and cannot even guix pull to repair itself.
 ;;
 ;; NetworkManager, wpa-supplicant, dbus-root, polkit and ntp are NOT listed
 ;; below because %desktop-services already supplies all five.  Both directions
 ;; here are real errors, so the reason is worth recording:
 ;;
 ;;   on %base-services  they MUST be declared.  %base-services provides only
 ;;                      loopback and instantiates neither dbus nor polkit,
 ;;                      while network-manager-service-type declares
 ;;                      service-extensions onto both -- Guix aborts with
 ;;                      "no target of type ...".  That was this config's
 ;;                      previous shape.
 ;;   on %desktop-services declaring them again produces duplicate service
 ;;                      instances and the reconfigure fails.
 ;;
 ;; So do not let postinstall/customize option 2 do this conversion: it runs a
 ;; global sed, s|%base-services|%desktop-services|g, which rewrites the prose
 ;; in these comments as well as the code, and leaves the five duplicates in
 ;; place.
 ;;
 ;; gdm is in %desktop-services too, and gdm-configuration defaults to
 ;; (wayland? #t), so GNOME comes up as a Wayland session.  To force X11:
 ;;   (modify-services %desktop-services
 ;;     (gdm-service-type config => (gdm-configuration
 ;;                                  (inherit config) (wayland? #f))))
 ;;
 ;; The mt7925e driver does not exist before Linux 6.7, which is why the
 ;; previously installed 6.6.16 system had no wireless driver at all.  Its
 ;; firmware (mediatek/mt7925/*) comes from nonguix's linux-firmware, declared
 ;; above.
 ;;
 ;; After booting: log in on tty1, then run `nmtui' (curses UI, works on a
 ;; plain console) or:
 ;;   nmcli device wifi list
 ;;   nmcli device wifi connect "SSID" password "..."
 ;; nmcli/nmtui land on PATH automatically -- the service extends
 ;; profile-service-type.
 ;;
 ;; The guix service is reconfigured rather than taken as-is:
 ;;
 ;;   channels        Neither %base-services nor %desktop-services carries a
 ;;                   channel list, so the installed
 ;;                   system knows only the "guix" channel.  Reconfiguring this
 ;;                   very config then fails with "no code for module
 ;;                   (nongnu packages linux)" -- observed on this laptop
 ;;                   2026-08-02 -- and a bare "guix pull" would abandon the
 ;;                   pin and jump to HEAD.
 ;;   substitute-urls Authorizing a key and querying a server are two different
 ;;                   settings.  %default-substitute-urls omits nonguix, so
 ;;                   with the key alone guix never asks and just compiles
 ;;                   Linux from source.
 (services
  (append
   ;; The desktop this host class runs.  ;[session] -- home/common.scm keeps
   ;; the user-side couplings behind its session records; this line and the
   ;; %desktop-services expression below are the SYSTEM-side couplings, and
   ;; the ones a committed EWM switch would edit (docs/EWM_TRIAL_PLAN.md: the trial
   ;; itself changes neither -- EWM runs from a TTY on its own VT while GNOME
   ;; keeps this service).
   (list (service gnome-desktop-service-type)                       ;[session]

         ;; Bluetooth (BlueZ / bluetoothd).  %desktop-services does not include
         ;; bluetooth-service-type by default, even though the Framework 13's
         ;; MediaTek adapter (hci0) is already up in /sys/class/bluetooth.
         ;; Adding it registers bluetoothd with shepherd, installs the org.bluez
         ;; D-Bus policy, and puts bluetoothctl on PATH; auto-enable? powers the
         ;; controller on at boot so BLE peripherals (e.g. immurok) can connect
         ;; without a manual `bluetoothctl power on'.
         (service bluetooth-service-type
                  (bluetooth-configuration
                   (auto-enable? #t)))

         (service zram-device-service-type
                  (zram-device-configuration
                   (size "8G")
                   (compression-algorithm 'zstd)
                   (memory-limit "6G")
                   (priority 100)))

         ;; Rootless OCI containers for development environments whose native
         ;; dependency stacks are not packaged by Guix (notably ROS 2).  The
         ;; service installs Podman; the subid ranges below let multi-UID
         ;; images unpack in durant's user namespace (the bare service only
         ;; allocates a range for root).  Log out and back in after the first
         ;; reconfigure, then run `podman system migrate' once.
         (service rootless-podman-service-type
                  (rootless-podman-configuration
                   (subuids (list (subid-range (name "durant"))))
                   (subgids (list (subid-range (name "durant"))))))

         ;; sshd, for reaching this machine from minius.
         ;;
         ;; This is a fresh (service ...) rather than a modify-services clause:
         ;; %desktop-services does NOT carry openssh-service-type (unlike
         ;; NetworkManager/elogind/gdm/udev, which it does -- see the note above
         ;; the %desktop-services expression below), so declaring it here is the
         ;; only instance and cannot collide.
         ;;
         ;; Both authentication routes a default sshd would accept are shut off,
         ;; leaving exactly one way in -- durant, by key:
         ;;
         ;;   permit-root-login        defaults to #t in openssh-configuration.
         ;;                            root has no business being an SSH identity
         ;;                            here; `sudo' after a durant login is the
         ;;                            path to root.
         ;;   password-authentication? defaults to #t.  With it off, a stolen or
         ;;                            guessed password is not a login, and the
         ;;                            internet-facing brute-force traffic that
         ;;                            every sshd sees has nothing to chew on.
         ;;
         ;; authorized-keys is an alist of (USER GEXP ...), and the service
         ;; writes each entry to /etc/ssh/authorized_keys.d/USER.  That directory
         ;; is fully declarative: a key pasted into ~/.ssh/authorized_keys by
         ;; hand is NOT consulted, so minius.pub below is the whole allowlist.
         ;;
         ;; local-file resolves a relative path against the directory of the .scm
         ;; file it appears in, not the caller's cwd -- so this is
         ;; system/keys/minius.pub, and `guix system reconfigure' finds it the
         ;; same way from the repo root or from anywhere else.
         ;;
         ;; CAUTION when changing any of this: with passwords off and root off,
         ;; a wrong or stale minius.pub means no SSH login at all, and the only
         ;; remaining way in is the physical console.  Keep a console session
         ;; open across the reconfigure that first applies it, and verify the new
         ;; key from a SECOND connection before closing the one you have.
         (service openssh-service-type
                  (openssh-configuration
                   (permit-root-login #f)
                   (password-authentication? #f)
                   (authorized-keys
                    `(("durant" ,(local-file "keys/minius.pub"))))))

         ;; keyd, as a SYSTEM service.
         ;;
         ;; It cannot be a guix home service: keyd reads /dev/input/event* and
         ;; writes /dev/uinput, both root-only.  That is also why the Makefile's
         ;; `make setup-keyd' target refuses on Guix instead of symlinking a
         ;; user-profile binary into /usr/local/bin -- which does not exist here
         ;; anyway, any more than systemctl or /etc/systemd/system do.
         ;;
         ;; Guix packages keyd (2.6.0) but ships no keyd-service-type, so the
         ;; shepherd service is written out by hand.
         ;;
         ;; uinput is what keyd creates its virtual keyboard through.  Requiring
         ;; kernel-module-loader (one-shot, itself requiring udev) is what keeps
         ;; keyd from starting before the module is in.
         (service kernel-module-loader-service-type '("uinput"))

         (simple-service 'keyd-config etc-service-type
                         (list `("keyd/default.conf" ,%keyd-config)))

         (simple-service
          'keyd-daemon shepherd-root-service-type
          (list (shepherd-service
                 (provision '(keyd))
                 (requirement '(udev kernel-module-loader))
                 (documentation "keyd key remapping daemon.")
                 ;; keyd runs in the foreground -- the systemd unit this
                 ;; replaces was Type=simple -- so forkexec is correct.
                 (start #~(make-forkexec-constructor
                           (list #$(file-append keyd "/bin/keyd"))))
                 (stop #~(make-kill-destructor))
                 ;; Matches the old unit's Restart=always.  Shepherd throttles
                 ;; and then disables a service that respawns too fast, so a
                 ;; broken config cannot become a tight crash loop.
                 (respawn? #t)
                 ;; Auto-started, as of 2026-08-08.  This was #f through the
                 ;; first deploys, on purpose: keyd grabs the physical keyboard
                 ;; and re-emits through a virtual device, and if that goes
                 ;; wrong you have no console input, at boot, with no way to
                 ;; type a rollback.  This machine has already lost its internal
                 ;; keyboard once (the noapic/nolapic episode,
                 ;; docs/FRAMEWORK_STARTUP_HANG_FIX.md) and it is an i8042
                 ;; device either way.
                 ;;
                 ;; The config above has since run across many boots -- started
                 ;; by hand every time, which is what #f cost -- so the
                 ;; unproven-config case it guarded against no longer applies.
                 ;;
                 ;; Two things still catch a bad keyd, which is what makes #t
                 ;; affordable rather than merely convenient:
                 ;;
                 ;;   - (keyboard-layout "us") ensures standard evdev-to-keysym
                 ;;     mapping at the console so keyd's hardware swap is
                 ;;     effective (having ctrl:swapcaps active at both layers
                 ;;     caused a double-swap).
                 ;;   - GRUB still lists every previous generation, and this
                 ;;     service is the only difference between them.
                 ;;
                 ;; Changing %keyd-config is the case to be careful with now,
                 ;; not this flag: a bad edit there now takes effect at boot
                 ;; rather than when you choose to start it.  Test one with
                 ;; `sudo herd restart keyd' on a running system before
                 ;; reconfiguring.
                 (auto-start? #t))))

         ;; /dev/uinput, writable by the `input' group -- for espanso.
         ;;
         ;; The kernel creates this node crw------- root root, so group
         ;; membership alone buys nothing: espanso's DETECTOR reads
         ;; /dev/input/event* (the `input' group, granted on the account above)
         ;; but its INJECTOR writes to /dev/uinput, and that second half fails
         ;; independently with
         ;;
         ;;   Error: could not open uinput device
         ;;
         ;; Espanso's own advice on that line -- "this might be due to a recent
         ;; kernel update, please restart your PC so that the uinput module can
         ;; be loaded correctly" -- is a red herring here.  The module is loaded
         ;; and always has been: keyd requires it too, which is what the
         ;; kernel-module-loader entry below is for, and /proc/misc lists
         ;; uinput.  It is a permissions problem, not a module problem, and
         ;; rebooting for it is time spent on the wrong hypothesis.
         ;;
         ;; This is a SECOND privilege on top of the `input' group and worth
         ;; naming separately: read access to /dev/input lets a process see
         ;; every keystroke, while write access to /dev/uinput lets it SYNTHESISE
         ;; them into any application.  Together that is full keyboard control
         ;; for anything running as this user.  Accepted for the same reason --
         ;; injecting keystrokes is precisely what a text expander does, and the
         ;; alternative espanso suggests is running it as root.
         ;;
         ;; static_node= is what makes this apply to a node created by module
         ;; autoload rather than by a hotplug event, which is exactly how uinput
         ;; appears.  Without it the rule silently never matches.
         ;;
         ;; This EXTENDS the udev service %desktop-services already runs; it is
         ;; not a second instance, so it does not collide the way a duplicate
         ;; (service ...) form would.
         (simple-service
          'uinput-udev-rule udev-service-type
          (list (udev-rule
                 "90-uinput-input-group.rules"
                 "KERNEL==\"uinput\", GROUP=\"input\", MODE=\"0660\", OPTIONS+=\"static_node=uinput\"\n")))

         ;; tailscaled, as a SYSTEM service.
         ;;
         ;; Same "who can deploy decides" rule as keyd (system/README.md): a VPN
         ;; is arguably a user preference, but tailscaled opens /dev/net/tun,
         ;; rewrites the routing table and touches netfilter, so it cannot live
         ;; in `guix home' no matter who wants it.
         ;;
         ;; Guix ships no tailscale-service-type either, so the shepherd service
         ;; is written out by hand, transcribed from the tailscaled.service unit
         ;; inside upstream's own tarball.  Four things in that unit matter here
         ;; and are easy to lose in translation:
         ;;
         ;;   --state    without it the daemon defaults to a path under $HOME,
         ;;              which for a root daemon is nonsense; /var/lib/tailscale
         ;;              is what every distro package uses and what `tailscale
         ;;              up' documentation assumes.
         ;;   --socket   this is the CLI's compiled-in default, restated so that
         ;;              plain `tailscale status' works with no flags.  Change
         ;;              it here and every CLI invocation needs --socket too.
         ;;   --port     41641 is Tailscale's registered port.  0 (the binary's
         ;;              default) picks a random one each start, which still
         ;;              works but gives a NAT nothing stable to keep open.
         ;;   --cleanup  ExecStopPost in the unit, and the reason `stop' below
         ;;              is not a bare make-kill-destructor.  Killing tailscaled
         ;;              leaves its routes and netfilter rules installed; they
         ;;              then point at a tailscale0 device that no longer has a
         ;;              daemon behind it, so traffic to tailnet addresses is
         ;;              silently blackholed until the next boot.
         ;;
         ;; No kernel-module-loader entry for `tun': this kernel has CONFIG_TUN
         ;; built in (`modinfo tun' says "filename: (builtin)"), so /dev/net/tun
         ;; already exists at boot.  If a future kernel pin makes it a module,
         ;; add "tun" to the existing kernel-module-loader list above rather than
         ;; declaring a second instance of that service type -- duplicate
         ;; instances fail the reconfigure.
         ;;
         ;; PATH is set explicitly because make-forkexec-constructor's
         ;; #:environment-variables REPLACES the environment rather than adding
         ;; to it.  tailscaled prefers its netlink nftables backend, which needs
         ;; no binaries at all, but falls back to exec'ing iptables/ip on
         ;; kernels or configurations where that backend will not initialise --
         ;; and an empty PATH turns that fallback into an obscure failure well
         ;; after startup looked fine.  SSL_CERT_* likewise: a static Go binary
         ;; with no certificate path cannot TLS to the control plane, and Guix
         ;; puts the bundle somewhere Go does not guess.
         ;;
         ;; glibc's bin is on that PATH for `getent', which is how Tailscale
         ;; SSH finds the user's login shell (as far as can be told from
         ;; outside; confirm with ps after reconfiguring).  Without it tailscaled
         ;; falls back to /bin/sh (seen in ps as `be-child ssh --login-shell=/bin/sh'),
         ;; so a Tailscale SSH login got bash, never read .zshrc.starship, and
         ;; had no GPG_TTY: gpg signing failed with "Inappropriate ioctl for
         ;; device" (measured 2026-09-30).
         (simple-service 'tailscale-state activation-service-type
                         ;; Recreated on every boot and every reconfigure.
                         ;; 0700 on the state directory is not cosmetic: it
                         ;; holds tailscaled.state, which contains this node's
                         ;; private key.
                         #~(begin
                             (use-modules (guix build utils))
                             (mkdir-p "/var/lib/tailscale")
                             (chmod "/var/lib/tailscale" #o700)
                             (mkdir-p "/var/run/tailscale")
                             (chmod "/var/run/tailscale" #o755)))

         (simple-service
          'tailscaled shepherd-root-service-type
          (list (shepherd-service
                 (provision '(tailscaled))
                 ;; `networking' is NetworkManager here.  tailscaled survives
                 ;; starting before there is a route out -- it retries -- but
                 ;; ordering it after avoids a burst of failed control-plane
                 ;; connections in the log on every boot.
                 (requirement '(networking))
                 (documentation "Tailscale node agent.")
                 (start
                  #~(make-forkexec-constructor
                     (list #$(file-append tailscale-bin "/sbin/tailscaled")
                           "--state=/var/lib/tailscale/tailscaled.state"
                           "--socket=/var/run/tailscale/tailscaled.sock"
                           "--port=41641")
                     #:log-file "/var/log/tailscaled.log"
                     #:environment-variables
                     (list (string-append
                            "PATH="
                            #$(file-append iptables "/sbin") ":"
                            ;; The VARIABLE is `iproute'; the package it names
                            ;; is "iproute2".  `guix build iproute' fails and
                            ;; (file-append iproute2 ...) is unbound -- the two
                            ;; spellings are not interchangeable.
                            #$(file-append iproute "/sbin") ":"
                            #$(file-append glibc "/bin"))
                           "SSL_CERT_DIR=/etc/ssl/certs"
                           "SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt")))
                 (stop
                  #~(lambda (pid)
                      ((make-kill-destructor) pid)
                      ;; Best effort, and deliberately not fatal: --cleanup on a
                      ;; node that never came up exits non-zero, and a `stop'
                      ;; that throws leaves shepherd believing the service is
                      ;; still running.
                      (system* #$(file-append tailscale-bin "/sbin/tailscaled")
                               "--cleanup")
                      #f))
                 (respawn? #t)
                 ;; Unlike keyd, this one is safe to auto-start from the first
                 ;; deploy: the worst a broken tailscaled does is fail to join
                 ;; the tailnet.  It cannot cost you the console, and it cannot
                 ;; take out the WiFi this machine's only interface depends on
                 ;; -- tailscale0 is an additional interface, not a replacement.
                 (auto-start? #t))))

         ;; Tailscale SSH, declared rather than remembered.
         ;;
         ;; This machine is reachable over Tailscale SSH today, but ONLY because
         ;; somebody once ran `tailscale up --ssh' by hand.  That is a node
         ;; PREFERENCE, not a daemon flag -- tailscaled has no --ssh -- so it
         ;; lives in /var/lib/tailscale/tailscaled.state and in nothing this repo
         ;; tracks.  A rebuilt geeeks would therefore come up with no Tailscale
         ;; SSH and no hint in the config as to why, which is exactly the kind of
         ;; drift the openssh service above exists to avoid.
         ;;
         ;; One-shot, because setting a preference is not a daemon: shepherd runs
         ;; it once per boot, it converges, and it stays stopped.  Re-running it
         ;; is harmless; `set --ssh' on a node that already has it is a no-op,
         ;; which is what makes this safe to apply on every reconfigure.
         ;;
         ;; The retry loop is for ordering, not flakiness.  `requirement
         ;; (tailscaled)' guarantees the daemon was STARTED, not that it has
         ;; finished creating its socket, and the CLI talks to that socket -- so
         ;; a first attempt can lose the race on a cold boot.  Failure is
         ;; deliberately not fatal: Tailscale SSH is the convenience path, the
         ;; openssh service above is the one that must not silently depend on the
         ;; control plane being reachable.
         (simple-service
          'tailscale-ssh shepherd-root-service-type
          (list (shepherd-service
                 (provision '(tailscale-ssh))
                 (requirement '(tailscaled))
                 (documentation "Enable Tailscale SSH on this node.")
                 (one-shot? #t)
                 (start
                  #~(lambda _
                      (let loop ((tries 10))
                        (if (zero? (system* #$(file-append tailscale-bin "/bin/tailscale")
                                            "--socket=/var/run/tailscale/tailscaled.sock"
                                            "set" "--ssh"))
                            #t
                            (if (> tries 0)
                                (begin (sleep 2) (loop (- tries 1)))
                                ;; #t on purpose: see the note above about not
                                ;; failing the boot over the convenience path.
                                #t)))))
                 (auto-start? #t))))

         ;; The FHS dynamic loader, as one symlink.
         ;;
         ;; Guix has no /lib64, so a generic x86-64 Linux binary cannot be
         ;; exec'd at all: the kernel reads the ELF INTERP header, looks for
         ;; /lib64/ld-linux-x86-64.so.2, finds nothing, and the exec fails
         ;; before any of the program's own code runs.  The error surfaces as
         ;; a bare "No such file or directory" naming the binary that plainly
         ;; does exist, which is why it is worth annotating here.
         ;;
         ;; Claude Code's native build (~/.local/share/claude/versions/<v>) and
         ;; upstream Julia builds managed by juliaup (~/.julia/juliaup/julia-*/bin/julia)
         ;; are both such binaries (INTERP /lib64/ld-linux-x86-64.so.2, needing
         ;; libc/librt/libpthread/libdl/libm).
         ;;
         ;; Only the loader needs the symlink.  Guix's own ld.so has its store
         ;; library directory compiled in as the default search path, so the
         ;; libraries above resolve out of /gnu/store -- no /lib, no
         ;; LD_LIBRARY_PATH, no copies of glibc outside the store.  glibc >= 2.34
         ;; also keeps librt/libpthread/libdl as stubs, so binaries linked
         ;; against the pre-2.34 split still resolve.
         ;;
         ;; This is a general escape hatch, not a Claude-specific one: it makes
         ;; ANY generic Linux binary runnable, which is a deliberate loosening
         ;; of Guix's usual guarantee that nothing outside the store is
         ;; required.  Consistent with this platform already depending on
         ;; nonguix for firmware, but worth stating rather than smuggling in.
         ;;
         ;; Alternatives, both rejected for daily use:
         ;;   guix shell --container --emulate-fhs -- ...
         ;;       no system change, but wraps every single invocation
         ;;   patchelf --set-interpreter ...
         ;;       rewrites the binary in place, so Claude Code's auto-updater
         ;;       silently un-patches it on the next release
         (extra-special-file "/lib64/ld-linux-x86-64.so.2"
                             (file-append glibc "/lib/ld-linux-x86-64.so.2"))

         ;; The FHS ALSA config tree, for generic Linux binaries with a
         ;; statically linked libasound.
         ;;
         ;; Codex CLI's bundled voice helper (codex-voice-host) links alsa-lib
         ;; statically with its default /usr/share/alsa path baked in, and
         ;; Codex scrubs the helper's environment to a fixed allowlist in
         ;; child_environment() -- stripping ALSA_CONFIG_DIR -- so setting it
         ;; in .linux.zshenv cannot reach the helper.  Without /usr/share/alsa,
         ;; libasound fails to read alsa.conf (and therefore never reaches
         ;; /etc/asound.conf), enumerating 0 microphones and 0 speakers and
         ;; failing /voice with "voice audio devices could not open".
         ;;
         ;; Only /usr/share/alsa needs the symlink.  Guix's alsa-service
         ;; writes /etc/asound.conf with explicit /gnu/store paths for
         ;; libasound_module_{pcm,ctl}_pulse.so (whose RUNPATH resolves
         ;; libpulse out of the store), so once alsa.conf loads
         ;; /etc/asound.conf the PulseAudio plugin works without a
         ;; /usr/lib/alsa-lib shim.
         ;;
         ;; Same category as the /lib64 loader shim above: a narrow FHS
         ;; compatibility symlink for prebuilt Linux binaries.
         (extra-special-file "/usr/share/alsa"
                             (file-append alsa-lib "/share/alsa")))
   (modify-services %desktop-services                               ;[session]
     ;; elogind: do not suspend on a lid close while plugged in, and never
     ;; act on idle.
     ;;
     ;; Both fields land in /etc/elogind/logind.conf as HandleLidSwitchExternalPower
     ;; and IdleAction.  Only the first is an actual change:
     ;;
     ;;   handle-lid-switch-external-power  defaults to 'suspend, so closing the
     ;;                                     lid on AC suspends the machine.  This
     ;;                                     is the behaviour being turned off --
     ;;                                     lid closed on external power now means
     ;;                                     "screen off, keep running", which is
     ;;                                     what a docked/external-display session
     ;;                                     and any long build or `guix pull' want.
     ;;   idle-action                       already defaults to 'ignore.  It is
     ;;                                     written out anyway so the intent is
     ;;                                     visible here rather than inherited
     ;;                                     silently, and so an upstream default
     ;;                                     flip cannot change this machine.
     ;;
     ;; handle-lid-switch (on battery) is deliberately NOT touched: it keeps its
     ;; 'suspend default, so closing the lid unplugged still suspends rather than
     ;; cooking the laptop in a bag.
     ;;
     ;; Caveat worth knowing before debugging this: under GNOME,
     ;; gnome-settings-daemon takes an elogind inhibitor lock on the lid switch
     ;; and handles the event itself, so GNOME's own power settings can still win
     ;; over this.  These settings are what applies on a bare TTY session (the
     ;; EWM trial, docs/EWM_TRIAL_PLAN.md) and whenever nothing holds an inhibitor.
     (elogind-service-type
      config => (elogind-configuration
                 (inherit config)
                 (handle-lid-switch-external-power 'ignore)
                 (idle-action 'ignore)))
     ;; Readable console font on high-DPI panel (Framework 13, 2880x1920).
     ;; Use Terminus Powerline 32px font across all virtual terminals.
     (console-font-service-type
      config => (map (lambda (tty+font)
                       (cons (car tty+font)
                             (local-file "fonts/ter-powerline-v32n.psf.gz"
                                         "ter-powerline-v32n.psf.gz")))
                     config))
     (guix-service-type
      config => (guix-configuration
                 (inherit config)
                 (channels %system-channels)
                 (substitute-urls
                  (cons "https://substitutes.nonguix.org"
                        %default-substitute-urls))
                 (authorized-keys
                  (cons %nonguix-signing-key
                        %default-authorized-guix-keys))))))))
