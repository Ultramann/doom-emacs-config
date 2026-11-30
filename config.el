;;; $DOOMDIR/config.el -*- lexical-binding: t; -*-

;; ——————————————————————————————————————————————————————————————————
;; Basics
;; ——————————————————————————————————————————————————————————————————

;; Must be set before nerd-icons theme loads (treemacs icon alignment)
(defvar treemacs-nerd-icons-tab " ")

(add-to-list 'custom-theme-load-path (expand-file-name "~/.config/doom/"))
(setq doom-theme 'boss)
(setq doom-font (font-spec :family "Menlo" :size 13)
      doom-font-increment 1)
(setq default-directory "~/.config/doom/")
(setq org-directory "~/org/")
(setq org-hide-emphasis-markers t)
(global-visual-line-mode 1)
(setq line-move-visual nil)
;; Disable trackpad pinch and ctrl-scroll text scaling
(global-unset-key [pinch])
(global-set-key [C-wheel-up] #'ignore)
(global-set-key [C-wheel-down] #'ignore)
(global-set-key [C-mouse-4] #'ignore)
(global-set-key [C-mouse-5] #'ignore)
(setq max-mini-window-height 1)
(setq eldoc-echo-area-use-multiline-p 1)
;; Text modes otherwise add `ispell-completion-at-point', which `corfu-auto'
;; then runs on every keystroke: a `look' over the 236k-word system dictionary
;; returning thousands of candidates per word prefix.
(setq text-mode-ispell-word-completion nil)
(setq projectile-auto-discover nil)
(setq projectile-enable-caching nil)
(defadvice! cmg/projectile-ensure-marker-a (orig-fn &rest args)
  "Create a .projectile file if the directory has no project marker."
  :around #'projectile-add-known-project
  (let ((dir (expand-file-name (car args))))
    (unless (cl-some (lambda (f) (file-exists-p (expand-file-name f dir)))
                     '(".git" ".hg" ".svn" ".projectile" "Makefile" "package.json"))
      (write-region "" nil (expand-file-name ".projectile" dir) nil 'silent))
    (apply orig-fn args)))

(defvar cmg/sidebar-width 100
  "The default width for all sidebar windows (Terminals, Claude, etc).")
;; Declare dynamic var for lexical-binding compatibility
(defvar vterm-shell)

;; ——————————————————————————————————————————————————————————————————
;; Core Functions
;; Utility functions used throughout the config — must be defined early.
(defun cmg/workspace-name ()
  "Return the current workspace name for terminal prefixing."
  (if (bound-and-true-p persp-mode)
      (+workspace-current-name)
    (file-name-nondirectory
     (directory-file-name (or (doom-project-root) default-directory)))))

;; — Sidebar API —
;; All sidebar window detection goes through these functions.
;; Buffer name is authoritative (never lost). Window params are fast but can be
;; lost on workspace restore — self-healed on detection.

(defun cmg/set-sidebar-window-params (win)
  "Set window parameters on WIN to protect it like treemacs."
  (set-window-parameter win 'side-drawer t)
  (set-window-parameter win 'no-delete-other-windows t)
  (set-window-parameter win 'no-other-window t))

(defun cmg/clear-sidebar-window-params (win)
  "Strip sidebar protection params from WIN and undedicate it.
Demotes a window that once held a sidebar buffer but now shows a main
buffer, so a dashboard or file buffer trapped in a former sidebar window
is treated as a main window again — never starved to the sidebar width by
`cmg/enforce-sidebar-width', and never left dedicated to block `display-buffer'."
  (set-window-parameter win 'side-drawer nil)
  (set-window-parameter win 'no-delete-other-windows nil)
  (set-window-parameter win 'no-other-window nil)
  (set-window-dedicated-p win nil))

(defun cmg/sidebar-window-p (win)
  "Return non-nil if WIN is a sidebar window (top or bottom).
Buffer name is authoritative in BOTH directions.  A window showing a
sidebar buffer IS a sidebar — heal any params lost on workspace restore.
A window showing a non-sidebar buffer is NOT — clear a stale `side-drawer'
param left over from a previous sidebar buffer, so it self-heals to main."
  (cond
   ((cmg/sidebar-buffer-p (window-buffer win))
    (cmg/set-sidebar-window-params win)
    t)
   ((window-parameter win 'side-drawer)
    (cmg/clear-sidebar-window-params win)
    nil)))

(defun cmg/sidebar-top-window ()
  "Return the top sidebar window, or nil."
  (cl-find-if (lambda (w) (and (cmg/sidebar-window-p w)
                               (not (window-parameter w 'side-drawer-bottom))
                               (not (buffer-local-value 'cmg/bottom-terminal (window-buffer w)))))
              (window-list)))

(defun cmg/sidebar-bottom-window-p (win)
  "Return non-nil if WIN is the bottom sidebar pane.
Checks the window param first, falls back to the durable buffer-local
`cmg/bottom-terminal', and self-heals the param.  The `side-drawer-bottom'
window parameter is lost on workspace/perspective restore, but the
buffer-local variable survives — so trust it and repair the param."
  (or (window-parameter win 'side-drawer-bottom)
      (when (buffer-local-value 'cmg/bottom-terminal (window-buffer win))
        (set-window-parameter win 'side-drawer-bottom t)
        t)))

(defun cmg/sidebar-bottom-window ()
  "Return the bottom sidebar window, or nil."
  (cl-find-if #'cmg/sidebar-bottom-window-p (window-list)))

(defun cmg/main-windows ()
  "Return list of non-sidebar, non-treemacs, non-minibuffer windows."
  (cl-remove-if
   (lambda (w)
     (or (cmg/sidebar-window-p w)
         (and (fboundp 'treemacs-get-local-window)
              (eq w (treemacs-get-local-window)))
         (minibufferp (window-buffer w))))
   (window-list)))

(defun cmg/last-main-window-p ()
  "Return non-nil if there is only one main window left."
  (<= (length (cmg/main-windows)) 1))

(defun cmg/get-or-create-sidebar-window ()
  "Return the top sidebar window, creating one if none exists.
Undedicates the window so a new buffer can be displayed in it."
  (let ((win (cmg/sidebar-top-window)))
    (if (and win (window-live-p win))
        (set-window-dedicated-p win nil)
      (setq win (split-window (frame-root-window) (- cmg/sidebar-width) 'right))
      (cmg/set-sidebar-window-params win))
    (select-window win)
    win))

(defun cmg/project-root ()
  "Return the current workspace's project root reliably.
Uses the workspace parameter set by +workspaces-switch-to-project-h,
falling back to doom-project-root and default-directory."
  (or (and (bound-and-true-p persp-mode)
           (persp-parameter '+workspace-project))
      (doom-project-root)
      default-directory))

(defun cmg/terminal-display-name (buf)
  "Return the display name of BUF (strip workspace prefix)."
  (let ((name (if (bufferp buf) (buffer-name buf) buf)))
    (cond ((string-match "^\\*deadgrep " name) "Search")
          ((string-match "^[^:]+:\\(.*\\)" name) (match-string 1 name))
          (t name))))

(defun cmg/terminal-buffer-name (display-name)
  "Return the full buffer name for DISPLAY-NAME in the current workspace."
  (format "%s:%s" (cmg/workspace-name) display-name))

(defun cmg/sidebar-buffer-p (buf)
  "Return non-nil if BUF is any sidebar buffer (any workspace)."
  (let ((name (buffer-name buf)))
    (or (string-match-p "^[^:]+:Term:" name)
        (string-match-p "^[^:]+:Claude$" name)
        (string-match-p "^\\*deadgrep " name))))

(defun cmg/foreign-sidebar-buffer-p (buf)
  "Return non-nil if BUF is a Term/Claude sidebar buffer owned by another workspace.
Used as a filter in `persp-add-buffer-on-after-change-major-mode-filter-functions'
so Doom's `+workspaces-add-current-buffer-h' never adopts a foreign-workspace
sidebar buffer into the current perspective.  Deadgrep buffers (no `{ws}:' prefix)
are intentionally excluded — they are matched to a workspace by project root."
  (let ((name (buffer-name buf)))
    (and (string-match-p "^[^:]+:\\(Term:\\|Claude$\\)" name)
         (not (string-prefix-p (concat (cmg/workspace-name) ":") name)))))

(with-eval-after-load 'persp-mode
  (add-to-list 'persp-add-buffer-on-after-change-major-mode-filter-functions
               #'cmg/foreign-sidebar-buffer-p))

(defun cmg/kill-sidebar-buffer (buf)
  "Kill BUF unconditionally, defeating persp-mode's multi-perspective kill guard.
Un-dedicates every window showing BUF, kills its process, removes BUF from ALL
perspectives (suppressing persp's window-swap so dedicated sidebar windows do not
error), then kills it.  Safe whether BUF is in zero, one, or many perspectives.
Uses `persp--remove-buffer-2' exactly as persp-mode itself does (persp-mode.el
calls it with a nil first arg to remove from all perspectives)."
  (when (buffer-live-p buf)
    (dolist (win (get-buffer-window-list buf nil t))
      (set-window-dedicated-p win nil))
    (when-let ((proc (get-buffer-process buf)))
      (set-process-query-on-exit-flag proc nil)
      (delete-process proc))
    (when (bound-and-true-p persp-mode)
      (let (persp-when-remove-buffer-switch-to-other-buffer)
        (persp--remove-buffer-2 nil buf)))
    (kill-buffer buf)))

(defun cmg/workspace-sidebar-buffers ()
  "Return sidebar buffers belonging to the current workspace."
  (let ((prefix (concat (cmg/workspace-name) ":")))
    (cl-remove-if-not
     (lambda (buf)
       (and (buffer-live-p buf)
            (cmg/sidebar-buffer-p buf)
            (or (string-prefix-p prefix (buffer-name buf))
                (and (string-match-p "^\\*deadgrep " (buffer-name buf))
                     (with-current-buffer buf
                       (string-prefix-p (or (cmg/project-root) "") default-directory))))))
     (buffer-list))))

(defun cmg/kill-workspace-buffers ()
  "Kill all file-visiting buffers in the current workspace, then show dashboard."
  (interactive)
  (let ((bufs (cl-remove-if-not #'buffer-file-name (persp-buffer-list))))
    (mapc #'kill-buffer bufs)
    (+dashboard/open (selected-frame))
    (message "Killed %d buffer%s" (length bufs) (if (= (length bufs) 1) "" "s"))))

;; Must be defined before doom-after-init-hook (startup) because
;; the hook fires while config.el is still loading via Doom's init sequence.
(defun cmg/create-sidebar-terminal (&optional project-dir)
  "Create a new terminal buffer in the sidebar.
PROJECT-DIR overrides the terminal's working directory."
  (let* ((ws (cmg/workspace-name))
         (buf (generate-new-buffer (format "%s:Term:new" ws)))
         (win (cmg/get-or-create-sidebar-window)))
    (switch-to-buffer buf)
    (set-window-fringes win 15 0)
    (with-current-buffer buf
      (setq default-directory (or project-dir (cmg/project-root))))
    (vterm-mode)
    (when (bound-and-true-p persp-mode)
      (persp-add-buffer buf))
    (cmg/reindex-terminals)))

;; ——————————————————————————————————————————————————————————————————
;; Windows
;; ——————————————————————————————————————————————————————————————————

(defun cmg/consolidate-windows ()
  "Close all other main windows, keeping the current one and sidebars."
  (interactive)
  (let ((keep (selected-window)))
    (dolist (win (cmg/main-windows))
      (unless (eq win keep)
        (delete-window win)))))

(defun cmg/vterm-here ()
  "Open a vterm in the current window area, sized to sidebar width."
  (interactive)
  (let* ((main-wins (cmg/main-windows))
         (win (cond
               ;; Two+ splits: use the rightmost main window
               ((>= (length main-wins) 2)
                (car (sort (copy-sequence main-wins)
                           (lambda (a b) (> (window-left-column a) (window-left-column b))))))
               ;; One window, wide enough: split and use right
               ((>= (window-width (car main-wins)) 160)
                (let ((right (split-window (car main-wins)
                                          (- (window-width (car main-wins)) cmg/sidebar-width)
                                          'right)))
                  right))
               ;; One window, narrow: use it
               (t (car main-wins)))))
    (select-window win)
    ;; Resize to sidebar width if there are other main windows
    (when (> (length (window-list)) 1)
      (ignore-errors
        (window-resize win (- cmg/sidebar-width (window-width win)) t)))
    (+vterm/here nil)))

(setq display-line-numbers-width 2)
(setq display-line-numbers-type 'relative)
(setq auto-revert-interval 1)
(global-auto-revert-mode 1)
(setq initial-frame-alist '((fullscreen . fullboth) (vertical-scroll-bars . nil) (horizontal-scroll-bars . nil)))
;; Enable line numbers and hl-line for fundamental-mode (Doom only enables for prog/text modes)
(add-hook 'fundamental-mode-hook #'display-line-numbers-mode)
(add-hook 'fundamental-mode-hook #'hl-line-mode)

;; Disable hl-line and code block backgrounds in visual mode (selection highlight is enough)
(defvar-local cmg/block-face-remap-cookies nil)
(defun cmg/visual-state-entry-h ()
  (hl-line-mode -1)
  (let ((bg (doom-color 'base1)))
    (dolist (face '(org-block org-block-begin-line org-block-end-line markdown-code-face markdown-pre-face))
      (when (facep face)
        (push (face-remap-add-relative face :background bg)
              cmg/block-face-remap-cookies)))))
(defun cmg/visual-state-exit-h ()
  (hl-line-mode 1)
  (dolist (cookie cmg/block-face-remap-cookies)
    (face-remap-remove-relative cookie))
  (setq-local cmg/block-face-remap-cookies nil))
(add-hook 'evil-visual-state-entry-hook #'cmg/visual-state-entry-h)
(add-hook 'evil-visual-state-exit-hook #'cmg/visual-state-exit-h)

;; Lock sidebar width on frame resize
(defun cmg/enforce-sidebar-width (&rest _)
  "Ensure the sidebar window stays at cmg/sidebar-width columns."
  (when-let ((win (cmg/sidebar-top-window)))
    (let ((delta (- cmg/sidebar-width (window-total-width win))))
      (unless (zerop delta)
        (with-selected-window win
          (window-resize win delta t))))))

(add-hook 'window-size-change-functions #'cmg/enforce-sidebar-width)
(setq default-frame-alist '((fullscreen . fullboth) (vertical-scroll-bars . nil) (horizontal-scroll-bars . nil)))

;; Shift-Enter in vertico opens file in other split
(defvar cmg/open-in-other-window nil)
(after! vertico
  (define-key vertico-map (kbd "S-<return>")
              (lambda () (interactive)
                (setq cmg/open-in-other-window t)
                (vertico-exit)))
  (define-key vertico-map (kbd "C-<return>") #'vertico-exit))

(defadvice! +open-in-other-window-a (fn file &rest args)
  :around #'find-file
  (if cmg/open-in-other-window
      (let* ((_ (setq cmg/open-in-other-window nil))
             (origin (or (minibuffer-selected-window) (selected-window)))
             (non-sidebar-wins (cmg/main-windows))
             (other-win (cl-find-if (lambda (w) (not (eq w origin)))
                                    non-sidebar-wins))
             (target (or other-win
                         (split-window origin nil 'right))))
        (select-window target)
        (apply fn file args))
    (apply fn file args)))

;; ——————————————————————————————————————————————————————————————————
;; Keybindings
;; ——————————————————————————————————————————————————————————————————

;; Window navigation
(map! "C-h" #'evil-window-left
      "C-j" #'evil-window-down
      "C-k" #'evil-window-up
      "C-l" #'evil-window-right
      "C-t" nil)  ; unbind workspace-new

(map! :n "g x" #'browse-url-at-point
      :n "g e" #'flycheck-next-error
      :n "g E" #'flycheck-previous-error)
(after! eglot
  (map! :map eglot-mode-map :n "g r" #'+lookup/references))

;; ——————————————————————————————————————————————————————————————————
;; Dashboard
;; ——————————————————————————————————————————————————————————————————
(defun cmg/dashboard-ascii-banner ()
  "Project header as the dashboard banner."
  (let* ((project-root (cmg/project-root))
         (project-name (file-name-nondirectory (directory-file-name project-root)))
         (git-branch (string-trim
                      (shell-command-to-string
                       (format "git -C %s rev-parse --abbrev-ref HEAD 2>/dev/null"
                               (shell-quote-argument project-root))))))
    (string-join
     (delq nil
           (list ""
                 (propertize project-name 'face '(:height 1.8 :weight bold))
                 (propertize (abbreviate-file-name project-root) 'face `(:foreground ,(doom-color 'base5)))
                 (when (and git-branch (not (string-empty-p git-branch)))
                   (propertize (format "branch: %s" git-branch) 'face `(:foreground ,(doom-color 'bright-blue))))
                 ""))
     "\n")))

(setq +dashboard-ascii-banner-fn #'cmg/dashboard-ascii-banner)
(setq fancy-splash-image "none")
(setq +dashboard-pwd-policy 'last-project)
;; Replace menu sections with our keybindings
(setq +dashboard-menu-sections
      '(("Find file"
         :icon (nerd-icons-faicon "nf-fa-file_text" :face '+dashboard-menu-title)
         :action find-file
         :key "SPC .  ")
        ("Project files"
         :icon (nerd-icons-octicon "nf-oct-briefcase" :face '+dashboard-menu-title)
         :action projectile-find-file
         :key "SPC p f")
        ("Magit status"
         :icon (nerd-icons-octicon "nf-oct-git_branch" :face '+dashboard-menu-title)
         :action cmg/magit-status
         :key "SPC g g")
        ("Open Claude"
         :icon (nerd-icons-mdicon "nf-md-brain" :face '+dashboard-menu-title)
         :action cmg/open-claude-sidebar
         :key "SPC l c")
        ("Toggle terminal"
         :icon (nerd-icons-octicon "nf-oct-terminal" :face '+dashboard-menu-title)
         :action cmg/toggle-terminal-sidebar
         :key "SPC o t")))

;; Remove footer and loaded widgets
(remove-hook '+dashboard-functions #'+dashboard-widget-loaded)
(remove-hook '+dashboard-functions #'+dashboard-widget-footer)

(defun cmg/refresh-dashboard (&optional dir)
  "Update the dashboard to reflect DIR or the current workspace's project."
  (when-let ((buf (get-buffer +dashboard-name)))
    (let ((project-dir (or dir (cmg/project-root))))
      (with-current-buffer buf
        (setq-local default-directory project-dir))
      (setq +dashboard-pwd-policy project-dir)
      ;; Set the persp parameter that +dashboard-reload reads internally
      (when (bound-and-true-p persp-mode)
        (set-persp-parameter 'last-project-root project-dir))
      (+dashboard-reload t))))

;; Hide hl-line in dashboard
(defun cmg/dashboard-mode-h ()
  (face-remap-add-relative 'hl-line :background (doom-color 'bg)))
(add-hook '+dashboard-mode-hook #'cmg/dashboard-mode-h)

(defun cmg/project-layout (&optional dir)
  "Set up the default 3-pane layout: treemacs | dashboard | terminal.
Skips if the current workspace already has sidebar buffers."
  (interactive)
  (let ((project-dir (or dir (cmg/project-root) default-directory)))
    (unless (cmg/workspace-sidebar-buffers)
      ;; Suppress doom-switch-buffer-hook during layout setup to prevent
      ;; +dashboard-reload-maybe-h from rendering with stale data
      (let ((doom-switch-buffer-hook nil))
        ;; Undedicate all windows so delete-other-windows can clean up
        (dolist (win (window-list))
          (set-window-dedicated-p win nil))
        ;; Ignore window parameters too, so a sidebar window never survives the
        ;; wipe and take the dashboard (see cmg/delete-other-windows-a).
        (let ((ignore-window-parameters t))
          (delete-other-windows))
        (switch-to-buffer (doom-fallback-buffer))
        (setq default-directory project-dir)
        (cmg/create-sidebar-terminal project-dir)
        (windmove-left))
      ;; One clean reload with the correct project
      (cmg/refresh-dashboard project-dir))))

;; ——————————————————————————————————————————————————————————————————
;; Workspaces
;; ——————————————————————————————————————————————————————————————————

(after! persp-mode
  ;; WORKAROUND (2026-07-08): reload workspace autoloads after persp-mode's
  ;; cl-defstruct defines setf accessors. Doom froze persp-mode at an old version
  ;; but workspace code references new API. See doomemacs/core#8454.
  ;; Remove this and test SPC p p after future doom upgrades.
  (load (expand-file-name "sources/doom+/modules/ui/workspaces/autoload/workspaces.el" doom-emacs-dir) nil t)
  (setq +workspaces-switch-project-function #'cmg/project-layout)
  ;; Undedicate all windows before killing workspace to prevent errors
  (advice-add 'persp-kill :before
              (lambda (&rest _)
                (dolist (win (window-list))
                  (set-window-dedicated-p win nil))))
  ;; Save last workspace project on quit, restore on startup
  (setq persp-auto-save-opt 0          ; don't auto-save full workspace state
        persp-auto-resume-time -1)     ; don't auto-restore
  ;; Remove numbers from workspace tab display
  (defadvice! +workspace-tabline-no-numbers-a ()
    :override #'+workspace--tabline
    (let* ((current-name (+workspace-current-name))
           (names (+workspace-list-names)))
      (mapconcat
       #'identity
       (cl-loop for name in names
                collect
                (propertize (format " %s " name)
                            'face (if (equal current-name name)
                                      '+workspace-tab-selected-face
                                    '+workspace-tab-face)))
       " ")))
  ;; Don't try to save winner-mode ring data per workspace (too complex to serialize)
  (setq persp-not-persp-minor-modes-to-persist
        (cons 'winner-mode (bound-and-true-p persp-not-persp-minor-modes-to-persist)))
  ;; Only refresh dashboard for workspaces that already have a project set.
  ;; New workspaces get their dashboard refreshed by cmg/project-layout instead.
  (defun cmg/persp-activated-h (_)
    (when (persp-parameter '+workspace-project)
      (cmg/refresh-dashboard)
      ;; Recreate terminal sidebar if workspace was restored without one
      (unless (cmg/workspace-sidebar-buffers)
        (run-with-idle-timer 0.3 nil
          (lambda ()
            (when (and (persp-parameter '+workspace-project)
                       (not (cmg/workspace-sidebar-buffers)))
              (save-selected-window
                (cmg/create-sidebar-terminal
                 (persp-parameter '+workspace-project)))))))
      ;; Force vterm resize after workspace switch
      (dolist (win (window-list))
        (when (with-current-buffer (window-buffer win)
                (derived-mode-p 'vterm-mode))
          (with-selected-window win
            (vterm--window-adjust-process-window-size
             (get-buffer-process (current-buffer))
             (list win)))))))
  (add-hook 'persp-activated-functions #'cmg/persp-activated-h)

  ;; Self-heal cross-workspace sidebar leaks: a `{ws}:Term:'/`{ws}:Claude' buffer
  ;; is workspace-private, so strip it from any perspective it does not own.  This
  ;; cleans leaks already saved in a persp session (restored on startup) as well as
  ;; any that slip past the `cmg/foreign-sidebar-buffer-p' filter.  Runs on switch.
  (defun cmg/enforce-sidebar-persp-isolation (&rest _)
    (when (bound-and-true-p persp-mode)
      (dolist (buf (buffer-list))
        (let ((name (buffer-name buf)))
          (when (string-match "^\\([^:]+\\):\\(Term:\\|Claude$\\)" name)
            (let ((owner (match-string 1 name)))
              (maphash
               (lambda (pname persp)
                 (when (and persp
                            (not (equal pname owner))
                            (memq buf (persp-buffers persp)))
                   (let (persp-autokill-buffer-on-remove
                         persp-when-remove-buffer-switch-to-other-buffer)
                     (persp--remove-buffer-2 persp buf))))
               *persp-hash*)))))))
  (add-hook 'persp-activated-functions #'cmg/enforce-sidebar-persp-isolation)

  ;; Filter vterm buffers from persp save (they can't be serialized)
  (setq persp-filter-save-buffers-functions
        (list (lambda (buf) (with-current-buffer buf
                              (derived-mode-p 'vterm-mode)))))
)

(defvar cmg/last-project-file
  (expand-file-name "last-project" doom-cache-dir)
  "File storing the last active project path.")

(defun cmg/save-last-project ()
  "Save the current workspace's project to disk."
  (when-let ((project (persp-parameter '+workspace-project)))
    (with-temp-file cmg/last-project-file
      (insert project))))

(add-hook 'kill-emacs-hook #'cmg/save-last-project)

;; Shrink the startup font so the 90-col sidebar stays <= half the frame.
;; A fullscreen frame keeps its pixel size, so a smaller font adds columns.
(defun cmg/fit-font-to-frame ()
  "Shrink `doom-font' (floor size 10) until the sidebar terminal is <= half the frame."
  (while (and (> (font-get doom-font :size) 10)
              (< (frame-width) (* 2 cmg/sidebar-width)))
    (font-put doom-font :size (- (font-get doom-font :size) doom-font-increment))
    (set-frame-font doom-font t)
    (redisplay t)))

;; Startup: restore workspace immediately, defer terminal until frame is sized
(defvar cmg/startup-dir nil)
(defun cmg/doom-after-init-h ()
  (let* ((last-project (when (file-exists-p cmg/last-project-file)
                         (string-trim (with-temp-buffer
                                        (insert-file-contents cmg/last-project-file)
                                        (buffer-string))))))
    (setq cmg/startup-dir (if (and last-project
                                   (file-directory-p last-project)
                                   (not (string= last-project "~/.config/doom/")))
                             last-project
                           "~/.config/doom/"))
    (setq default-directory cmg/startup-dir)
    ;; Defer rename + dashboard + terminal until persp-mode is fully initialized
    (run-with-idle-timer 0.1 nil
      (lambda ()
        (when (bound-and-true-p persp-mode)
          (+workspace-rename "main"
                             (file-name-nondirectory
                              (directory-file-name cmg/startup-dir)))
          (set-persp-parameter '+workspace-project cmg/startup-dir))
        (cmg/refresh-dashboard cmg/startup-dir)
        ;; Wait for fullscreen frame before creating terminal
        (defun cmg/startup-create-terminal (&optional _frame)
          (when (and (not (cmg/workspace-sidebar-buffers))
                     (> (frame-width) (+ cmg/sidebar-width 40)))
            (cmg/fit-font-to-frame)
            (cmg/create-sidebar-terminal cmg/startup-dir)
            (windmove-left)
            (remove-hook 'window-size-change-functions #'cmg/startup-create-terminal)))
        (if (> (frame-width) (+ cmg/sidebar-width 40))
            (cmg/startup-create-terminal)
          (add-hook 'window-size-change-functions #'cmg/startup-create-terminal))))))
(add-hook 'doom-after-init-hook #'cmg/doom-after-init-h 100)

;; ——————————————————————————————————————————————————————————————————
;; Buffers
;; Ex commands: context-aware :q/:wq/:q!/:qa/:wqa
;; ——————————————————————————————————————————————————————————————————

(evil-ex-define-cmd "q" (lambda ()
                          (interactive)
                          (cond
                           ;; Commit message: abort
                           ((bound-and-true-p with-editor-mode)
                            (with-editor-cancel nil)
                            (run-at-time "0.1 sec" nil (lambda () (message nil))))
                           ;; Treemacs: do nothing
                           ((derived-mode-p 'treemacs-mode) nil)
                           ;; Bottom terminal: kill buffer and delete the split
                           ((bound-and-true-p cmg/bottom-terminal)
                            (let ((buf (current-buffer))
                                  (win (selected-window))
                                  (top (cmg/sidebar-top-window)))
                              (set-window-dedicated-p win nil)
                              (setq cmg/sidebar-saved-top-height nil)
                              (delete-window win)
                              (cmg/kill-sidebar-buffer buf)
                              (when (and top (window-live-p top))
                                (select-window top))))
                           ;; Sidebar buffer: kill and switch to next sidebar tab
                           ((cmg/sidebar-buffer-p (current-buffer))
                            (let ((buf (current-buffer))
                                  (others (remove (current-buffer) (cmg/workspace-sidebar-buffers))))
                              (when others
                                (set-window-dedicated-p (selected-window) nil)
                                (switch-to-buffer (car others)))
                              (cmg/kill-sidebar-buffer buf)))
                           ;; Everything else
                           (t
                            (kill-current-buffer)
                            (cond
                             ;; Multiple main windows and showing duplicate/non-real: close split
                             ((and (not (cmg/last-main-window-p))
                                   (or (cmg/sidebar-buffer-p (current-buffer))
                                       (not (doom-real-buffer-p (current-buffer)))
                                       (cl-find-if (lambda (w)
                                                     (and (not (eq w (selected-window)))
                                                          (eq (window-buffer w) (current-buffer))))
                                                   (cmg/main-windows))))
                              (delete-window)
                              (cmg/enforce-sidebar-width))
                             ;; Last main window showing non-real buffer: show dashboard
                             ((or (cmg/sidebar-buffer-p (current-buffer))
                                  (not (doom-real-buffer-p (current-buffer))))
                              (switch-to-buffer (doom-fallback-buffer))
                              (cmg/enforce-sidebar-width)))))))
(evil-ex-define-cmd "wq" (lambda ()
                          (interactive)
                          (if (bound-and-true-p with-editor-mode)
                              (with-editor-finish nil)
                            (save-buffer)
                            (kill-current-buffer))))
(evil-ex-define-cmd "q!" (lambda ()
                           (interactive)
                           (if (bound-and-true-p with-editor-mode)
                               (with-editor-cancel nil)
                             (set-buffer-modified-p nil)
                             (kill-current-buffer))))
(evil-ex-define-cmd "Q" 'evil-quit)
(evil-ex-define-cmd "qa[ll]" (lambda ()
                               (interactive)
                               (when (bound-and-true-p with-editor-mode)
                                 (with-editor-cancel nil))
                               (evil-quit-all)))
(evil-ex-define-cmd "wqa[ll]" (lambda ()
                                (interactive)
                                (if (bound-and-true-p with-editor-mode)
                                    (with-editor-finish nil)
                                  (evil-save-and-quit))))

;; ——————————————————————————————————————————————————————————————————
;; Git
;; ——————————————————————————————————————————————————————————————————
(defun cmg/git-blame-line ()
  "Show git blame info for the current line in the minibuffer with PR link."
  (interactive)
  (let* ((line (line-number-at-pos))
         (file (buffer-file-name))
         (result (string-trim
                  (shell-command-to-string
                   (format "git blame -L %d,%d --porcelain %s 2>/dev/null"
                           line line (shell-quote-argument file))))))
    (if (string-empty-p result)
        (message "No blame info available")
      (let* ((commit (when (string-match "^\\([0-9a-f]+\\) " result) (match-string 1 result)))
             (author (when (string-match "^author \\(.*\\)$" result) (match-string 1 result)))
             (date (when (string-match "^author-time \\([0-9]+\\)" result)
                     (format-time-string "%Y-%m-%d" (seconds-to-time (string-to-number (match-string 1 result))))))
             (summary (when (string-match "^summary \\(.*\\)$" result) (match-string 1 result)))
             (pr-num (when (and summary (string-match "(#\\([0-9]+\\))" summary))
                       (match-string 1 summary)))
             (remote-url (string-trim (shell-command-to-string "git remote get-url origin 2>/dev/null")))
             (repo (when (string-match "github\\.com[:/]\\(.+?\\)\\(\\.git\\)?$" remote-url)
                     (match-string 1 remote-url)))
             (pr-url (when (and pr-num repo) (format "https://github.com/%s/pull/%s" repo pr-num)))
             (short-hash (when commit (substring commit 0 (min 8 (length commit))))))
        (message "%s  %s  %s  %s%s"
                 (propertize (or short-hash "?") 'face `(:foreground ,(doom-color 'fg)))
                 (propertize (or author "?") 'face `(:foreground ,(doom-color 'blue)))
                 (propertize (or date "?") 'face `(:foreground ,(doom-color 'yellow)))
                 (or summary "?")
                 (if pr-url
                     (format "  [%s — RET to open]"
                             (propertize (format "PR #%s" pr-num)
                                         'face `(:foreground ,(doom-color 'bright-blue))))
                   ""))
        (when pr-url
          (when (eq (read-key) ?\r)
            (browse-url pr-url)))))))

;; Remote URL helpers
(defun cmg/browse-at-remote-kill-symbolic ()
  "Copy remote URL using branch name instead of commit hash."
  (interactive)
  (let ((browse-at-remote-prefer-symbolic t))
    (call-interactively #'+vc/browse-at-remote-kill)))

(defun cmg/browse-at-remote-symbolic ()
  "Open remote URL using branch name instead of commit hash."
  (interactive)
  (let ((browse-at-remote-prefer-symbolic t))
    (call-interactively #'+vc/browse-at-remote)))

;; Magit
;; Disable evil-collection's magit key remapping — use vanilla magit bindings
;; Restore vanilla magit branch menu keys (evil-collection remaps them)
(defun cmg/fix-magit-branch-keys ()
  (transient-suffix-put 'magit-branch 'magit-branch-reset :key "x")
  (transient-suffix-put 'magit-branch 'magit-branch-delete :key "k")
  (remove-hook 'magit-mode-hook #'cmg/fix-magit-branch-keys))
(add-hook 'magit-mode-hook #'cmg/fix-magit-branch-keys)

(after! magit
  ;; Open magit in a split — reuse existing magit window, or split
  (setq magit-display-buffer-function
        (lambda (buffer)
          (let* ((is-commit (string-match-p "COMMIT_EDITMSG" (buffer-name buffer)))
                 (existing-win (cl-find-if
                                (lambda (w)
                                  (with-current-buffer (window-buffer w)
                                    (derived-mode-p 'magit-mode)))
                                (window-list)))
                 (non-sidebar-wins (cmg/main-windows))
                 (commit-win (cl-find-if
                              (lambda (w) (string-match-p "COMMIT_EDITMSG"
                                                          (buffer-name (window-buffer w))))
                              (window-list)))
                 (target-win (cond
                              ;; Commit diff: split the commit-message window top/bottom —
                              ;; message keeps the top third, diff fills the bottom two-thirds.
                              ((and commit-win
                                    (with-current-buffer buffer (derived-mode-p 'magit-diff-mode)))
                               (split-window commit-win
                                             (max window-min-height
                                                  (round (/ (window-height commit-win) 3.0)))
                                             'below))
                              ;; Commit message: use selected window if it's a main window
                              (is-commit (if (cmg/sidebar-window-p (selected-window))
                                             (car non-sidebar-wins)
                                           (selected-window)))
                              ;; Reuse existing magit window (only if it's a main window)
                              ((and existing-win (not (cmg/sidebar-window-p existing-win)))
                               existing-win)
                              ;; Two+ main windows: use the other one
                              ((>= (length non-sidebar-wins) 2)
                               (cl-find-if (lambda (w) (not (eq w (selected-window))))
                                           non-sidebar-wins))
                              ;; One window: split if wide enough, otherwise reuse
                              ((>= (window-width (car non-sidebar-wins)) 160)
                               (split-window (car non-sidebar-wins) nil 'right))
                              (t (car non-sidebar-wins)))))
            (set-window-buffer target-win buffer)
            ;; After displaying diff, refocus commit message if visible
            (let ((commit-win (cl-find-if
                               (lambda (w) (string-match-p "COMMIT_EDITMSG" (buffer-name (window-buffer w))))
                               (window-list))))
              (select-window (or commit-win target-win))))))

  ;; When quitting magit, delete the split rather than showing a duplicate buffer
  (setq magit-bury-buffer-function
        (lambda (window)
          (when (window-live-p window)
            (select-window window)
            (kill-current-buffer)
            (cond
             ((and (not (cmg/last-main-window-p))
                   (or (not (doom-real-buffer-p (current-buffer)))
                       (cl-find-if (lambda (w)
                                     (and (not (eq w (selected-window)))
                                          (eq (window-buffer w) (current-buffer))))
                                   (cmg/main-windows))))
              (delete-window)
              (cmg/enforce-sidebar-width))
             ((not (doom-real-buffer-p (current-buffer)))
              (switch-to-buffer (doom-fallback-buffer))
              (cmg/enforce-sidebar-width))))))

  (defun cmg/magit-sequence-in-progress-p ()
    "Non-nil if a merge, rebase, am, or cherry-pick/revert sequence is underway."
    (or (magit-merge-in-progress-p)
        (magit-rebase-in-progress-p)
        (magit-am-in-progress-p)
        (magit-sequencer-in-progress-p)))

  ;; During a sequence the index holds the whole merged branch, so a full status
  ;; refresh is very slow; skip the on-save refresh until the sequence ends.
  (defun cmg/after-save-refresh-magit-h ()
    (when-let ((buf (magit-get-mode-buffer 'magit-status-mode)))
      (with-current-buffer buf
        (when (and (not (cmg/magit-sequence-in-progress-p))
                   (< (length (magit-unstaged-files)) 50))
          (magit-refresh)))))
  (add-hook 'after-save-hook #'cmg/after-save-refresh-magit-h)

  ;; During a sequence, render the staged section as a diffstat instead of full
  ;; hunks: the merged-in branch can be hundreds of thousands of lines, which
  ;; freezes the status buffer.  The `--stat' summary renders near-instantly.
  (defadvice! cmg/magit-staged-diffstat-during-sequence-a (orig-fn)
    "Show the staged section as a `--stat' summary while a Git sequence runs."
    :around #'magit-insert-staged-changes
    (if (and (cmg/magit-sequence-in-progress-p)
             (magit-anything-staged-p)
             (not (magit-bare-repo-p)))
        (magit-insert-section (staged)
          (magit-insert-heading t "Staged changes (diffstat — sequence in progress)")
          (magit--insert-diff nil
            "diff" "--cached" magit-buffer-diff-args "--stat" "--no-prefix"
            "--" magit-buffer-diff-files))
      (funcall orig-fn)))
  ;; Always expand these sections in magit status
  (setq magit-section-initial-visibility-alist
        '((unstaged . show)
          (staged . show)
          (unpushed . show)
          (unpulled . show)
          (recent . show)))
  ;; Don't warn about long commit summaries
  (setq git-commit-summary-max-length 100)
  (defun cmg/git-commit-setup-h ()
    (setq-local display-fill-column-indicator-column (1+ git-commit-summary-max-length))
    (display-fill-column-indicator-mode 1))
  (add-hook 'git-commit-setup-hook #'cmg/git-commit-setup-h)
  ;; Save all buffers and fetch when opening magit status (not on background refreshes)
  (defun cmg/magit-status-h ()
    (display-line-numbers-mode -1)
    (save-some-buffers t)
    (magit-fetch-all-prune))
  (add-hook 'magit-status-mode-hook #'cmg/magit-status-h)
  ;; Toggle parent file section from anywhere in a diff
  (evil-define-key* 'normal magit-diff-mode-map
    (kbd "<backtab>") (lambda () (interactive)
                        (when-let ((section (magit-current-section)))
                          (while (and section (not (magit-file-section-p section)))
                            (setq section (oref section parent)))
                          (when section
                            (goto-char (oref section start))
                            (magit-section-toggle section)))))
  ;; Keep global C-h/j/k/l window navigation in magit (overrides section nav)
  (map! :map magit-mode-map
        :nvm "C-h" #'evil-window-left
        :nvm "C-j" #'evil-window-down
        :nvm "C-k" #'evil-window-up
        :nvm "C-l" #'evil-window-right)
  ;; C-<return> always switches workspace, even in magit. Magit binds it in
  ;; magit-mode-map (magit-visit-thing) and in the higher-precedence section
  ;; maps (applied as `keymap' text properties on each section), which shadow
  ;; the global binding — override it in each map magit uses for C-<return>.
  (define-key magit-mode-map (kbd "C-<return>") #'cmg/workspace-switch-to)
  (define-key magit-diff-section-map (kbd "C-<return>") #'cmg/workspace-switch-to)
  (after! magit-submodule
    (define-key magit-module-section-map (kbd "C-<return>") #'cmg/workspace-switch-to))
  ;; C-j is bound to `magit-diff-visit-worktree-file' in the higher-precedence
  ;; magit-diff-section-map (a `keymap' text property on diff sections), which
  ;; shadows our window-nav C-j on a diff and errors "Cannot determine file to
  ;; visit" when there's no file at point. Override it there too.
  (define-key magit-diff-section-map (kbd "C-j") #'evil-window-down)
  ;; RET: visit the file in the other window when point is on a diff/file section;
  ;; otherwise run the section's default action (fixes "Cannot determine file to
  ;; visit" when RET is pressed on headers, commits, untracked sections, etc.).
  (defun cmg/magit-visit-file-other-window-dwim ()
    (interactive)
    (if (magit-diff--file)
        (magit-diff-visit-file-other-window)
      (let ((cmd (command-remapping 'magit-visit-thing (point))))
        (if cmd (call-interactively cmd) (magit-visit-thing)))))
  (evil-define-key* 'normal magit-diff-mode-map
    (kbd "RET") #'cmg/magit-visit-file-other-window-dwim)
  (evil-define-key* 'normal magit-status-mode-map
    (kbd "RET") #'cmg/magit-visit-file-other-window-dwim)
  ;; Workspace-aware magit: open the current workspace's project, not the repo of
  ;; whatever buffer happens to be focused (a foreign-workspace buffer would send
  ;; vanilla magit-status to the wrong repo).
  (defun cmg/magit-status (&optional arg)
    "Open `magit-status' for the current workspace's project root.
Ignores the selected buffer's repo so magit follows the workspace
(`cmg/project-root'), not whatever file happens to be focused.  With a prefix
ARG, fall back to vanilla `magit-status' (the current buffer's own repo)."
    (interactive "P")
    (if arg
        (call-interactively #'magit-status)
      (let ((default-directory (cmg/project-root)))
        (magit-status))))
  ;; Swap f (Fetch->Pull) and F (Pull->Fetch) in magit-dispatch and magit-mode-map
  (define-key magit-mode-map "f" #'magit-pull)
  (define-key magit-mode-map "F" #'magit-fetch)
  (transient-replace-suffix 'magit-dispatch "f"
    '("f" "Pull" magit-pull))
  (transient-replace-suffix 'magit-dispatch "F"
    '("F" "Fetch" magit-fetch))
  ;; In pull menu: f = upstream (first), u = pushRemote
  (transient-replace-suffix 'magit-pull "p"
    '("f" magit-pull-from-upstream))
  (transient-replace-suffix 'magit-pull "u"
    '("u" "pushRemote, setting that" magit-pull-from-pushremote))
  ;; In fetch menu: f = pushRemote (instead of p)
  (transient-replace-suffix 'magit-fetch "p"
    '("f" "pushRemote, setting that" magit-fetch-from-pushremote))
  ;; Add "diff with main" to magit diff menu
  (transient-append-suffix 'magit-diff "d"
    '("m" "Diff with main" cmg/magit-diff-main)))

(defun cmg/magit-diff-main ()
  "Show diff of current branch against main (merge-base)."
  (interactive)
  (magit-diff-range (concat "main...")))


;; ——————————————————————————————————————————————————————————————————
;; Modeline
;; ——————————————————————————————————————————————————————————————————
(after! doom-modeline
  (setq doom-modeline-env-version nil)  ; hide pyenv version from major-mode segment
  (setq doom-modeline-buffer-file-name-style 'relative-to-project)
  ;; Hide checker segment when no checker is active
  (advice-add 'doom-modeline-update-flycheck :after
              (lambda (&optional status &rest _)
                (when (eq (or status flycheck-last-status-change) 'no-checker)
                  (setq doom-modeline--flycheck nil))))
  (doom-modeline-def-modeline 'main
    '(bar modals matches buffer-info buffer-position word-count selection-info)
    '(major-mode lsp check " "))
  ;; Match magit/vcs modeline to main style
  (doom-modeline-def-modeline 'vcs
    '(bar modals matches buffer-info buffer-position)
    '(major-mode check "  "))
  ;; Clean dashboard modeline
  (doom-modeline-def-modeline 'dashboard
    '(bar modals buffer-default-directory-simple)
    '(major-mode))
  ;; Vterm modeline: just the evil state icon, right-aligned
  (doom-modeline-def-segment vterm-evil-state
    (let* ((state (if (bound-and-true-p evil-local-mode) evil-state 'insert))
           (icon (pcase state
                   ('normal "\xf0c13")
                   ('insert "\xf0c04")
                   ('visual "\xf0c2b")
                   (_       "\xf0c04")))
           (face (if cmg/vterm-focused
                     (pcase state
                       ('normal 'doom-modeline-evil-normal-state)
                       ('insert 'doom-modeline-evil-insert-state)
                       ('visual 'doom-modeline-evil-visual-state)
                       (_       'doom-modeline-evil-insert-state))
                   `(:foreground ,(doom-color 'base5)))))
      (propertize (format " %s   " icon) 'face face)))
  (doom-modeline-def-modeline 'vterm
    '(bar vterm-evil-state)
    '()))

;; Leader map
(map! :leader
      ;; Buffer — switch to last buffer, but stay in sidebar if in sidebar
      :desc "Switch to last buffer" "b l"
      (cmd! (if (cmg/sidebar-window-p (selected-window))
                (cmg/sidebar-prev-tab)
              (evil-switch-to-windows-last-buffer)))

      ;; Workspace overrides
      (:prefix "TAB"
       "x" nil "`" nil
       "0" nil "1" nil "2" nil "3" nil "4" nil
       "5" nil "6" nil "7" nil "8" nil "9" nil
       :desc "Move workspace left"  "h" #'cmg/workspace-move-left
       :desc "Move workspace right" "l" #'cmg/workspace-move-right
       :desc "Last workspace"       "L" #'+workspace/other)

      ;; Window overrides — remove clutter
      (:prefix "w"
       "0" nil "1" nil "2" nil "3" nil "4" nil
       "5" nil "6" nil "7" nil "8" nil "9" nil
       :desc "Consolidate windows" "c" #'cmg/consolidate-windows
       "C-_" nil "C-b" nil "C-c" nil "C-d" nil "C-f" nil
       "C-h" nil "C-j" nil "C-k" nil "C-l" nil "C-n" nil
       "C-p" nil "C-q" nil "C-r" nil "C-s" nil "C-t" nil
       "C-u" nil "C-v" nil "C-x" nil
       "C-S-h" nil "C-S-j" nil "C-S-k" nil "C-S-l" nil
       "C-S-r" nil "C-S-s" nil "C-S-w" nil
       "C-o" nil "C-w" nil
       "C-<right>" nil "C-<left>" nil "C-<up>" nil "C-<down>" nil
       "<right>" nil "<left>" nil "<up>" nil "<down>" nil
       "C-=" nil "g" nil
       "H" nil "J" nil "K" nil "L" nil
       :desc "Move buffer left"  "h" #'cmg/move-buffer-left
       :desc "Move buffer down"  "j" #'cmg/move-buffer-down
       :desc "Move buffer up"    "k" #'cmg/move-buffer-up
       :desc "Move buffer right" "l" #'cmg/move-buffer-right
       :desc "Kill workspace buffers" "D" #'cmg/kill-workspace-buffers
       :desc "Exchange buffers"       "x" #'cmg/exchange-main-buffers)
      ;; Toggle
      :desc "Toggle Treemacs"          "t t" #'treemacs

      ;; Git
      :desc "Magit status (workspace)" "g g" #'cmg/magit-status
      :desc "Show hunk diff"           "g d" #'diff-hl-show-hunk
      :desc "Blame line"               "g b" #'cmg/git-blame-line
      :desc "Blame buffer"             "g B" #'magit-blame-addition
      :desc "Copy link (commit)"       "g y" #'+vc/browse-at-remote-kill
      :desc "Copy link (branch)"       "g Y" #'cmg/browse-at-remote-kill-symbolic
      :desc "Open link (commit)"       "g o" #'+vc/browse-at-remote
      :desc "Open link (branch)"       "g O" #'cmg/browse-at-remote-symbolic

      ;; Search
      :desc "Search project"           "/" (cmd! (deadgrep ""))
      (:prefix "s"
       "O" nil
       :desc "Clear highlights"  "o" #'evil-ex-nohighlight
       :desc "Look up online"    "w" #'+lookup/online
       :desc "Look up online (w/ prompt)" "W" #'+lookup/online-select)

      ;; Open
      :desc "Toggle Terminal Sidebar"  "o t" #'cmg/toggle-terminal-sidebar
      :desc "Terminal here"            "o T" #'cmg/vterm-here
      :desc "Open URL at point"        "o b" #'browse-url-at-point

      ;; LLM
      (:prefix ("l" . "llm")
       :desc "Insert Comment" "c" #'cmg/insert-review-comment
       :desc "Open Claude"    "t" #'cmg/open-claude-sidebar
       :desc "Send Region"    "s" #'cmg/claude-send-region
       :desc "Send File"      "f" #'cmg/claude-send-file
       :desc "Fix Error"      "e" #'cmg/claude-fix-error)

      ;; Code
      :desc "LSP Reconnect"            "c R" #'eglot-reconnect

      ;; File
      :desc "Find file in project"     "f /" #'projectile-find-file

      ;; Buffer
      :desc "Log buffers"              "b L" #'cmg/switch-to-log-buffer
      :desc "Kill all buffers"         "b K" #'cmg/kill-non-sidebar-buffers
      :desc "Clone buffer"             "b c" (cmd! (switch-to-buffer-other-window (current-buffer)))
      :desc "Clone split buffer here"  "b C" (cmd!
                                              (let* ((other (cl-find-if
                                                             (lambda (w) (not (eq w (selected-window))))
                                                             (cmg/main-windows))))
                                                (when other
                                                  (switch-to-buffer (window-buffer other)))))

      ;; View
      (:prefix ("v" . "view")
       :desc "Font larger"   "k" #'doom/increase-font-size
       :desc "Font smaller"  "j" #'doom/decrease-font-size))

(after! which-key
  (push '(("override-state" . nil) . t) which-key-replacement-alist))

;; ——————————————————————————————————————————————————————————————————
;; Treemacs
;; ——————————————————————————————————————————————————————————————————

(defun cmg/treemacs-open-in-split ()
  "Open treemacs file at point in the other main split, or create one."
  (interactive)
  (let ((file (treemacs--prop-at-point :path)))
    (when (and file (stringp file) (file-regular-p file))
      (let* ((main-wins (cmg/main-windows))
             (target (if (> (length main-wins) 1)
                         ;; Multiple main splits — use the one without focus
                         (or (cl-find-if-not (lambda (w) (eq w (get-mru-window))) main-wins)
                             (cadr main-wins))
                       ;; Single main window — split it side-by-side
                       (let ((win (car main-wins)))
                         (when win
                           (select-window win)
                           (split-window-right))))))
        (when target
          (select-window target)
          (find-file file))))))

(after! treemacs
  ;; Disable file watching — hits macOS fd limits and causes arrayp errors
  (treemacs-filewatch-mode -1)
  (cancel-function-timers #'treemacs--process-file-events)
  ;; Always open files in a non-sidebar window (not terminal/deadgrep)
  (defadvice! +treemacs-open-in-main-window-a (fn &rest args)
    :around #'get-mru-window
    (let ((win (apply fn args)))
      (if (and win (cmg/sidebar-window-p win))
          (car (cmg/main-windows))
        win)))
  ;; Guard against treemacs falling back to $HOME when path can't be resolved (bug #1028)
  (defadvice! +treemacs-no-home-fallback-a (fn btn prompt &optional dir-only)
    :around #'treemacs--select-file-from-btn
    (let ((result (funcall fn btn prompt dir-only)))
      (if (string= (expand-file-name result) (expand-file-name "~"))
          (user-error "Cannot resolve file path for this node")
        result)))

  ;; Auto-expand tree to follow the current buffer's file, collapse others
  (treemacs-follow-mode 1)
  (setq treemacs-project-follow-cleanup t)
  ;; Disable soft wrapping in treemacs
  (defvar-local cmg/treemacs-hl-cookie nil)
  (defun cmg/treemacs-mode-h ()
    (visual-line-mode -1)
    (setq-local truncate-lines t)
    (setq cmg/treemacs-hl-cookie
          (face-remap-add-relative 'hl-line :background (doom-color 'base4)))
    (display-line-numbers-mode -1))
  (add-hook 'treemacs-mode-hook #'cmg/treemacs-mode-h)
  (defun cmg/treemacs-focus-h (_)
    (when-let ((buf (treemacs-get-local-buffer)))
      (with-current-buffer buf
        (when cmg/treemacs-hl-cookie
          (face-remap-remove-relative cmg/treemacs-hl-cookie))
        (setq cmg/treemacs-hl-cookie
              (face-remap-add-relative
               'hl-line :background
               (if (eq (current-buffer) (window-buffer (selected-window)))
                   (doom-color 'base4)
                 (doom-color 'bg)))))))
  (add-hook 'window-selection-change-functions #'cmg/treemacs-focus-h)
  ;; Prevent all forms of q from killing treemacs
  (evil-define-key* '(normal motion) treemacs-mode-map
    "q" #'ignore
    "Q" #'ignore
    (kbd "<S-return>") #'cmg/treemacs-open-in-split)
  ;; Rebuild file icons without leading space, remove chevrons from directory icons.
  (let ((gui-icons (treemacs-theme->gui-icons treemacs--current-theme)))
    (maphash (lambda (ext icon)
               (when (and (stringp icon) (string-prefix-p " " icon))
                 (puthash ext (substring icon 1) gui-icons)))
             gui-icons))
  ;; Remove root project icon (after strip so it doesn't lose its space)
  (treemacs-create-icon :icon " " :extensions (root-open root-closed))
  (let* ((face 'treemacs-nerd-icons-file-face)
         (size (or (bound-and-true-p treemacs-nerd-icons-icon-size) 1.0))
         (sep treemacs-nerd-icons-tab)
         (open-icon (format "%s%s%s" sep (nerd-icons-sucicon "nf-custom-folder_open" :face face :height size) sep))
         (closed-icon (format "%s%s%s" sep (nerd-icons-sucicon "nf-custom-folder_oct" :face face :height size) sep)))
    (treemacs-create-icon :icon open-icon :extensions (dir-open) :fallback 'same-as-icon)
    (treemacs-create-icon :icon closed-icon :extensions (dir-closed) :fallback 'same-as-icon)
    (treemacs-create-icon :icon open-icon :extensions ("src-open" "build-open" "test-open" "bin-open" "git-open" "github-open" "public-open" "private-open" "temp-open" "tmp-open" "readme-open" "docs-open") :fallback 'same-as-icon)
    (treemacs-create-icon :icon (format "%s%s%s" sep (nerd-icons-octicon "nf-oct-code" :face face :height size) sep) :extensions ("src-closed") :fallback 'same-as-icon)
    (treemacs-create-icon :icon (format "%s%s%s" sep (nerd-icons-mdicon "nf-md-folder_cog" :face face :height size) sep) :extensions ("build-closed") :fallback 'same-as-icon)
    (treemacs-create-icon :icon (format "%s%s%s" sep (nerd-icons-mdicon "nf-md-folder_check" :face face :height size) sep) :extensions ("test-closed") :fallback 'same-as-icon)
    (treemacs-create-icon :icon (format "%s%s%s" sep (nerd-icons-mdicon "nf-md-folder_zip" :face face :height size) sep) :extensions ("bin-closed") :fallback 'same-as-icon)
    (treemacs-create-icon :icon (format "%s%s%s" sep (nerd-icons-sucicon "nf-custom-folder_git" :face face :height size) sep) :extensions ("git-closed") :fallback 'same-as-icon)
    (treemacs-create-icon :icon (format "%s%s%s" sep (nerd-icons-sucicon "nf-custom-folder_github" :face face :height size) sep) :extensions ("github-closed") :fallback 'same-as-icon)
    (treemacs-create-icon :icon (format "%s%s%s" sep (nerd-icons-mdicon "nf-md-folder_eye" :face face :height size) sep) :extensions ("public-closed") :fallback 'same-as-icon)
    (treemacs-create-icon :icon (format "%s%s%s" sep (nerd-icons-mdicon "nf-md-folder_lock" :face face :height size) sep) :extensions ("private-closed") :fallback 'same-as-icon)
    (treemacs-create-icon :icon (format "%s%s%s" sep (nerd-icons-mdicon "nf-md-folder_question" :face face :height size) sep) :extensions ("temp-closed" "tmp-closed") :fallback 'same-as-icon)
    (treemacs-create-icon :icon (format "%s%s%s" sep (nerd-icons-mdicon "nf-md-folder_file" :face face :height size) sep) :extensions ("readme-closed" "docs-closed") :fallback 'same-as-icon)
    (treemacs-create-icon :icon (format "%s%s%s" sep (nerd-icons-faicon "nf-fa-file_o" :face face :height size) sep) :extensions (fallback)))
  (setq treemacs-indentation 1
        treemacs-width 30
        treemacs-width-is-initially-locked t))

;; Sidebar/main window toggle (C-;) and buffer movement (SPC w h/j/k/l)
(map! :nvig (kbd "C-;") #'cmg/focus-sidebar)
(defvar cmg/last-main-window nil)
(defun cmg/track-last-main-window-h (_)
  (let ((win (selected-window)))
    (when (cl-find win (cmg/main-windows))
      (setq cmg/last-main-window win))))
(add-hook 'window-selection-change-functions #'cmg/track-last-main-window-h)

;; — Sidebar position lock —
;; `cmg/enforce-sidebar-width' locks the sidebar's width; this locks its side.
;; Two window states break the invariant that the sidebar is the frame's
;; rightmost column with at least one main window beside it:
;;   1. `delete-other-windows' run from the sidebar deletes every main window.
;;      `no-delete-other-windows' keeps the sidebar alive but does not protect
;;      its neighbours, so the sidebar is left holding the whole frame.
;;   2. `display-buffer' then has to split that lone dedicated window, and
;;      `split-window-sensibly' gives the new main window the right half —
;;      stranding the sidebar on the left, where the width lock sizes it to
;;      `cmg/sidebar-width' and makes the wrong side look deliberate.

(defun cmg/sidebar-misplaced-p ()
  "Return non-nil if any window sits to the right of the top sidebar window."
  (when-let ((win (cmg/sidebar-top-window)))
    (let ((col (window-left-column win)))
      (cl-some (lambda (w) (> (window-left-column w) col)) (window-list)))))

(defun cmg/sidebar-repair-buffer ()
  "Return the buffer a recreated main window should show.
Prefers the current perspective's most recently used real buffer, so a
rebuild never pulls another workspace's buffer into view.  Falls back to the
dashboard."
  (or (cl-find-if (lambda (b)
                    (and (doom-real-buffer-p b)
                         (not (cmg/sidebar-buffer-p b))
                         (or (not (bound-and-true-p persp-mode))
                             (persp-contain-buffer-p b))))
                  (buffer-list))
      (doom-fallback-buffer)))

(defun cmg/repair-sidebar-layout ()
  "Re-place the sidebar panes in a fresh column at the frame's right edge.
Deletes the misplaced sidebar windows and re-splits `frame-root-window',
which preserves the main windows' own arrangement.  When no main window is
left, the lone sidebar window is repurposed as the main window first.  The
bottom pane is recreated at its previous height.  No-op while the sidebar is
already rightmost and has a main window beside it."
  (interactive)
  (let ((top (cmg/sidebar-top-window)))
    (when (and top (or (cmg/sidebar-misplaced-p) (null (cmg/main-windows))))
      (let* ((bot (cmg/sidebar-bottom-window))
             (top-buf (window-buffer top))
             (bot-buf (and bot (window-buffer bot)))
             (bot-height (and bot (window-height bot))))
        ;; Demote both panes so they can be deleted or given a main buffer.
        (dolist (win (list bot top))
          (when (window-live-p win) (cmg/clear-sidebar-window-params win)))
        (if (cmg/main-windows)
            ;; Mains survive — drop the sidebar column, ceding its space to them.
            (dolist (win (list bot top))
              (when (window-live-p win) (delete-window win)))
          ;; No mains left — the sidebar window becomes the main window.
          (when (window-live-p bot) (delete-window bot))
          (let ((buf (cmg/sidebar-repair-buffer)))
            (set-window-buffer top buf)
            ;; `set-window-buffer' bypasses the hooks that adopt a buffer into
            ;; the current perspective, and a buffer belonging to none passes
            ;; no perspective's `buffer-predicate' — which makes it a candidate
            ;; for every workspace's windows.  Claim it here.
            (when (and (bound-and-true-p persp-mode) (doom-real-buffer-p buf))
              (persp-add-buffer buf)))
          (select-window top))
        (let ((new (split-window (frame-root-window) (- cmg/sidebar-width) 'right)))
          (set-window-buffer new top-buf)
          (cmg/set-sidebar-window-params new)
          (when bot-buf
            (let ((bot-win (split-window new (- bot-height) 'below)))
              (set-window-buffer bot-win bot-buf)
              (cmg/set-sidebar-window-params bot-win)
              (set-window-parameter bot-win 'side-drawer-bottom t))))
        (cmg/enforce-sidebar-width)))))

(defun cmg/collapse-duplicate-dashboard-windows ()
  "Delete the extra main windows that show the dashboard.
The dashboard is where `switch-to-prev-buffer' lands when a window has no
other buffer left to show, so emptying two splits leaves the same splash
screen in both.  Keep the leftmost and delete the rest, never the last main
window."
  (interactive)
  (let ((dash (cl-sort (cl-remove-if-not
                        (lambda (w) (eq (window-buffer w) (doom-fallback-buffer)))
                        (cmg/main-windows))
                       #'< :key #'window-left-column)))
    (when (cdr dash)
      (dolist (win (cdr dash))
        (when (and (window-live-p win)
                   (not (cmg/last-main-window-p)))
          (delete-window win)))
      (cmg/enforce-sidebar-width))))

(defvar cmg/sidebar-repair-timer nil)
(defvar cmg/sidebar-repairing nil)
(defvar cmg/dashboard-collapse-pending nil
  "Non-nil when a buffer kill may have left duplicate dashboard windows.")

(defun cmg/sidebar-repair-timer-fn ()
  "Run the queued window layout repairs, guarding against re-entry."
  (setq cmg/sidebar-repair-timer nil)
  (unless (active-minibuffer-window)
    (let ((cmg/sidebar-repairing t))
      (with-demoted-errors "Window layout repair failed: %S"
        (when cmg/dashboard-collapse-pending
          (setq cmg/dashboard-collapse-pending nil)
          (cmg/collapse-duplicate-dashboard-windows))
        (cmg/repair-sidebar-layout)))))

(defun cmg/schedule-sidebar-repair-h (&rest _)
  "Queue a sidebar layout repair for the next idle moment.
Deferred so the repair never runs inside the hook that detected the problem,
and debounced so a burst of window changes repairs the layout once."
  (unless (or cmg/sidebar-repairing cmg/sidebar-repair-timer)
    (setq cmg/sidebar-repair-timer
          (run-with-idle-timer 0 nil #'cmg/sidebar-repair-timer-fn))))
(add-hook 'window-configuration-change-hook #'cmg/schedule-sidebar-repair-h)

(defun cmg/note-buffer-kill-h ()
  "Arm the dashboard collapse when the dying buffer is still on screen.
`kill-buffer-hook' also runs for the temp buffers Emacs creates constantly,
so arm only when this buffer still occupies a window — that is the kill that
can drop a split back to the dashboard.  Keying on a kill at all leaves a
deliberate split of the dashboard alone: splitting first and choosing a file
second is normal, and a window change must not delete the new split out from
under the cursor."
  (when (get-buffer-window (current-buffer) t)
    (setq cmg/dashboard-collapse-pending t)
    (cmg/schedule-sidebar-repair-h)))
(add-hook 'kill-buffer-hook #'cmg/note-buffer-kill-h)

(defun cmg/delete-other-windows-a (fn &rest args)
  "Consolidate the main windows when `delete-other-windows' runs from the sidebar.
Deleting the main windows would strand the sidebar alone in the frame, so
collapse them to a single main window — the last one focused — instead.

Steps aside while `ignore-window-parameters' is non-nil.  A caller that binds
it is asking for a genuinely single-window frame, protective window
parameters included: `persp-delete-other-windows' needs one before
`window-state-put' can restore a perspective's window configuration, and
leaving the sidebar standing there fails the restore outright."
  (if (or ignore-window-parameters
          (not (cmg/sidebar-window-p (window-normalize-window (car args) t))))
      (apply fn args)
    (let ((keep (or (cl-find cmg/last-main-window (cmg/main-windows))
                    (car (cmg/main-windows)))))
      (dolist (win (cmg/main-windows))
        (unless (eq win keep) (delete-window win)))
      (cmg/repair-sidebar-layout)
      (cmg/enforce-sidebar-width))))
(advice-add 'delete-other-windows :around #'cmg/delete-other-windows-a)

(defun cmg/move-buffer-to (direction)
  "Move current buffer to the window in DIRECTION.
If only one main window exists, create a split in that direction first."
  (let* ((buf (current-buffer))
         (target (windmove-find-other-window direction))
         (target-ok (and target (cl-find target (cmg/main-windows)))))
    (if target-ok
        (progn
          (set-window-buffer (selected-window) (other-buffer buf))
          (set-window-buffer target buf)
          (select-window target))
      ;; Only create a split if there's exactly one main window
      (when (= (length (cmg/main-windows)) 1)
        (let* ((side (pcase direction
                       ((or 'left 'right) 'right)
                       ((or 'up 'down) 'below)))
               (new-win (split-window (selected-window) nil side)))
          (set-window-buffer (selected-window) (other-buffer buf))
          (set-window-buffer new-win buf)
          (select-window new-win))))))

(defun cmg/move-buffer-left ()  (interactive) (cmg/move-buffer-to 'left))
(defun cmg/move-buffer-right () (interactive) (cmg/move-buffer-to 'right))
(defun cmg/move-buffer-up ()    (interactive) (cmg/move-buffer-to 'up))
(defun cmg/move-buffer-down ()  (interactive) (cmg/move-buffer-to 'down))

;; SPC b l: switch to last buffer in this window, skipping buffers visible elsewhere
(defadvice! cmg/switch-last-buffer-skip-visible-a (orig-fn &rest args)
  :around #'evil-switch-to-windows-last-buffer
  (let* ((visible (mapcar #'window-buffer
                          (cl-remove-if (lambda (w) (eq w (selected-window)))
                                        (window-list))))
         (prev (cl-find-if (lambda (entry)
                              (not (memq (car entry) visible)))
                            (window-prev-buffers))))
    (if prev
        (switch-to-buffer (car prev))
      (apply orig-fn args))))

(defun cmg/exchange-main-buffers ()
  "Swap buffers between the two main (non-sidebar, non-treemacs) windows."
  (interactive)
  (let* ((main-wins (cmg/main-windows))
         (other (cl-find-if (lambda (w) (not (eq w (selected-window)))) main-wins)))
    (if other
        (let ((buf-a (window-buffer (selected-window)))
              (buf-b (window-buffer other)))
          (set-window-buffer (selected-window) buf-b)
          (set-window-buffer other buf-a))
      (message "No other main window to exchange with"))))


(defun cmg/kill-non-sidebar-buffers ()
  "Kill all buffers except sidebar buffers, the dashboard, and the current buffer."
  (interactive)
  (let ((current (current-buffer)))
    (dolist (buf (buffer-list))
      (unless (or (eq buf current)
                  (cmg/sidebar-buffer-p buf)
                  (eq buf (doom-fallback-buffer)))
        (kill-buffer buf)))))

(defun cmg/switch-to-log-buffer ()
  "Switch to a *...*  buffer via completing-read."
  (interactive)
  (let* ((names (cl-remove-if-not
                 (lambda (name) (string-prefix-p "*" name))
                 (mapcar #'buffer-name (buffer-list))))
         (choice (completing-read "Buffer: " names nil t)))
    (switch-to-buffer choice)))

(defun cmg/focus-sidebar ()
  "Toggle between sidebar and main window."
  (interactive)
  (if (cmg/sidebar-window-p (selected-window))
      ;; In sidebar — jump back to last main window
      (when (and cmg/last-main-window (window-live-p cmg/last-main-window))
        (select-window cmg/last-main-window))
    ;; In main — jump to sidebar
    (when-let ((win (cmg/sidebar-top-window)))
      (select-window win))))

;; Silence workspace echo-area messages (we have workspaces in the top bar)
(advice-add '+workspace/display :override #'ignore)
(advice-add '+workspace-message :override #'ignore)

(defun cmg/workspace-branch (ws-name)
  "Return the current git branch for workspace WS-NAME's project, or nil."
  (let* ((persp (+workspace-get ws-name t))
         (root (and persp (persp-parameter '+workspace-project persp))))
    (when (and root (file-directory-p root))
      (let ((branch (string-trim
                     (shell-command-to-string
                      (format "git -C %s rev-parse --abbrev-ref HEAD 2>/dev/null"
                              (shell-quote-argument root))))))
        (unless (string-empty-p branch) branch)))))

(defvar cmg/workspace-switch-history nil
  "Minibuffer history for `cmg/workspace-switch-to' (drives recency sorting).")

(defun cmg/workspace-switch-to ()
  "Switch workspace with the last workspace preselected.
Candidates are annotated with git branch and Claude-waiting dot, and ordered
with Claude-needs-input workspaces first, then by recency."
  (interactive)
  (let* ((current (+workspace-current-name))
         (names (cl-remove current (+workspace-list-names) :test #'string=))
         (last (ignore-errors (+workspace-other-name)))
         (default (when (and last (member last names)) last))
         ;; Compute branches once here, not per keystroke, to avoid repeated git
         ;; calls while filtering candidates in the minibuffer.
         (branches (mapcar (lambda (n) (cons n (cmg/workspace-branch n))) names))
         ;; Pad each name up to the widest so the dot and branch align in columns.
         (maxlen (apply #'max 0 (mapcar #'string-width names)))
         (annotate (lambda (n)
                     (let ((branch (cdr (assoc n branches)))
                           (dot-color (cmg/claude-dot-color n))
                           (pad (make-string (- maxlen (string-width n)) ?\s)))
                       (concat
                        pad "  "
                        (if dot-color
                            (propertize "●" 'face `(:foreground ,dot-color))
                          " ")
                        (if branch
                            (propertize (format " %s" branch)
                                        'face `(:foreground ,(doom-color 'bright-blue)))
                          "")))))
         (collection (lambda (str pred action)
                       (if (eq action 'metadata)
                           `(metadata
                             (annotation-function . ,annotate)
                             ;; Claude-needs-input workspaces first (stable),
                             ;; then whatever vertico's recency sort produces.
                             (display-sort-function
                              . ,(lambda (cands)
                                   (let ((by-recency
                                          (if (bound-and-true-p vertico-sort-function)
                                              (funcall vertico-sort-function cands)
                                            cands)))
                                     (append
                                      (seq-filter #'cmg/claude-dot-color by-recency)
                                      (seq-remove #'cmg/claude-dot-color by-recency))))))
                         (complete-with-action action names str pred)))))
    (+workspace/switch-to
     (completing-read "Switch to workspace: " collection nil t nil
                      'cmg/workspace-switch-history default))))

(defun cmg/workspace-move (direction)
  "Move the current workspace DIRECTION (-1 left, +1 right) in the order.
Reorders `persp-names-cache', the source of order for the tab bar and switcher."
  (let* ((name (+workspace-current-name))
         (names (+workspace-list-names))
         (pos (cl-position name names :test #'string=))
         (new-pos (and pos (+ pos direction))))
    (if (and new-pos (>= new-pos 0) (< new-pos (length names)))
        (let ((other (nth new-pos names)))
          ;; Swap NAME and OTHER wherever they sit in the cache (leaves the
          ;; hidden nil persp untouched), so the displayed order shifts by one.
          (setq persp-names-cache
                (mapcar (lambda (n)
                          (cond ((string= n name) other)
                                ((string= n other) name)
                                (t n)))
                        persp-names-cache))
          (force-mode-line-update t))
      (message "Can't move workspace further %s" (if (< direction 0) "left" "right")))))

(defun cmg/workspace-move-left ()
  "Move the current workspace one position left in the order."
  (interactive)
  (cmg/workspace-move -1))

(defun cmg/workspace-move-right ()
  "Move the current workspace one position right in the order."
  (interactive)
  (cmg/workspace-move 1))
(map! :nvig (kbd "C-<return>") #'cmg/workspace-switch-to)

;; Visual line movement and remappings
(map! :nm "j" #'evil-next-visual-line)
(map! :nm "k" #'evil-previous-visual-line)
(map! :nm "U" #'undo-fu-only-redo)
(map! :n "g b" #'xref-go-back)

;; ——————————————————————————————————————————————————————————————————
;; Python
;; ——————————————————————————————————————————————————————————————————
(after! flycheck
  (setq flycheck-checkers (delq 'python-ruff flycheck-checkers)))

;; Use nearest .python-version as project root so each service in a monorepo
;; gets its own LSP instance with the correct virtualenv
(defun cmg/python-project-root (dir)
  "Find the nearest directory containing .python-version."
  (when-let ((root (locate-dominating-file dir ".python-version")))
    (cons 'transient root)))

(after! project
  (add-to-list 'project-find-functions #'cmg/python-project-root))

;; Don't auto-visit TAGS files — project has a directory named TAGS
(after! projectile
  (advice-add 'projectile-visit-project-tags-table :override #'ignore))


;; Pre-load eglot during idle time after startup
(add-hook 'emacs-startup-hook
          (lambda () (run-with-idle-timer 0.5 nil (lambda () (require 'eglot nil t)))))

(after! eglot
  (setq eglot-sync-connect nil
        eglot-extend-to-xref t)
  (add-to-list 'eglot-server-programs
               '(python-mode . ("pyright-langserver" "--stdio")))
  ;; Tell pyright which Python interpreter to use, resolved via pyenv so it honors
  ;; the scope's `.python-version'.  Pyright cannot detect pyenv virtualenvs itself,
  ;; so third-party imports (e.g. sqlalchemy) would otherwise resolve to `Unknown'.
  ;; eglot binds `default-directory' to the request scope before calling this, so
  ;; `pyenv which python' selects the correct per-service environment.
  (defun cmg/eglot-python-config (_server)
    (let ((python-path (string-trim (shell-command-to-string "pyenv which python 2>/dev/null"))))
      (if (string-empty-p python-path) (list)
        (list :python (list :pythonPath python-path)))))
  (setq-default eglot-workspace-configuration #'cmg/eglot-python-config)
  ;; Filter out hint-level diagnostics (severity 4) — pyright sends these
  ;; for unused variables etc. but the CLI doesn't report them
  (cl-defmethod eglot-handle-notification
    (server (_method (eql textDocument/publishDiagnostics))
            &rest params &key uri diagnostics version &allow-other-keys)
    (let ((filtered (cl-remove-if (lambda (d) (= (plist-get d :severity) 4)) diagnostics)))
      (cl-call-next-method server _method
                           :uri uri :version version :diagnostics filtered)))
  ;; Disable LSP file watching
  (cl-defmethod eglot-register-capability
    (_server (_method (eql workspace/didChangeWatchedFiles)) &rest _args)
    "Ignore file watch requests from the LSP server."
    nil))

;; For library files (.pyenv), return any running Python eglot server
;; so eglot activates managed-mode via after-change-major-mode-hook
;; instead of trying to start a new server.
(defadvice! +eglot-reuse-server-for-libs-a (fn)
  :around #'eglot-current-server
  (or (funcall fn)
      (when (and buffer-file-name
                 (string-match-p "/\\.pyenv/.*\\.py$" buffer-file-name))
        (catch 'found
          (maphash (lambda (_proj servers)
                     (dolist (s servers)
                       (when (process-live-p (jsonrpc--process s))
                         (throw 'found s))))
                   eglot--servers-by-project)
          nil))))

;; ——————————————————————————————————————————————————————————————————
;; Notebooks
;; ——————————————————————————————————————————————————————————————————

(defun cmg/view-notebook ()
  "Convert the current .ipynb file to markdown via pandoc and display it."
  (let* ((file (buffer-file-name))
         (buf-name (format "*notebook: %s*" (file-name-nondirectory file))))
    (when (get-buffer buf-name) (kill-buffer buf-name))
    (let ((buf (get-buffer-create buf-name)))
      (with-current-buffer buf
        (call-process "python3" nil t nil "-c"
                      "import json,sys
nb=json.load(open(sys.argv[1]))
for cell in nb['cells']:
    if cell['cell_type']=='markdown':
        print(''.join(cell['source']))
        print()
    elif cell['cell_type']=='code':
        print('#### In:')
        print('```python')
        print(''.join(cell['source']).rstrip())
        print('```')
        has_out=False
        for out in cell.get('outputs',[]):
            txt=None
            if 'text' in out:
                txt=''.join(out['text']).rstrip()
            elif 'data' in out:
                if 'text/plain' in out['data']:
                    txt=''.join(out['data']['text/plain']).rstrip()
            if txt:
                if not has_out:
                    print('#### Out:')
                    print('```')
                    has_out=True
                print(txt)
        if has_out:
            print('```')
        print()
" file)
        (goto-char (point-min))
        (markdown-mode)
        (setq-local markdown-hide-markup t)
        (setq-local markdown-header-scaling t)
        (visual-line-mode 1)
        (read-only-mode 1)
        (set-buffer-modified-p nil))
      (switch-to-buffer buf)
      (kill-buffer (find-buffer-visiting file)))))

(add-to-list 'auto-mode-alist '("\\.ipynb\\'" . fundamental-mode))
(defun cmg/find-file-notebook-h ()
  (when (and buffer-file-name
             (string-match-p "\\.ipynb\\'" buffer-file-name))
    (cmg/view-notebook)))
(add-hook 'find-file-hook #'cmg/find-file-notebook-h)

;; ——————————————————————————————————————————————————————————————————
;; Markdown
;; ——————————————————————————————————————————————————————————————————

(setq markdown-header-scaling nil)
(setq markdown-header-scaling-values '(1.4 1.3 1.2 1.1 1.0 1.0))
(setq markdown-hide-markup nil)

;; Doom enables `markdown-fontify-code-blocks-natively', which re-runs each
;; fenced block's language major-mode through font-lock. In buffers with code
;; blocks this recomputes whole blocks on every keystroke, spiking CPU.
;;
;; The native fontifier's output is a pure function of (language, block-text):
;; it fontifies only the block substring in an isolated buffer and carries back
;; only the `face' property. So we memoize on that content key and skip
;; recomputation for fences whose text hasn't changed.
(after! markdown-mode
  (defvar +markdown-code-fontify-cache (make-hash-table :test 'equal :size 200)
    "Memoizes native code-block fontification, keyed on (LANG-MODE . BLOCK-TEXT).
Each value is a list of (REL-START REL-END FACE) runs relative to block start.")

  (defun +markdown-fontify-code-block-natively (lang start end)
    "Memoized replacement for `markdown-fontify-code-block-natively'.
Re-runs the language major-mode only when the fence's text changes; otherwise
reapplies cached faces. Output depends only on (LANG, text), so this is exact."
    (let ((lang-mode (if lang (markdown-get-lang-mode lang)
                       markdown-fontify-code-block-default-mode)))
      (when (fboundp lang-mode)
        (let* ((string (buffer-substring-no-properties start end))
               (modified (buffer-modified-p))
               (key (cons lang-mode string))
               (runs (gethash key +markdown-code-fontify-cache 'miss)))
          (remove-text-properties start end '(face nil))
          (when (eq runs 'miss)
            (setq runs nil)
            (with-current-buffer
                (get-buffer-create
                 (format " *markdown-code-fontification:%s*" (symbol-name lang-mode)))
              (let ((inhibit-modification-hooks nil))
                (delete-region (point-min) (point-max))
                (insert string " ")) ; trailing char forces a final property change
              (unless (eq major-mode lang-mode) (funcall lang-mode))
              (font-lock-ensure)
              (let ((pos (point-min)) next)
                (while (setq next (next-single-property-change pos 'face))
                  (let ((val (get-text-property pos 'face)))
                    (when val (push (list (1- pos) (1- next) val) runs)))
                  (setq pos next))))
            (setq runs (nreverse runs))
            (when (> (hash-table-count +markdown-code-fontify-cache) 256)
              (clrhash +markdown-code-fontify-cache)) ; bound memory
            (puthash key runs +markdown-code-fontify-cache))
          (pcase-dolist (`(,rs ,re ,face) runs)
            (put-text-property (+ start rs) (+ start re) 'face face (current-buffer)))
          (add-text-properties
           start end '(font-lock-fontified t fontified t font-lock-multiline t))
          (set-buffer-modified-p modified)))))

  (advice-add 'markdown-fontify-code-block-natively
              :override #'+markdown-fontify-code-block-natively)

  ;; `markdown-get-lang-mode' is called for every fenced block on every
  ;; fontification and calls `treesit-language-available-p' (which tries to load
  ;; the grammar) twice per block — the dominant cost (~90%) when editing near
  ;; code blocks. The language->mode mapping is stable for a session, so memoize.
  (defvar +markdown-lang-mode-cache (make-hash-table :test 'equal)
    "Memoizes `markdown-get-lang-mode' results, keyed on the language string.")
  (defun +markdown-get-lang-mode-memoize-a (fn lang)
    "Memoizing :around advice for `markdown-get-lang-mode'."
    (let ((cached (gethash lang +markdown-lang-mode-cache 'miss)))
      (if (eq cached 'miss)
          (puthash lang (funcall fn lang) +markdown-lang-mode-cache)
        cached)))
  (advice-add 'markdown-get-lang-mode :around #'+markdown-get-lang-mode-memoize-a))

;; `markdown-match-bold' asks "is this candidate inside inline code or a fenced
;; block?" for every `**' candidate, and each check scans outward through the
;; buffer. In a bold-dense document one fontification pass called
;; `markdown-code-block-at-pos' ~4000 times, so a single keystroke — which
;; invalidates the whole enclosing list, not one line — spent 50-160ms
;; refontifying the window before redisplay could paint.
;;
;; This plain regex assigns the same faces to the same groups in one pass, with
;; no buffer scanning: ~10ms for the same window. Narrower than the matcher it
;; replaces: `__bold__' no longer renders (only `**bold**'), bold spanning a
;; line break is not matched, and `**' inside an inline-code span is now
;; styled. The markup groups keep `markdown-markup-properties' so
;; `markdown-hide-markup' still works.
(after! markdown-mode
  (defconst +markdown-bold-keyword
    '("\\(\\*\\*\\)\\([^*\n]+?\\)\\(\\*\\*\\)"
      (1 markdown-markup-properties prepend)
      (2 'markdown-bold-face append)
      (3 markdown-markup-properties prepend))
    "Scan-free replacement for the `markdown-match-bold' font-lock keyword.")

  ;; Drop our own entry too, so a hot-reload re-running this block is a no-op.
  (setq-default markdown-mode-font-lock-keywords
                (cons +markdown-bold-keyword
                      (seq-remove
                       (lambda (kw)
                         (or (eq (and (consp kw) (car kw)) 'markdown-match-bold)
                             (equal kw +markdown-bold-keyword)))
                       (default-value 'markdown-mode-font-lock-keywords)))))

;; ——————————————————————————————————————————————————————————————————
;; SQL
;; ——————————————————————————————————————————————————————————————————

;; Load connections from gitignored file
(load (expand-file-name "sql-connections.el" doom-user-dir) t t)

;; Enable SQL in org-babel
(after! org
  (require 'ob-sql)
  (setq org-table-convert-region-max-lines 10000)
  (defun cmg/org-mode-h ()
    (visual-line-mode -1)
    (setq truncate-lines t))
  (add-hook 'org-mode-hook #'cmg/org-mode-h)
  (defun cmg/org-babel-after-execute-h ()
    ;; Store full data then truncate for display
    (save-excursion
      (when (re-search-forward "#\\+RESULTS:" nil t)
        (forward-line 1)
        (when (org-at-table-p)
          (let* ((tbl (org-table-to-lisp))
                 (truncated nil))
            ;; Store full table for inspector
            (setq-local cmg/sql-last-result
                        (mapcar (lambda (row)
                                  (if (listp row)
                                      (mapcar #'copy-sequence row)
                                    row))
                                tbl))
            ;; Truncate for display
            (dolist (row tbl)
              (when (listp row)
                (dotimes (i (length row))
                  (let ((cell (nth i row)))
                    (when (and (stringp cell)
                               (> (length cell) cmg/sql-max-column-width))
                      (setf (nth i row)
                            (concat (substring cell 0 cmg/sql-max-column-width) "..."))
                      (setq truncated t))))))
            (when truncated
              (delete-region (org-table-begin) (org-table-end))
              (insert (orgtbl-to-orgtbl tbl nil) "\n"))))))
    (when (buffer-modified-p) (save-buffer)))
  (add-hook 'org-babel-after-execute-hook #'cmg/org-babel-after-execute-h))

;; Sanitize SQL output: join broken lines and escape pipes in data
(defvar cmg/sql-sanitize-output nil)

(defadvice! cmg/ob-sql-enable-sanitize-a (orig-fn body params)
  "Enable output sanitization during SQL execution."
  :around #'org-babel-execute:sql
  (let ((cmg/sql-sanitize-output t))
    (funcall orig-fn body params)))

(defadvice! cmg/org-table-import-sanitize-a (orig-fn file separator)
  "Fix newlines within data and escape pipe characters before importing."
  :around #'org-table-import
  (if (not cmg/sql-sanitize-output)
      (funcall orig-fn file separator)
    (let ((clean-file (make-temp-file "sql-clean-")))
      (with-temp-buffer
        (insert-file-contents file)
        ;; Replace pipes in one pass on entire buffer
        (goto-char (point-min))
        (while (search-forward "|" nil t)
          (replace-match "¦" t t))
        ;; Process lines
        (let* ((header (buffer-substring-no-properties
                        (point-min) (progn (goto-char (point-min)) (line-end-position))))
               (n (cl-count ?\t header))
               (threshold (max 1 (- n 3)))
               (lines (split-string (buffer-string) "\n" t))
               (result nil)
               (current nil))
          (push (pop lines) result)
          (when (equal (car lines) "-")
            (push (pop lines) result))
          ;; Join continuation lines — short-circuit tab counting
          (dolist (line lines)
            (let ((tabs 0) (i 0) (len (length line)))
              (while (and (< tabs threshold) (< i len))
                (when (= (aref line i) ?\t) (cl-incf tabs))
                (cl-incf i))
              (if (>= tabs threshold)
                  (progn
                    (when current (push current result))
                    (setq current line))
                (setq current (if current (concat current " " line) line)))))
          (when current (push current result))
          (erase-buffer)
          (insert (mapconcat #'identity (nreverse result) "\n") "\n"))
        (write-region nil nil clean-file nil 'silent))
      (funcall orig-fn clean-file separator)
      (delete-file clean-file))))

;; Connection picker — select :dbconnection from minibuffer
(defun cmg/sql-set-connection ()
  "Set the :dbconnection for the current src block or file-level property."
  (interactive)
  (let* ((names (mapcar (lambda (c) (symbol-name (car c)))
                        sql-connection-alist))
         (choice (completing-read "Connection: " names nil t)))
    (save-excursion
      (if (org-in-src-block-p)
          ;; Inside a src block — update block header
          (progn
            (org-babel-goto-src-block-head)
            (let ((case-fold-search t))
              (if (re-search-forward ":dbconnection \\S-+" (line-end-position) t)
                  (replace-match (concat ":dbconnection " choice))
                (end-of-line)
                (insert " :dbconnection " choice))))
        ;; Outside a src block — update file-level property
        (goto-char (point-min))
        (if (re-search-forward "^#\\+PROPERTY:.*header-args:sql.*\\(:dbconnection \\S-+\\)" nil t)
            (replace-match (concat ":dbconnection " choice) nil nil nil 1)
          ;; Check if header-args:sql property exists but without :dbconnection
          (goto-char (point-min))
          (if (re-search-forward "^\\(#\\+PROPERTY:.*header-args:sql.*\\)$" nil t)
              (replace-match (concat (match-string 1) " :dbconnection " choice) nil nil)
            ;; No existing property — insert one
            (goto-char (point-min))
            (if (re-search-forward "^#\\+PROPERTY:" nil t)
                (progn (end-of-line) (insert "\n"))
              (when (re-search-forward "^#\\+TITLE:" nil t)
                (end-of-line)
                (insert "\n")))
            (insert "#+PROPERTY: header-args:sql :engine postgresql :dbconnection " choice)))))))

(defvar cmg/sql-max-column-width 40
  "Max display width for columns in SQL result tables.")

(defvar cmg/sql-default-limit 20
  "Default row limit for SQL queries. Set to nil to disable.")

(defun cmg/sql-query-has-limit-p (sql)
  "Return non-nil if SQL already contains a LIMIT clause."
  (string-match-p "\\bLIMIT\\b" (upcase sql)))

(defadvice! cmg/ob-sql-auto-limit-a (orig-fn body params)
  "Auto-append LIMIT to SQL queries that don't have one."
  :around #'org-babel-execute:sql
  (let ((body (if (and cmg/sql-default-limit
                       (not (cmg/sql-query-has-limit-p body)))
                  (concat (string-trim-right body "[; \t\n]+") "\nLIMIT " (number-to-string cmg/sql-default-limit) ";")
                body)))
    (funcall orig-fn body params)))

(defun cmg/sql-show-all ()
  "Re-execute the current SQL block without the auto-limit."
  (interactive)
  (let ((cmg/sql-default-limit nil))
    (org-babel-execute-src-block)))

(defvar-local cmg/sql-last-result nil
  "Full untruncated table data from the last SQL execution.")

(defun cmg/sql-inspect-row ()
  "Display the current org table row vertically in a side buffer."
  (interactive)
  (unless (org-at-table-p) (user-error "Not in a table"))
  (when (org-at-table-hline-p) (user-error "On a separator line"))
  (let* ((row-num (org-table-current-line))
         (headers (and cmg/sql-last-result
                       (car (cl-remove-if-not #'listp cmg/sql-last-result))))
         (data-rows (and cmg/sql-last-result
                         (cdr (cl-remove-if-not #'listp cmg/sql-last-result))))
         (full-row (and data-rows (nth (1- row-num) data-rows)))
         (values (or full-row
                     ;; Fallback: parse from table directly
                     (let ((line (buffer-substring-no-properties
                                  (line-beginning-position) (line-end-position))))
                       (when (string-match "^|\\(.*\\)|$" line)
                         (mapcar #'string-trim (split-string (match-string 1 line) "|"))))))
         (headers (or headers
                      (save-excursion
                        (goto-char (org-table-begin))
                        (let ((line (buffer-substring-no-properties
                                     (line-beginning-position) (line-end-position))))
                          (when (string-match "^|\\(.*\\)|$" line)
                            (mapcar #'string-trim (split-string (match-string 1 line) "|")))))))
         (buf (get-buffer-create "*SQL Row*")))
    (with-current-buffer buf
      (let ((inhibit-read-only t))
        (erase-buffer)
        (cl-loop for h in headers
                 for v in values
                 do (insert "* " h "\n" (or v "") "\n\n"))
        (org-mode)
        (visual-line-mode 1)
        (goto-char (point-min))
        (org-overview)
        (evil-local-set-key 'normal (kbd "q") #'quit-window)
        (read-only-mode 1)))
    (pop-to-buffer buf)))

(defun cmg/sql-insert-block ()
  "Insert a sql src block with SELECT and place cursor after it."
  (interactive)
  (end-of-line)
  (insert "\n#+begin_src sql\nSELECT \n#+end_src")
  (forward-line -1)
  (end-of-line))

(after! org
  ;; Unbind the old subtree prefix so we can reclaim "s" for SQL
  (map! :map org-mode-map
        :localleader
        "s" nil)
  (map! :map org-mode-map
        :localleader
        ;; Move tree/subtree from s to S
        (:prefix ("S" . "tree/subtree")
         "a" #'org-toggle-archive-tag
         "b" #'org-tree-to-indirect-buffer
         "c" #'org-clone-subtree-with-time-shift
         "d" #'org-cut-subtree
         "h" #'org-promote-subtree
         "j" #'org-move-subtree-down
         "k" #'org-move-subtree-up
         "l" #'org-demote-subtree
         "n" #'org-narrow-to-subtree
         "r" #'org-refile
         "s" #'org-sparse-tree
         "A" #'org-archive-subtree-default
         "N" #'widen
         "S" #'org-sort)
        ;; SQL menu
        (:prefix ("s" . "sql")
         "c" #'cmg/sql-set-connection
         "i" #'cmg/sql-insert-block
         "a" #'cmg/sql-show-all
         "r" #'cmg/sql-inspect-row))
  (evil-define-key* '(normal insert) org-mode-map
    (kbd "S-<return>") (lambda () (interactive)
                         (if (and (org-in-src-block-p)
                                  (string= "sql" (org-element-property :language (org-element-at-point))))
                             (org-babel-execute-src-block)
                           (org-return)))))

;; ——————————————————————————————————————————————————————————————————
;; Claude
;; ——————————————————————————————————————————————————————————————————

(defun cmg/open-claude-sidebar ()
  "Launch Claude in the sidebar drawer with absolute width control."
  (interactive)
  (let* ((buf-name (cmg/terminal-buffer-name "Claude"))
         (buf (get-buffer-create buf-name))
         (width cmg/sidebar-width)
         (needs-init (not (with-current-buffer buf (derived-mode-p 'vterm-mode)))))
    (with-current-buffer buf
      (setq default-directory (cmg/project-root)))
    ;; Display in sidebar first so vterm gets correct dimensions
    (let ((win (cmg/get-or-create-sidebar-window)))
      (switch-to-buffer buf))
    ;; Set fringes before vterm-mode so it reads correct dimensions
    (set-window-fringes (selected-window) 15 0)
    ;; Init vterm with claude as the shell so it launches directly and
    ;; exiting claude kills the process/buffer
    (when needs-init
      (let ((vterm-shell "bash -lc 'source ~/.bashrc; exec claude'"))
        (vterm-mode)))
    (when (bound-and-true-p persp-mode)
      (persp-add-buffer buf))
    (cmg/reindex-terminals)))

(defun cmg/diff-file-and-lines (beg end)
  "In a magit diff buffer, return (FILE START-LINE END-LINE) for the source file."
  (save-excursion
    (goto-char beg)
    (let ((file (magit-file-at-point))
          (hunk-start nil))
      (when file
        ;; Find the hunk header above point
        (when (re-search-backward "^@@ -[0-9,]+ \\+\\([0-9]+\\)" nil t)
          (setq hunk-start (string-to-number (match-string 1)))
          ;; Count lines from hunk header to selection, skipping removed lines
          (let ((line-offset 0)
                (hunk-header-pos (point)))
            (forward-line 1)
            (while (< (point) beg)
              (unless (looking-at-p "^-") ; skip removed lines
                (setq line-offset (1+ line-offset)))
              (forward-line 1))
            (let* ((start-line (+ hunk-start line-offset))
                   ;; Count selected lines, skipping removed lines
                   (selected-lines 0))
              (goto-char beg)
              (while (<= (point) end)
                (unless (looking-at-p "^-")
                  (setq selected-lines (1+ selected-lines)))
                (forward-line 1))
              (list file start-line (+ start-line (max 0 (1- selected-lines)))))))))))

(defun cmg/claude-send (text)
  "Send TEXT to the Claude terminal and focus it. Opens Claude if not running."
  (let ((buf (get-buffer (cmg/terminal-buffer-name "Claude"))))
    (unless buf
      (cmg/open-claude-sidebar)
      (setq buf (get-buffer (cmg/terminal-buffer-name "Claude"))))
    (when buf
      (with-current-buffer buf
        (vterm-send-string text))
      (let ((win (get-buffer-window buf)))
        (if win
            (select-window win)
          (cmg/open-claude-sidebar))))))

(defun cmg/claude-send-region (beg end)
  "Send a file reference (@filepath:lines) for the selected region or current line to Claude."
  (interactive
   (if (use-region-p)
       (list (region-beginning) (region-end))
     (list (line-beginning-position) (line-end-position))))
  (let* ((in-diff (derived-mode-p 'magit-diff-mode 'diff-mode 'magit-status-mode))
         (diff-info (when in-diff (cmg/diff-file-and-lines beg end)))
         (project-root (or (projectile-project-root) default-directory))
         (rel-file (cond
                    (diff-info (car diff-info))
                    ((buffer-file-name) (file-relative-name (buffer-file-name) project-root))
                    (t (buffer-name))))
         (start-line (if diff-info (nth 1 diff-info) (line-number-at-pos beg)))
         (end-line (if diff-info (nth 2 diff-info)
                    (save-excursion
                      (goto-char end)
                      (if (bolp) (1- (line-number-at-pos)) (line-number-at-pos))))))
    (cmg/claude-send (if (= start-line end-line)
                         (format "@%s:%d " rel-file start-line)
                       (format "@%s:%d-%d " rel-file start-line end-line)))))

(defun cmg/claude-send-file ()
  "Send the current file path as @filepath to Claude and switch to it."
  (interactive)
  (let* ((project-root (or (projectile-project-root) default-directory))
         (rel-file (if (buffer-file-name)
                       (file-relative-name (buffer-file-name) project-root)
                     (buffer-name))))
    (cmg/claude-send (format "@%s " rel-file))))

(defun cmg/claude-fix-error ()
  "Grab the Flycheck error at point and ask Claude to fix it."
  (interactive)
  (let ((errs (flycheck-overlay-errors-at (point))))
    (if errs
        (let* ((msg (flycheck-error-message (car errs)))
               (project-root (or (projectile-project-root) default-directory))
               (rel-file (if (buffer-file-name)
                             (file-relative-name (buffer-file-name) project-root)
                           (buffer-name)))
               (line (line-number-at-pos)))
          (cmg/claude-send
           (format "@%s:%d I'm getting this error: '%s'. How do I fix it?\n"
                   rel-file line msg)))
      (message "No Flycheck error found here!"))))

(defun cmg/insert-review-comment (beg end)
  "Insert a <!-- cmg: --> review comment for Claude.
With an active region, open the comment on a new line below the region
with a marker binding it to the selected lines — e.g. <!-- cmg (the 7
lines above): --> — anchored to the comment itself so it survives edits
elsewhere in the file; the region's text is left untouched.  With no
region, open a plain comment on a new line below point.  Either way,
enters insert mode inside the comment body."
  (interactive (if (use-region-p)
                   (list (region-beginning) (region-end))
                 (list nil nil)))
  (let ((span (and beg (count-lines beg end))))
    (when beg
      (goto-char end)
      ;; linewise selections end at the next line's start; step back
      (when (and (bolp) (> end beg)) (backward-char 1)))
    (end-of-line)
    (newline)
    (insert (cond ((null span) "<!-- cmg:  -->")
                  ((= span 1) "<!-- cmg (the line above):  -->")
                  (t (format "<!-- cmg (the %d lines above):  -->" span))))
    (backward-char 4)
    (evil-insert-state)))


;; ——————————————————————————————————————————————————————————————————
;; Sidebar
;; ——————————————————————————————————————————————————————————————————

;; Hide sidebar buffers from buffer switch list (SPC b b, etc.)
(add-to-list 'doom-unreal-buffer-functions #'cmg/sidebar-buffer-p)
(defadvice! +hide-sidebar-from-consult-a (fn &rest args)
  :around #'consult--buffer-query
  (cl-remove-if (lambda (item)
                  (cmg/sidebar-buffer-p
                   (if (stringp item) (get-buffer item) item)))
                (apply fn args)))

;; Disable live preview in buffer switchers (SPC b b, etc.) — Doom leaves the
;; buffer commands on consult's default `any' preview, which swaps the current
;; window's buffer as you move over candidates. nil = no preview at all.
(after! consult
  (consult-customize
   +vertico/switch-workspace-buffer consult-buffer consult-project-buffer
   :preview-key nil))

;; Make unsaved buffers obvious in the buffer switcher. Marginalia already
;; annotates each buffer with modeline-style flags (`**' = modified), but they
;; render dim and are easy to miss — recolor the `*' flags yellow + bold so
;; unsaved buffers stand out. Same characters, so no column shift. Covers
;; SPC b b, consult-buffer, and consult-project-buffer (all `buffer' category).
(defadvice! +marginalia-highlight-unsaved-a (annotation)
  :filter-return #'marginalia-annotate-buffer
  (if (stringp annotation)
      (replace-regexp-in-string
       "\\*"
       (lambda (m) (propertize m 'face `(:foreground ,(doom-color 'yellow) :weight bold)))
       annotation t t)
    annotation))

;; Minor mode with shared keybindings for all sidebar buffers
(define-minor-mode cmg/sidebar-mode
  "Minor mode for sidebar buffers (terminals, search, etc.)."
  :keymap (make-sparse-keymap))

(defvar-local cmg/bottom-terminal nil
  "Non-nil if this buffer is the bottom sidebar terminal.")

(defun cmg/split-sidebar-bottom ()
  "Split the sidebar vertically and open a terminal in the bottom half."
  (interactive)
  (when (cmg/sidebar-bottom-window-p (selected-window))
    (user-error "Already in the bottom pane"))
  (let* ((sidebar-height (window-height (selected-window)))
         (bottom-win (split-window (selected-window) (- sidebar-height (/ sidebar-height 4)) 'below))
         (ws (cmg/workspace-name))
         (buf (get-buffer-create (format "%s:Term:Bottom" ws))))
    (cmg/set-sidebar-window-params bottom-win)
    (set-window-parameter bottom-win 'side-drawer-bottom t)
    (select-window bottom-win)
    (switch-to-buffer buf)
    (set-window-fringes bottom-win 15 0)
    (with-current-buffer buf
      (setq default-directory (cmg/project-root)))
    (vterm-mode)
    (setq-local cmg/bottom-terminal t)
    (setq tab-line-format nil)
    (setq header-line-format " ")
    (face-remap-add-relative 'header-line
                             :background (doom-color 'bg)
                             :box nil :overline nil :underline nil
                             :height 0.3)
    (set-window-dedicated-p bottom-win t)
    (when (bound-and-true-p persp-mode)
      (persp-add-buffer buf))))

(defun cmg/sidebar-other-pane ()
  "Move to the other sidebar pane (top ↔ bottom), restoring split if maximized."
  (interactive)
  (when cmg/sidebar-saved-top-height
    (cmg/sidebar-toggle-maximize))
  (let ((target (if (cmg/sidebar-bottom-window-p (selected-window))
                    (cmg/sidebar-top-window)
                  (cmg/sidebar-bottom-window))))
    (when target (select-window target))))

(defvar cmg/sidebar-saved-top-height nil
  "Saved top pane height for sidebar maximize toggle.")

(defun cmg/sidebar-toggle-maximize ()
  "Maximize the current sidebar pane, or restore the previous split."
  (interactive)
  (let* ((top (cmg/sidebar-top-window))
         (bot (cmg/sidebar-bottom-window)))
    (when (and top bot)
      (let ((current (selected-window))
            (other (if (eq (selected-window) bot) top bot)))
        (if cmg/sidebar-saved-top-height
            ;; Restore
            (let ((delta (- cmg/sidebar-saved-top-height (window-height top))))
              (ignore-errors (window-resize top delta nil))
              (setq cmg/sidebar-saved-top-height nil)
              ;; Force vterm redraw: maximize top, redisplay, then restore
              (let ((grow (- (window-height bot) window-min-height)))
                (ignore-errors (window-resize top grow nil))
                (redisplay t)
                (ignore-errors (window-resize top (- grow) nil))))
          ;; Maximize
          (setq cmg/sidebar-saved-top-height (window-height top))
          (let ((delta (- (window-height other) window-min-height)))
            (ignore-errors (window-resize current delta nil))))))))

(evil-define-key* '(normal insert visual) cmg/sidebar-mode-map
  (kbd "C-c") (lambda () (interactive) (vterm-send-key "c" nil nil t))
  (kbd "C-x") (lambda () (interactive) (vterm-send-key "x" nil nil t))
  (kbd "C-t") #'cmg/open-new-sidebar-terminal
  (kbd "C-s") #'cmg/split-sidebar-bottom
  (kbd "C-m") #'cmg/sidebar-toggle-maximize
  (kbd "C-j") #'cmg/sidebar-other-pane
  (kbd "C-k") #'cmg/sidebar-other-pane
  ;; override Doom's insert-state C-n/C-p (corfu)
  (kbd "C-n") #'cmg/sidebar-next-tab
  (kbd "C-p") #'cmg/sidebar-prev-tab
  (kbd "C-h") #'evil-window-left
  (kbd "C-l") #'evil-window-right
  [M-left]  (lambda () (interactive) (vterm-send-key "b" nil t))
  [M-right] (lambda () (interactive) (vterm-send-key "f" nil t)))

;; Vim-style scrolling: C-u/C-d send PageUp/PageDown to terminal (insert mode only)
(evil-define-key* '(insert) cmg/sidebar-mode-map
  (kbd "C-u") (lambda () (interactive) (vterm-send-string "\e[5~"))
  (kbd "C-d") (lambda () (interactive) (vterm-send-string "\e[6~")))

(evil-define-key* '(normal) cmg/sidebar-mode-map
  (kbd "[f") #'cmg/vterm-prev-file-ref
  (kbd "]f") #'cmg/vterm-next-file-ref)

;; Make the dashboard buffer unkillable
(add-hook 'kill-buffer-query-functions
          (lambda () (not (eq (current-buffer) (doom-fallback-buffer)))))

;; Prevent sidebar buffers from appearing in non-sidebar windows
(defun cmg/non-sidebar-buffer-predicate (buf)
  "Return non-nil unless BUF is a sidebar buffer.
Stops `other-buffer' and `switch-to-prev-buffer' from ever auto-selecting a
terminal or search buffer: landing one in a main window makes
`cmg/sidebar-window-p' reclassify that window as a sidebar, which drops it
out of `cmg/main-windows' and wedges the layout.  Excluding them everywhere
costs nothing, because the sidebar's own panes are filled by explicit
`switch-to-buffer' and `set-window-buffer' calls, neither of which consults
this predicate."
  (not (cmg/sidebar-buffer-p buf)))

(defun cmg/set-frame-buffer-predicate-h (frame)
  "Install the sidebar filter on FRAME, re-composing persp-mode's own filter.
`persp-set-frame-buffer-predicate' wraps whichever `buffer-predicate' it
finds in its perspective check, so ask it to re-wrap after every install.
Setting the parameter alone drops that check — on each config reload as well
as at startup — and `other-buffer' then pulls buffers from other
perspectives into a main window when one needs a replacement buffer."
  (let ((frame (or frame (selected-frame))))
    (set-frame-parameter frame 'buffer-predicate #'cmg/non-sidebar-buffer-predicate)
    (when (fboundp 'persp-set-frame-buffer-predicate)
      (persp-set-frame-buffer-predicate frame))))

(cmg/set-frame-buffer-predicate-h (selected-frame))
(add-hook 'after-make-frame-functions #'cmg/set-frame-buffer-predicate-h)

;; Force sidebar buffers to only display in sidebar windows
(defun cmg/display-in-sidebar (buf alist)
  "Display BUF in the sidebar window, never in the main area."
  (let ((win (cmg/get-or-create-sidebar-window)))
    (window--display-buffer buf win 'reuse alist)
    win))
(add-to-list 'display-buffer-alist
             '((lambda (buf _action)
                 (cmg/sidebar-buffer-p (if (stringp buf) (get-buffer buf) buf)))
               (cmg/display-in-sidebar)))

;; Mark sidebar windows as dedicated to prevent non-sidebar buffers opening there
(defun cmg/maybe-dedicate-sidebar-window ()
  "Set sidebar window as dedicated if showing a sidebar buffer."
  (dolist (win (window-list))
    (when (cmg/sidebar-window-p win)
      (set-window-dedicated-p win t))))
(defun cmg/window-buffer-change-h (_) (cmg/maybe-dedicate-sidebar-window))
(add-hook 'window-buffer-change-functions #'cmg/window-buffer-change-h)

;; ——————————————————————————————————————————————————————————————————
;; Deadgrep
;; ——————————————————————————————————————————————————————————————————
(after! doom-modeline
  (doom-modeline-def-segment deadgrep-hints
    (concat
     (propertize " /" 'face `(:foreground ,(doom-color 'fg) :weight bold))
     (propertize " search  " 'face `(:foreground ,(doom-color 'base7)))
     (propertize "t" 'face `(:foreground ,(doom-color 'fg) :weight bold))
     (propertize " type  " 'face `(:foreground ,(doom-color 'base7)))
     (propertize "c" 'face `(:foreground ,(doom-color 'fg) :weight bold))
     (propertize " case  " 'face `(:foreground ,(doom-color 'base7)))
     (propertize "f" 'face `(:foreground ,(doom-color 'fg) :weight bold))
     (propertize " files" 'face `(:foreground ,(doom-color 'base7)))))

  (doom-modeline-def-modeline 'deadgrep
    '(bar deadgrep-hints)
    '()))

(after! deadgrep
  (setq deadgrep-display-buffer-function
        (lambda (buf)
          (let ((win (cmg/get-or-create-sidebar-window)))
            (switch-to-buffer buf)
            (set-window-dedicated-p win t))))

  ;; Never prompt about deadgrep processes on exit
  (defun cmg/deadgrep-no-exit-prompt-a (&rest _)
    (when-let ((proc (get-buffer-process (current-buffer))))
      (set-process-query-on-exit-flag proc nil)))
  (advice-add 'deadgrep--start :after #'cmg/deadgrep-no-exit-prompt-a)

  (defun cmg/deadgrep-mode-h ()
    (cmg/sidebar-mode 1)
    ;; Don't prompt when killing deadgrep buffers
    (when-let ((proc (get-buffer-process (current-buffer))))
      (set-process-query-on-exit-flag proc nil))
    (setq tab-line-format '(:eval (cmg/get-terminal-tabs)))
    (setq header-line-format " ")
    (doom-modeline-set-modeline 'deadgrep)
    (face-remap-add-relative 'header-line
                             :background (doom-color 'bg)
                             :box nil :overline nil :underline nil
                             :height 0.3)
    (face-remap-add-relative 'tab-line :background (doom-color 'bg)))
  (add-hook 'deadgrep-mode-hook #'cmg/deadgrep-mode-h)

  (defun cmg/deadgrep-disable-snipe-h () (evil-snipe-local-mode -1))
  (add-hook 'deadgrep-mode-hook #'cmg/deadgrep-disable-snipe-h)
  (evil-define-key* 'normal deadgrep-mode-map
    "q" #'ignore
    "/" #'deadgrep-search-term
    "c" #'deadgrep-cycle-search-case
    "t" #'deadgrep-cycle-search-type
    "f" (cmd! (let* ((current (when (eq (car-safe deadgrep--file-type) 'glob)
                                (cdr deadgrep--file-type)))
                     (input (read-from-minibuffer
                             "Globs (*.py, !*.{json,lock}, !etl/, space-separated): "
                             current)))
                (if (string-empty-p input)
                    (setq deadgrep--file-type 'all)
                  (setq deadgrep--file-type (cons 'glob input)))
                (deadgrep-restart))))

  ;; Support multiple space-separated globs
  (defadvice! +deadgrep-multi-glob-a (orig-fn &rest args)
    :around #'deadgrep--arguments
    (let ((result (apply orig-fn args)))
      (when (and (eq (car-safe deadgrep--file-type) 'glob)
                 (string-match-p " " (cdr deadgrep--file-type)))
        (setq result (cl-remove-if (lambda (a) (string-prefix-p "--glob=" a)) result))
        (dolist (glob (split-string (cdr deadgrep--file-type)))
          (push (format "--glob=%s" glob) result)))
      result))

  (defadvice! +deadgrep-open-in-main-a (fn open-fn)
    :around #'deadgrep--visit-result
    (let ((search-dir default-directory))
      (funcall fn
               (lambda (file-name)
                 (let ((win (car (cmg/main-windows))))
                   (when win (select-window win))
                   (let ((default-directory search-dir))
                     (find-file file-name))))))))

;; ——————————————————————————————————————————————————————————————————
;; Terminal
;; ——————————————————————————————————————————————————————————————————

(setq vterm-shell "/bin/bash")
(setq vterm-kill-buffer-on-exit t)

(defun cmg/open-new-sidebar-terminal ()
  "Add a terminal to the existing sidebar, or create one if none exists."
  (interactive)
  (let* ((ws (cmg/workspace-name))
         (buf (generate-new-buffer (format "%s:Term:new" ws)))
         (win (cmg/sidebar-top-window)))
    (with-current-buffer buf
      (setq default-directory (cmg/project-root)))
    (if (and win (window-live-p win))
        (progn
          (select-window win)
          (set-window-dedicated-p win nil)
          (switch-to-buffer buf)
          (set-window-fringes (selected-window) 15 0)
          (vterm-mode)
          (when (bound-and-true-p persp-mode)
            (persp-add-buffer buf))
          (cmg/reindex-terminals))
      ;; No sidebar exists — create fresh
      (kill-buffer buf)
      (cmg/create-sidebar-terminal))))

(defun cmg/toggle-terminal-sidebar ()
  "Toggle the terminal sidebar, scoped to current workspace."
  (interactive)
  (let ((sidebar-window (cmg/sidebar-top-window)))
    (if sidebar-window
        (delete-window sidebar-window)
      (let ((existing-term (car (cmg/workspace-sidebar-buffers))))
        (if existing-term
            (let ((win (cmg/get-or-create-sidebar-window)))
              (switch-to-buffer existing-term))
          (cmg/open-new-sidebar-terminal))))))


;; File path navigation in terminal buffers
(defvar cmg/file-path-regexp
  "\\(?:^\\|[[:space:]\"'(]\\)\\(\\(?:\\./\\|/\\|[a-zA-Z_][a-zA-Z0-9_.-]*/\\)[a-zA-Z0-9_./-]+\\.[a-zA-Z0-9]+\\(?::[0-9]+\\)?\\)"
  "Regexp matching file paths like ./foo/bar.py, path/to/file.py:123, /abs/path.py")

(defun cmg/vterm-prev-file-ref ()
  "Jump to the previous file path reference in the terminal buffer."
  (interactive)
  (unless vterm-copy-mode (vterm-copy-mode 1))
  (if (re-search-backward cmg/file-path-regexp nil t)
      (goto-char (match-beginning 1))
    (message "No more file references")))

(defun cmg/vterm-next-file-ref ()
  "Jump to the next file path reference in the terminal buffer."
  (interactive)
  (unless vterm-copy-mode (vterm-copy-mode 1))
  (forward-char 1)
  (if (re-search-forward cmg/file-path-regexp nil t)
      (goto-char (match-beginning 1))
    (backward-char 1)
    (message "No more file references")))

(defun cmg/vterm-open-file-at-point ()
  "Open the file path at point in the main window."
  (interactive)
  (let* ((text (thing-at-point 'filename t))
         (parts (when text (split-string text ":")))
         (file (car parts))
         (line (when (cadr parts) (string-to-number (cadr parts))))
         (project-root (or (projectile-project-root) default-directory))
         (full-path (when file
                      (if (file-name-absolute-p file) file
                        (expand-file-name file project-root)))))
    (if (and full-path (file-exists-p full-path))
        (let ((win (car (cmg/main-windows))))
          (when win
            (select-window win)
            (find-file full-path)
            (when line (goto-char (point-min)) (forward-line (1- line)))))
      (message "File not found: %s" (or file "no path at point")))))

(defun cmg/vterm-sidebar-cleanup-h ()
  "Handle window management when a sidebar terminal is killed."
  (when (and (derived-mode-p 'vterm-mode)
             (cmg/sidebar-buffer-p (current-buffer)))
    (let ((win (get-buffer-window (current-buffer)))
          (ws-name (cmg/workspace-name)))
      (when win
        ;; Schedule cleanup after buffer is actually dead
        (run-at-time "0.05 sec" nil
                     (lambda ()
                       (let* ((prefix (concat ws-name ":"))
                              (remaining (cl-remove-if-not
                                          (lambda (b)
                                            (and (buffer-live-p b)
                                                 (string-prefix-p prefix (buffer-name b))
                                                 (cmg/sidebar-buffer-p b)))
                                          (buffer-list))))
                         (if (null remaining)
                             (when (window-live-p win)
                               (delete-window win))
                           (when (window-live-p win)
                             (set-window-dedicated-p win nil)
                             (set-window-buffer win (car remaining))))))))))
  t)

(add-hook 'kill-buffer-query-functions #'cmg/vterm-sidebar-cleanup-h)

;; Clean up vterm copies — remove fake newlines from terminal wrapping

(defun cmg/vterm-clean-kill-ring ()
  "Clean vterm copy artifacts from the latest kill-ring entry.
Strips trailing whitespace, dedents by common indent, and joins
lines that were split by terminal overflow (1-space indent after dedent)."
  (when kill-ring
    (let* ((text (car kill-ring))
           (result
            (with-temp-buffer
              (insert text)
              ;; Strip trailing whitespace
              (goto-char (point-min))
              (while (re-search-forward "[ \t]+$" nil t)
                (replace-match ""))
              ;; Dedent by common indent
              (goto-char (point-min))
              (let ((min-indent most-positive-fixnum))
                (while (not (eobp))
                  (unless (looking-at-p "^$")
                    (setq min-indent (min min-indent (current-indentation))))
                  (forward-line 1))
                (when (and (> min-indent 0) (< min-indent most-positive-fixnum))
                  (goto-char (point-min))
                  (while (not (eobp))
                    (unless (looking-at-p "^$")
                      (delete-char (min min-indent (current-indentation))))
                    (forward-line 1))))
              ;; Join 1-space-indented lines with previous line.
              ;; After dedent, terminal-overflow wraps leave exactly 1 space
              ;; of indent (original space from the text).
              (goto-char (point-min))
              (while (not (eobp))
                (if (and (= (current-indentation) 1)
                         (not (looking-at-p "^$"))
                         (not (bobp)))
                    (delete-region (1- (point)) (point))
                  (forward-line 1)))
              (buffer-string))))
      (setcar kill-ring result)
      (when interprogram-cut-function
        (funcall interprogram-cut-function result)))))

;; Also clean up on Cmd-c in vterm
(after! vterm
  ;; Remove Doom's hook that hides the modeline in vterm
  (remove-hook 'vterm-mode-hook #'mode-line-invisible-mode)
  (define-key vterm-mode-map (kbd "s-c")
              (lambda () (interactive)
                (when (use-region-p)
                  (kill-new (buffer-substring (region-beginning) (region-end)))
                  (cmg/vterm-clean-kill-ring))))
  (define-key vterm-copy-mode-map (kbd "y")
              (lambda () (interactive)
                (call-interactively #'evil-yank)
                (cmg/vterm-clean-kill-ring))))

(map! :leader :g "C-t" nil) ;; Kill the workspace-new global binding

(defun cmg/sidebar-next-tab ()
  "Switch to the next sidebar buffer in order."
  (interactive)
  (when cmg/bottom-terminal (user-error "Use C-k to switch to top pane"))
  (let* ((all-terms (cl-sort (cl-remove-if (lambda (b) (buffer-local-value 'cmg/bottom-terminal b))
                                           (cmg/workspace-sidebar-buffers))
                             #'string-lessp :key #'buffer-name))
         (current (current-buffer))
         (pos (cl-position current all-terms))
         ;; Find next index, wrap around to 0 if at the end
         (next-pos (if (and pos (< (1+ pos) (length all-terms)))
                       (1+ pos)
                     0))
         (next-buf (nth next-pos all-terms))
         (win (selected-window)))
    (when next-buf
      (set-window-dedicated-p win nil)
      (switch-to-buffer next-buf)
      (set-window-dedicated-p win t))))

(defun cmg/sidebar-prev-tab ()
  "Switch to the previous sidebar buffer in order."
  (interactive)
  (when cmg/bottom-terminal (user-error "Use C-k to switch to top pane"))
  (let* ((all-terms (cl-sort (cl-remove-if (lambda (b) (buffer-local-value 'cmg/bottom-terminal b))
                                           (cmg/workspace-sidebar-buffers))
                             #'string-lessp :key #'buffer-name))
         (current (current-buffer))
         (pos (cl-position current all-terms))
         ;; Find prev index, wrap around to the end if at the start
         (prev-pos (if (and pos (> pos 0))
                       (1- pos)
                     (1- (length all-terms))))
         (prev-buf (nth prev-pos all-terms))
         (win (selected-window)))
    (when prev-buf
      (set-window-dedicated-p win nil)
      (switch-to-buffer prev-buf)
      (set-window-dedicated-p win t))))

(defun cmg/reindex-terminals ()
  "Rename generic terminals in the current workspace sequentially."
  (interactive)
  (let* ((ws (cmg/workspace-name))
         (prefix (concat ws ":"))
         (term-prefix (concat prefix "Term:"))
         ;; Only this workspace's vterm buffers
         (ws-vterm-buffers (cl-remove-if-not
                            (lambda (buf)
                              (and (buffer-live-p buf)
                                   (with-current-buffer buf (eq major-mode 'vterm-mode))
                                   (string-prefix-p prefix (buffer-name buf))))
                            (buffer-list)))
         (special-terms (cl-remove-if (lambda (b) (string-prefix-p term-prefix (buffer-name b)))
                                      ws-vterm-buffers))
         (generic-terms (cl-sort
                         (cl-remove-if-not (lambda (b) (and (string-prefix-p term-prefix (buffer-name b))
                                                            (not (buffer-local-value 'cmg/bottom-terminal b))))
                                           ws-vterm-buffers)
                         #'string-lessp :key #'buffer-name))
         (counter 1))
    ;; Clean up special buffer suffixes
    (dolist (buf special-terms)
      (with-current-buffer buf
        (rename-buffer (buffer-name) t)))
    ;; Temp names to avoid collisions
    (let ((i 0))
      (dolist (buf generic-terms)
        (with-current-buffer buf
          (rename-buffer (format " %s-term-tmp-%d" ws (cl-incf i)) t))))
    ;; Final sequential names
    (dolist (buf generic-terms)
      (with-current-buffer buf
        (rename-buffer (format "%s:Term:%d" ws counter))
        (setq counter (1+ counter))))))

(after! vterm
  ;; 1. THE EXCEPTIONS
  ;; These keys are "stolen" from the terminal so Emacs/Doom can use them.
  ;; We MUST include C-t, C-n, C-p, C-h, and C-l here.
  (setq vterm-keymap-exceptions
        '("C-t" "C-n" "C-p" "C-h" "C-l" "C-u" "C-x" "M-x"))

  ;; Sidebar keybindings handled by cmg/sidebar-mode

  ;; Normal mode (copy-mode) overrides
  (evil-define-key* 'normal vterm-copy-mode-map
    [escape] (lambda () (interactive) (vterm-copy-mode -1) (vterm-send-key "<escape>"))
    (kbd "[f") #'cmg/vterm-prev-file-ref
    (kbd "]f") #'cmg/vterm-next-file-ref
    (kbd "gf") #'cmg/vterm-open-file-at-point)

  ;; Shift-Enter sends Option-Enter (newline in Claude Code)
  (map! :map vterm-mode-map
        :ni "S-<return>" (lambda () (interactive) (vterm-send-key "\C-m" nil t)))

  ;; M-left/M-right word navigation handled by cmg/sidebar-mode

  ;; 3. THE SHELL SIGNALS (Raw Passthrough)
  ;; We do NOT put these in exceptions because we want vterm to
  ;; use its internal functions to send them to the shell process.
  (define-key vterm-mode-map (kbd "C-c") (lambda () (interactive) (vterm-send-key "c" nil nil t)))
  (define-key vterm-mode-map (kbd "C-g") (lambda () (interactive) (vterm-send-key "<escape>")))
  (define-key vterm-mode-map (kbd "C-d") #'vterm-send-C-d)
  (define-key vterm-mode-map (kbd "C-z") #'vterm-send-C-z)

  ;; Normal mode = copy mode (navigate text), insert mode = terminal input
  (defun cmg/vterm-evil-normal-h ()
    (when (derived-mode-p 'vterm-mode) (vterm-copy-mode 1)))
  (defun cmg/vterm-evil-insert-h ()
    (when (derived-mode-p 'vterm-mode) (vterm-copy-mode -1)))
  (defun cmg/vterm-evil-state-setup-h ()
    (add-hook 'evil-normal-state-entry-hook #'cmg/vterm-evil-normal-h nil t)
    (add-hook 'evil-insert-state-entry-hook #'cmg/vterm-evil-insert-h nil t))
  (add-hook 'vterm-mode-hook #'cmg/vterm-evil-state-setup-h)

  ;; When leaving vterm: exit copy-mode so output flows
  ;; When entering vterm: switch to insert mode
  (defun cmg/vterm-window-selection-h (_)
    ;; Unfreeze non-selected vterm windows
    (dolist (win (window-list))
      (with-current-buffer (window-buffer win)
        (when (and (derived-mode-p 'vterm-mode)
                   vterm-copy-mode
                   (not (eq win (selected-window))))
          (vterm-copy-mode -1))))
    ;; Enter insert mode when arriving at a vterm
    (when (derived-mode-p 'vterm-mode)
      (evil-insert-state)))
  (add-hook 'window-selection-change-functions #'cmg/vterm-window-selection-h))

(defun cmg/get-terminal-tabs ()
  "Return a propertized string of all sidebar buffers styled as tabs."
  (let* ((all-terminals (cmg/workspace-sidebar-buffers))
         ;; Exclude bottom terminal, sort by name (Claude first, then Term:1, Term:2, etc.)
         (filtered (cl-remove-if (lambda (b) (buffer-local-value 'cmg/bottom-terminal b))
                                 all-terminals))
         (sorted-terms (cl-sort filtered #'string-lessp :key #'buffer-name)))
    (concat
     " "
     (mapconcat
      (lambda (buf)
        (let* ((display-name (cmg/terminal-display-name buf))
               (is-active (eq buf (current-buffer)))
               (bg-color (doom-color 'bg-alt))
               (fg-color (if is-active (doom-color 'fg) (doom-color 'base5)))
               (weight (if is-active 'bold 'normal)))
          (propertize (format "  %s  " display-name)
                      'face `(:background ,bg-color :foreground ,fg-color :weight ,weight)
                      'help-echo "Click to switch to this terminal"
                      'local-map (let ((map (make-sparse-keymap)))
                                   (define-key map [tab-line mouse-1]
                                     (lambda () (interactive) (switch-to-buffer buf)))
                                   map))))
      sorted-terms " "))))

(defun cmg/vterm-mode-h ()
  ;; Keybindings for all vterms (C-h, C-l, C-t, etc.)
  (cmg/sidebar-mode 1)
  ;; Sidebar-only visual settings
  (when (cmg/sidebar-buffer-p (current-buffer))
    (setq tab-line-format '(:eval (cmg/get-terminal-tabs)))
    (setq header-line-format " ")
    (face-remap-add-relative 'header-line
                             :background (doom-color 'bg)
                             :box nil :overline nil :underline nil
                             :height 0.3)
    (face-remap-add-relative 'tab-line :background (doom-color 'bg))
    (face-remap-add-relative 'hl-line :background (doom-color 'bg))
    (set-window-fringes (selected-window) 15 0))
  ;; Universal vterm settings
  (doom-modeline-set-modeline 'vterm)
  (let ((dt (make-display-table)))
    (aset dt 160 [32])
    (aset dt 9210 [?●])
    (setq-local buffer-display-table dt))
  (display-line-numbers-mode -1)
  (set-process-query-on-exit-flag (get-buffer-process (current-buffer)) nil)
  (setq-local cursor-in-non-selected-windows nil)
  ;; Hide Emacs cursor in Claude buffers in insert mode only
  (when (string-match-p ":Claude$" (buffer-name))
    (setq-local evil-insert-state-cursor '(nil nil))
    (setq-local cursor-type nil)))
(add-hook 'vterm-mode-hook #'cmg/vterm-mode-h)

;; Start vterms with a clean environment — like a fresh terminal, not inheriting Emacs state
(defadvice! cmg/vterm-clean-env-a (orig-fn &rest args)
  "Start vterm with a minimal environment, letting .bashrc set everything up."
  :around #'vterm-mode
  (let ((process-environment
         (list (format "HOME=%s" (getenv "HOME"))
               (format "USER=%s" (getenv "USER"))
               (format "SHELL=%s" (or (getenv "SHELL") "/bin/bash"))
               (format "LANG=%s" (or (getenv "LANG") "en_US.UTF-8"))
               "TERM=xterm-256color"
               "PATH=/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin"
               "INSIDE_EMACS=vterm"
               (format "EMACS_VTERM_PATH=%s" (getenv "EMACS_VTERM_PATH")))))
    (apply orig-fn args)))

;; Track which vterm buffer is focused for tab-line rendering
;; (selected-window is unreliable during redisplay — Emacs temporarily selects the drawn window)
(defvar-local cmg/vterm-focused nil "Whether this vterm buffer's window is focused.")

(defun cmg/update-vterm-focus ()
  "Update focus tracking and force tab-line redraw in all vterm windows."
  (let ((focused-buf (window-buffer (selected-window))))
    (dolist (win (window-list))
      (with-current-buffer (window-buffer win)
        (when (derived-mode-p 'vterm-mode)
          (setq cmg/vterm-focused (eq (current-buffer) focused-buf))
          (force-mode-line-update))))))
(defun cmg/vterm-focus-h (_) (cmg/update-vterm-focus))
(add-hook 'window-selection-change-functions #'cmg/vterm-focus-h)
(add-hook 'evil-normal-state-entry-hook #'cmg/update-vterm-focus)
(add-hook 'evil-insert-state-entry-hook #'cmg/update-vterm-focus)
(add-hook 'evil-visual-state-entry-hook #'cmg/update-vterm-focus)
(add-hook 'doom-switch-buffer-hook #'cmg/update-vterm-focus)

;; Allow opening files from vterm via `open <file>`
(defun cmg/vterm-find-file (file)
  "Open FILE in the main (non-sidebar) window."
  (let ((win (car (cmg/main-windows))))
    (when win (select-window win))
    (find-file file)))
(after! vterm
  (add-to-list 'vterm-eval-cmds '("find-file" cmg/vterm-find-file)))
;; Undedicate window before vterm kills the buffer on exit; close bottom split
(defun cmg/vterm-exit-cleanup (buf _event)
  (when-let ((win (and (buffer-live-p buf)
                        (get-buffer-window buf))))
    (set-window-dedicated-p win nil)
    ;; Close the bottom split if this is the bottom terminal, focus top sidebar
    (when (buffer-local-value 'cmg/bottom-terminal buf)
      (setq cmg/sidebar-saved-top-height nil)
      (let ((top (cmg/sidebar-top-window)))
        (run-at-time "0.01 sec" nil
                     (lambda ()
                       (when (window-live-p win) (delete-window win))
                       (when (and top (window-live-p top)) (select-window top))))))))
(after! vterm
  (add-to-list 'vterm-exit-functions #'cmg/vterm-exit-cleanup))
(add-hook 'vterm-exit-hook #'cmg/reindex-terminals)
;; Also catch if the buffer is killed manually without the process exiting
(defun cmg/kill-buffer-sidebar-h ()
  (when (cmg/sidebar-buffer-p (current-buffer))
    (let* ((win (get-buffer-window (current-buffer)))
           (remaining (cl-remove (current-buffer)
                                 (cmg/workspace-sidebar-buffers))))
      (when win
        (if remaining
            (set-window-buffer win (car remaining))
          (run-at-time "0.01 sec" nil
                       (lambda () (when (window-live-p win)
                                    (delete-window win)))))))
    (run-at-time "0.1 sec" nil #'cmg/reindex-terminals)))
(add-hook 'kill-buffer-hook #'cmg/kill-buffer-sidebar-h)

;; ——————————————————————————————————————————————————————————————————
;; Top Bar
;; ——————————————————————————————————————————————————————————————————
(defvar cmg/hw-memsize nil)
(defvar cmg/hw-ncpu nil)
(defvar cmg/net-prev-in 0)
(defvar cmg/net-prev-out 0)
(defvar cmg/net-prev-time nil)
(defvar cmg/tab-bar-stats-cache "")
(defvar cmg/next-event-cache "")
(defvar cmg/tab-bar-branch-cache "")

;; Pure stats core (functional core); this file is the imperative shell.
(load! "tab-bar-stats")
(defvar cmg/tab-bar-stats-process nil
  "The in-flight async stats subprocess, or nil.")
(defvar cmg/tab-bar-stats-process-start nil
  "`float-time' when `cmg/tab-bar-stats-process' was launched.")
(defconst cmg/tab-bar-stats-deadline 5.0
  "Seconds after which a still-running stats subprocess is killed.")

(defun cmg/format-bytes-rate (bps)
  "Format BPS as human-readable rate (max 4 chars)."
  (cond
   ((>= bps (* 1024 1024 1024)) (format "%.0fG" (/ bps (* 1024.0 1024 1024))))
   ((>= bps (* 1024 1024)) (format "%.0fM" (/ bps (* 1024.0 1024))))
   ((>= bps 1024) (format "%.0fK" (/ bps 1024.0)))
   (t (format "%dB" (round bps)))))

(defun cmg/pad-stat (str width)
  "Right-pad STR to WIDTH and apply base7 face."
  (propertize (truncate-string-to-width (concat str (make-string width ?\s)) width)
              'face `(:foreground ,(doom-color 'base7))))

(defun cmg/parse-applescript (raw)
  "Parse AppleScript calendar output into a display string."
  (if (string-empty-p raw)
      ""
    (let ((sections (split-string raw "|||" t))
          current-text next-text)
      (dolist (s sections)
        (let ((fields (split-string s "|:|")))
          (cond
           ((and (string= (car fields) "CURRENT") (>= (length fields) 4))
            (setq current-text
                  (propertize (format "Current ▸ %s (%s-%s)"
                                      (nth 1 fields) (nth 2 fields) (nth 3 fields))
                              'face `(:foreground ,(doom-color 'fg) :weight bold))))
           ((and (string= (car fields) "NEXT") (>= (length fields) 5))
            (let ((mins (string-to-number (nth 1 fields))))
              (setq next-text
                    (propertize (format "Next ▸ %s (%s-%s)"
                                        (nth 2 fields) (nth 3 fields) (nth 4 fields))
                                'face (if (<= mins 5)
                                          `(:foreground ,(doom-color 'yellow))
                                        `(:foreground ,(doom-color 'base7))))))))))
      (cond
       ((and current-text next-text) (concat "Calendar — " current-text "  —  " next-text))
       (current-text (concat "Calendar — " current-text))
       (next-text (concat "Calendar — " next-text))
       (t "")))))

(defun cmg/parse-icalbuddy (raw)
  "Parse icalBuddy output into a display string."
  (if (string-empty-p raw)
      ""
    (let* ((now (float-time))
           (lines (split-string raw "\n" t))
           current-text next-text)
      (while lines
        (let ((time-line (string-trim (pop lines)))
              (title-line (if lines (string-trim (pop lines)) "")))
          (when (string-match "\\([0-9]+:[0-9]+\\) - \\([0-9]+:[0-9]+\\)" time-line)
            (let* ((start-str (match-string 1 time-line))
                   (end-str (match-string 2 time-line))
                   (start-h (string-to-number (car (split-string start-str ":"))))
                   (start-m (string-to-number (cadr (split-string start-str ":"))))
                   (end-h (string-to-number (car (split-string end-str ":"))))
                   (end-m (string-to-number (cadr (split-string end-str ":"))))
                   (now-decoded (decode-time))
                   (start-time (float-time (encode-time 0 start-m start-h
                                                        (nth 3 now-decoded)
                                                        (nth 4 now-decoded)
                                                        (nth 5 now-decoded))))
                   (end-time (float-time (encode-time 0 end-m end-h
                                                      (nth 3 now-decoded)
                                                      (nth 4 now-decoded)
                                                      (nth 5 now-decoded))))
                   (fmt-start (cmg/fmt-time start-h start-m))
                   (fmt-end (cmg/fmt-time end-h end-m)))
              (cond
               ((and (<= start-time now) (>= end-time now) (not current-text))
                (setq current-text (format "Current ▸ %s (%s-%s)" title-line fmt-start fmt-end)))
               ((and (> start-time now) (not next-text))
                (setq next-text (format "Next ▸ %s (%s-%s)" title-line fmt-start fmt-end))))))))
      (cond
       ((and current-text next-text) (format "Calendar — %s  —  %s" current-text next-text))
       (current-text (format "Calendar — %s" current-text))
       (next-text (format "Calendar — %s" next-text))
       (t "")))))

(defun cmg/fmt-time (h m)
  "Format H:M as 12-hour time string."
  (let ((ampm (if (>= h 12) "PM" "AM"))
        (h12 (cond ((> h 12) (- h 12)) ((= h 0) 12) (t h))))
    (if (= m 0)
        (format "%d%s" h12 ampm)
      (format "%d:%02d%s" h12 m ampm))))

(defun cmg/update-next-event ()
  "Fetch today's calendar events asynchronously via AppleScript."
  (let ((buf (get-buffer-create " *next-event*")))
    (with-current-buffer buf (erase-buffer))
    (set-process-query-on-exit-flag
     (make-process
      :name "next-event"
      :buffer buf
      :command (list "osascript" (expand-file-name "read-cal.scpt" doom-private-dir))
      :sentinel
      (lambda (proc _event)
        (when (eq (process-status proc) 'exit)
          (let ((raw (string-trim (with-current-buffer (process-buffer proc)
                                    (buffer-string)))))
            (setq cmg/next-event-cache
                  (if (and (not (string-empty-p raw))
                           (or (string-prefix-p "CURRENT" raw)
                               (string-prefix-p "NEXT" raw)))
                      (cmg/parse-applescript raw)
                    ""))))))
     nil)))


(defun cmg/render-tab-bar-branch (branch)
  "Return the propertized tab-bar segment for git BRANCH, or \"\" when empty."
  (if (string-empty-p branch)
      ""
    (let* ((color (doom-color 'base7))
           (face (list :foreground color))
           (icon (nerd-icons-devicon "nf-dev-git_branch" :face face))
           (max-len 40)
           (display-branch (if (> (length branch) max-len)
                               (concat (substring branch 0 (- max-len 3)) "...")
                             branch)))
      (concat "  " icon
              (propertize (concat " " display-branch)
                          'face face
                          'help-echo branch)))))

(defun cmg/render-tab-bar-stats (stats)
  "Return the propertized stats string from a STATS plist.
STATS is the return value of `cmg/compute-tab-bar-stats'."
  (let ((batt (plist-get stats :batt))
        (cpu-pct (plist-get stats :cpu-pct))
        (mem-pct (plist-get stats :mem-pct))
        (in-rate (plist-get stats :in-rate))
        (out-rate (plist-get stats :out-rate)))
    (concat (unless (string-empty-p batt)
              (cmg/pad-stat (format "BAT %s" batt) 10))
            (cmg/pad-stat (format "CPU %.0f%%" cpu-pct) 10)
            (cmg/pad-stat (format "MEM %.0f%%" mem-pct) 10)
            (cmg/pad-stat (format "NET ↓%-4s ↑%-4s"
                                  (cmg/format-bytes-rate in-rate)
                                  (cmg/format-bytes-rate out-rate)) 20)
            (propertize (concat (format-time-string "%m-%d") " "
                                (string-trim (format-time-string "%l:%M %p")) "  ")
                        'face `(:foreground ,(doom-color 'base7))))))

(defun cmg/tab-bar-stats-command (root)
  "Return the `sh -c' script emitting delimited stats, git branch from ROOT."
  (concat
   "echo '===CPU==='; ps -A -o %cpu= | awk '{s+=$1} END {printf \"%.1f\", s}'; echo; "
   "echo '===VM==='; vm_stat; "
   "echo '===NET==='; netstat -bI en0 | awk 'NR==2 {print $7, $10}'; "
   "echo '===BATT==='; pmset -g batt | grep -o '[0-9]*%'; "
   "echo '===BRANCH==='; git -C " (shell-quote-argument root)
   " rev-parse --abbrev-ref HEAD 2>/dev/null"))

(defun cmg/tab-bar-stats-sentinel (proc _event)
  "Parse finished stats PROC output into the tab-bar caches, then clean up.
Side effects: updates `cmg/tab-bar-stats-cache', `cmg/tab-bar-branch-cache' and
the network counters, forces a mode-line update, kills the process buffer, and
clears `cmg/tab-bar-stats-process' when PROC is still the current probe.  A
parse error is caught so it can never disable the stats timer."
  (when (memq (process-status proc) '(exit signal))
    (let ((buf (process-buffer proc)))
      (unwind-protect
          (when (buffer-live-p buf)
            (condition-case err
                (let* ((raw (with-current-buffer buf (buffer-string)))
                       (now (float-time))
                       (stats (cmg/compute-tab-bar-stats
                               raw cmg/hw-memsize cmg/hw-ncpu
                               cmg/net-prev-in cmg/net-prev-out cmg/net-prev-time now)))
                  (setq cmg/net-prev-in (plist-get stats :in-bytes)
                        cmg/net-prev-out (plist-get stats :out-bytes)
                        cmg/net-prev-time now
                        cmg/tab-bar-stats-cache (cmg/render-tab-bar-stats stats)
                        cmg/tab-bar-branch-cache (cmg/render-tab-bar-branch
                                                  (plist-get stats :branch)))
                  (force-mode-line-update t))
              (error (message "tab-bar-stats: %S" err))))
        (when (buffer-live-p buf) (kill-buffer buf))
        ;; Only disown PROC if it is still the current probe: a probe killed on
        ;; deadline runs its sentinel after the replacement is already stored,
        ;; and clearing the var then would let a second probe launch alongside.
        (when (eq cmg/tab-bar-stats-process proc)
          (setq cmg/tab-bar-stats-process nil
                cmg/tab-bar-stats-process-start nil))))))

(defun cmg/update-tab-bar-stats ()
  "Launch one async system-stats probe for the tab bar.
Imperative shell around `cmg/compute-tab-bar-stats'; never blocks the main
thread.  Skips launching while a probe is in flight, and kills one that
overran `cmg/tab-bar-stats-deadline' so a hung probe cannot stack up."
  (let* ((root (let ((d (or (ignore-errors (projectile-project-root))
                            default-directory)))
                 (if (and d (file-directory-p d)) d "~/")))
         (busy (and cmg/tab-bar-stats-process
                    (process-live-p cmg/tab-bar-stats-process))))
    (when (and busy cmg/tab-bar-stats-process-start
               (> (- (float-time) cmg/tab-bar-stats-process-start)
                  cmg/tab-bar-stats-deadline))
      (delete-process cmg/tab-bar-stats-process)
      (setq cmg/tab-bar-stats-process nil busy nil))
    (unless busy
      (let ((proc (make-process
                   :name "tab-bar-stats"
                   :buffer (generate-new-buffer " *tab-bar-stats*")
                   :command (list "sh" "-c" (cmg/tab-bar-stats-command root))
                   :noquery t
                   :connection-type 'pipe
                   :sentinel #'cmg/tab-bar-stats-sentinel)))
        (setq cmg/tab-bar-stats-process proc
              cmg/tab-bar-stats-process-start (float-time))))))

;; Claude Code state detection via terminal title.
;; Claude Code sets the terminal title while working (spinner chars: ⠐ ⠂ etc.)
;; and sends "✳ <task description>" when done/waiting for input.
;; To debug title changes if this breaks in the future, run:
;;   SPC ; (advice-add 'vterm--set-title :before
;;           (lambda (title) (message "VTERM TITLE: %s" title))
;;           '((name . cmg/log-title)))
;; Then use Claude and check *Messages* for title patterns.
;; Remove with: (advice-remove 'vterm--set-title 'cmg/log-title)

(defvar cmg/claude-last-title (make-hash-table :test 'equal)
  "Hash table of Claude buffer name → last terminal title.")

(defvar cmg/claude-dot-state (make-hash-table :test 'equal)
  "Workspace name → notification state for its Claude dot.
`:unseen' = waiting but not yet looked at (red); `:seen' = waiting and already
looked at (yellow); absent = not waiting (normal dot). The dot color in the top
bar is derived purely from this value — the color is not the source of truth.")

(defun cmg/claude-waiting-p (workspace-name)
  "Return non-nil if the Claude buffer in WORKSPACE-NAME is waiting for input."
  (let* ((buf-name (format "%s:Claude" workspace-name))
         (last-title (gethash buf-name cmg/claude-last-title)))
    (and (get-buffer buf-name)
         last-title
         (string-prefix-p "✳" last-title))))

(defun cmg/claude-refresh-dot-state (workspace-name)
  "Advance the Claude dot state machine for WORKSPACE-NAME on a title change.
  not waiting  -> cleared (normal dot)
  already :seen -> stays :seen (keep the acknowledgment)
  otherwise     -> :unseen (red until you take an action in the buffer)
Acknowledgment (:unseen -> :seen) is handled separately by
`cmg/claude-ack-on-action' on `post-command-hook', so merely having the cursor
in the buffer when Claude starts waiting does not clear the alert — you must
actually do something in the buffer."
  (let ((state (gethash workspace-name cmg/claude-dot-state)))
    (cond
     ((not (cmg/claude-waiting-p workspace-name))
      (remhash workspace-name cmg/claude-dot-state))
     ((eq state :seen) nil)
     (t
      (puthash workspace-name :unseen cmg/claude-dot-state)))))

(defun cmg/claude-dot-color (workspace-name)
  "Return the Claude notification dot color for WORKSPACE-NAME, or nil for none.
:unseen -> red (needs attention), :seen -> yellow (acknowledged)."
  (pcase (gethash workspace-name cmg/claude-dot-state)
    (:unseen (doom-color 'red))
    (:seen (doom-color 'yellow))))

(defadvice! cmg/claude-track-title-a (title)
  "Track the last title for Claude buffers, then advance the dot state machine."
  :before #'vterm--set-title
  (let ((buf (buffer-name)))
    (when (string-match-p ":Claude$" buf)
      (puthash buf title cmg/claude-last-title)
      (cmg/claude-refresh-dot-state
       (substring buf 0 (- (length buf) (length ":Claude")))))))

(defun cmg/claude-ack-on-action ()
  "Acknowledge a waiting Claude buffer (:unseen -> :seen) when you act in it.
On `post-command-hook': it takes an actual command inside the buffer to move
red -> yellow, so merely having the cursor there when Claude starts waiting
leaves it red until you interact. Entering the buffer via a command (window
nav, click) counts as an action, which acknowledges it too."
  (let ((buf (buffer-name)))
    (when (string-suffix-p ":Claude" buf)
      (let ((ws (substring buf 0 (- (length buf) (length ":Claude")))))
        (when (eq (gethash ws cmg/claude-dot-state) :unseen)
          (puthash ws :seen cmg/claude-dot-state)
          (force-mode-line-update t))))))
(add-hook 'post-command-hook #'cmg/claude-ack-on-action)

(defun cmg/tab-bar-workspaces ()
  "Return propertized workspace list for the tab bar."
  (let* ((current (+workspace-current-name))
         (names (when (bound-and-true-p persp-mode)
                  (+workspace-list-names)))
         (default-color (doom-color 'base6))
         (current-bg (doom-color 'base4))
         (inactive-bg (doom-color 'base3))
         (active-fg (doom-color 'base8)))
    (if (null names) ""
      (mapconcat
       (lambda (name)
         ;; Chip padding: 3 leading positions (space, dot, space) and 1 trailing
         ;; space, with an uncolored space separating chips (see mapconcat). A
         ;; dot always precedes the name and turns red when Claude is waiting
         ;; (otherwise it matches the text color), so nothing shifts.
         ;; Chip background marks current (base4 block) vs inactive (base3). The
         ;; current workspace's text is base8 (the focused divider color); inactive use base6.
         (let* ((curr (string= name current))
                (chip-bg (if curr current-bg inactive-bg))
                (text-color (if curr active-fg default-color))
                (base-face `(:background ,chip-bg ,@(when curr '(:weight bold))))
                ;; Dot color derived from the shared Claude state machine; falls
                ;; back to the normal text color when there's no alert.
                (dot-color (or (cmg/claude-dot-color name) text-color))
                (dot (propertize "●" 'face (append `(:foreground ,dot-color) base-face))))
           (concat
            (propertize " " 'face base-face)
            dot
            (propertize (concat " " name " ")
                        'face (append `(:foreground ,text-color) base-face)))))
       names " "))))

(defun cmg/tab-bar-save-icon ()
  "Return save icon: clean or modified, colored by unsaved buffer state."
  (let* ((unsaved-bufs (cl-remove-if-not
                        (lambda (b) (and (buffer-file-name b) (buffer-modified-p b)))
                        (if (bound-and-true-p persp-mode)
                            (persp-buffer-list)
                          (buffer-list))))
         (has-unsaved (> (length unsaved-bufs) 0))
         (icon (if has-unsaved "\xf0cfb" "\xf0193"))
         (face (if has-unsaved
                   `(:foreground ,(doom-color 'yellow))
                 `(:foreground ,(doom-color 'base7)))))
    (propertize icon 'face face
                'help-echo (if has-unsaved
                               (format "Unsaved: %s"
                                       (mapconcat (lambda (b) (file-name-nondirectory (buffer-file-name b)))
                                                  unsaved-bufs ", "))
                             "All saved"))))

(defun cmg/tab-bar-stats ()
  "Return tab bar display with workspaces, calendar, branch, and stats."
  (let* ((stats-width (string-width cmg/tab-bar-stats-cache))
         (branch-width (+ (string-width cmg/tab-bar-branch-cache) 6)))
    `((pad menu-item ,(propertize " " 'face `(:box (:line-width (2 . 2) :color ,(doom-color 'bg-alt)))) ignore)
      (workspaces menu-item ,(cmg/tab-bar-workspaces) ignore)
      (cal-spacer menu-item "   " ignore)
      (event menu-item
             ,(if (string-empty-p cmg/next-event-cache) ""
                cmg/next-event-cache)
             ignore)
      ;; Align branch to left edge of sidebar area
      (spacer menu-item
              ,(propertize " " 'display `(space :align-to (- right ,(+ cmg/sidebar-width branch-width))))
              ignore)
      (branch menu-item ,cmg/tab-bar-branch-cache ignore)
      (save-spacer menu-item "  " ignore)
      (save-icon menu-item ,(cmg/tab-bar-save-icon) ignore)
      ;; Align stats to right edge (dynamic gap fills sidebar width)
      (stats-spacer menu-item
                    ,(propertize " " 'display `(space :align-to (- right ,stats-width)))
                    ignore)
      (stats menu-item ,cmg/tab-bar-stats-cache ignore))))

(defun cmg/focus-change-indicator ()
  (let ((color (if (frame-focus-state)
                  (doom-color 'base8)
                (doom-color 'orange))))
    (set-face-foreground 'window-divider color)
    (set-face-foreground 'window-divider-first-pixel color)
    (set-face-foreground 'window-divider-last-pixel color)
    (set-face-attribute 'tab-bar nil
                        :underline `(:color ,color :position -1))))

(defun cmg/tab-bar-init-h ()
  (setq tab-bar-show t)
  (setq tab-bar-format '(cmg/tab-bar-stats))
  (tab-bar-mode 1)
  ;; Add vertical padding to tab-bar
  (let ((bg (doom-color 'bg-alt)))
    (dolist (face '(tab-bar tab-bar-tab tab-bar-tab-inactive))
      (set-face-attribute face nil :box `(:line-width 4 :color ,bg))))
  (unless cmg/hw-memsize
    (setq cmg/hw-memsize (string-to-number (string-trim (shell-command-to-string "sysctl -n hw.memsize")))
          cmg/hw-ncpu (string-to-number (string-trim (shell-command-to-string "sysctl -n hw.ncpu")))))
  (run-with-timer 1 1 #'cmg/update-tab-bar-stats)
  (run-with-timer 0.5 60 #'cmg/update-next-event)
  ;; Visual cue when Emacs is unfocused: orange window dividers + tab-bar underline
  (add-function :after after-focus-change-function #'cmg/focus-change-indicator))
(add-hook 'doom-after-init-hook #'cmg/tab-bar-init-h 100)
