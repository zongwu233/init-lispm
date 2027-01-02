;;; init-lispm.el --- LispM integration -*- lexical-binding: t; -*-

;; LispM Agent (standalone; no LispM Desktop)
;; Reuses the LispM components, prebuilt kernel, and packages under ~/.lispm.
;; Model/backend settings, credentials, and machine-specific paths live in
;; ~/.config/emacs/lispm-local.el, outside this repository.
;;
;; On machines without a LispM installation (for example a native Windows
;; Emacs), this file does nothing.

(defconst my/lispm-root-directory (expand-file-name "~/.lispm"))

(when (file-exists-p
       (expand-file-name "sys/lispm-agent/lisp/lispm-agent.el"
                         my/lispm-root-directory))
  (let* ((lispm-root my/lispm-root-directory)
         (components (list (expand-file-name "sys/lispm-ui" lispm-root)
                           (expand-file-name "sys/lispm-kernel/lisp" lispm-root)
                           (expand-file-name "sys/lispm-auth" lispm-root)
                           (expand-file-name "sys/lispm-agent/lisp" lispm-root)
                           (expand-file-name "sys/lispm-browser/lisp" lispm-root)))
         (components-root (expand-file-name "user/lispm-desktop-components" lispm-root))
         (auth-dirs (when (file-directory-p components-root)
                      (directory-files components-root t "\\`lispm-auth-[^.]" t))))
    (when auth-dirs
      (push (car (sort auth-dirs #'string>)) components))
    (dolist (dir components)
      (when (file-directory-p dir)
        (add-to-list 'load-path dir))))

  ;; Keep LispM Auth's encrypted store outside this repository.
  (setq lispm-auth-directory (expand-file-name "~/.config/emacs/lispm-auth/"))

  ;; Private, machine-local configuration (paths and model backends).
  ;; Loaded before `lispm-agent' so `lispm-directory' is in place when it
  ;; loads roles and characters.
  (let ((local (expand-file-name "~/.config/emacs/lispm-local.el")))
    (when (file-readable-p local)
      (load local nil t)))

  (require 'lispm-agent)

  (require 'lispm-kernel-desktop)
  (require 'lispm-kernel-exec)
  (lispm-kernel-sessions-mode 1)
  (lispm-kernel-exec-mode 1)

  (when (fboundp 'lispm-mode-line-mode)
    (lispm-mode-line-mode 1))

  ;;; Token use and context size in the mode line
  ;; LispM puts only working agents in `global-mode-string' (λ[...]), which
  ;; doom-modeline shows as its `misc-info' segment, so a session's token use
  ;; and how full its context is were visible only through /cost, the
  ;; dashboard and `lispm-inspect'.  Add a readout for LispM buffers.
  ;;
  ;; LispM's backends carry no context window: `lispm-backends' has
  ;; :max-tokens, the output limit, only.  The window of a model is kept
  ;; here, by name; a model not listed shows its window as ? and leaves
  ;; `lispm-compact-threshold' alone.
  (defcustom my/lispm-model-context-windows
    '(("deepseek-v4.1-flash-1214" . 1000000)
      ("deepseek-v4.1-flash" . 1000000)
      ("deepseek-v4-flash-0731" . 1000000)
      ("deepseek-v4-pro" . 1000000)
      ("kimi/kimi-k3" . 200000))
    "Alist of (MODEL . TOKENS): context window of models LispM knows not of.
Used by `my/lispm--mode-line-tokens' to show how full the context is."
    :type '(alist :key-type string :value-type integer)
    :group 'lispm)

  (defcustom my/lispm-mode-line-tokens t
    "Non-nil shows a LispM buffer's token use and context size in the mode line."
    :type 'boolean
    :group 'lispm)

  (defun my/lispm--short-tokens (n)
    "Format token count N compactly: 950, 19k, 1.0M."
    (cond ((null n) "?")
          ((>= n 1000000) (format "%.1fM" (/ n 1000000.0)))
          ((>= n 10000) (format "%.0fk" (/ n 1000.0)))
          ((>= n 1000) (format "%.1fk" (/ n 1000.0)))
          (t (number-to-string n))))

  (defun my/lispm--mode-line-agent ()
    "The LispM agent of the current buffer, or nil."
    (when (or (derived-mode-p 'lispm-chat-mode)
              (bound-and-true-p lispm-session-mode))
      (let ((agent (or (bound-and-true-p lispm-chat-agent)
                       (bound-and-true-p lispm-session-agent))))
        (and (fboundp 'lispm-agent-p) (lispm-agent-p agent) agent))))

  (defun my/lispm--mode-line-tokens ()
    "Mode line segment: context size of the LispM agent, as USED/WINDOW.
Shows the estimated context size against the model's context window (the
window is ? when `my/lispm-model-context-windows' does not know the
model) and turns red once the context passes `lispm-compact-threshold'.
The tooltip holds the token counts (in, out, cached) and the threshold."
    (when my/lispm-mode-line-tokens
      (when-let* ((agent (my/lispm--mode-line-agent)))
        (let* ((usage (lispm-agent-usage agent))
               (in (nth 0 usage))
               (out (nth 1 usage))
               (cached (nth 2 usage))
               (context (max 0 (lispm--estimated-tokens agent)))
               (reported (lispm-agent-context agent))
               (model (ignore-errors (lispm-agent-model* agent)))
               (window (cdr (assoc model my/lispm-model-context-windows)))
               (threshold (bound-and-true-p lispm-compact-threshold))
               (idle (bound-and-true-p lispm-compact-idle))
               (full (and window (> window 0) (/ (* 100.0 context) window)))
               (face (if (and threshold
                              (> context (* (if (numberp idle) idle 1.0)
                                            threshold)))
                         'error
                       'shadow))
               (text (format "%s/%s" (my/lispm--short-tokens context)
                             (if window (my/lispm--short-tokens window) "?"))))
          (propertize (concat " " text)
                      'face face
                      'help-echo (concat
                                  (format "LispM %s (%s)\n" (lispm-agent-name agent) (or model "?"))
                                  (format "tokens: %d in, %d out, %d from cache\n" in out cached)
                                  (if reported
                                      (format "last reported context: %d tokens\n" (car reported))
                                    "context not reported by a response yet\n")
                                  (format "context now: ~%d tokens (estimate)\n" context)
                                  (if window
                                      (format "model window: %d tokens, %.0f%% used\n" window (or full 0))
                                    (format "model window: unknown (add it to `my/lispm-model-context-windows')\n"))
                                  (when threshold
                                    (format "compaction threshold: %d tokens%s\n"
                                            threshold
                                            (if window
                                                (format " (%.0f%% of window)"
                                                        (* 100.0 (/ threshold (float window))))
                                              "")))))))))

  (defconst my/lispm--mode-line-tokens-entry
    '(:eval (my/lispm--mode-line-tokens))
    "Entry of `global-mode-string' showing LispM token use.")

  (unless (member my/lispm--mode-line-tokens-entry global-mode-string)
    (setq global-mode-string
          (append (ensure-list global-mode-string)
                  (list my/lispm--mode-line-tokens-entry))))

  ;;; A shorter mode line for LispM chat buffers
  ;; In a narrow window the chat buffer's own name (`*lispm assistant@lispm*')
  ;; and LispM's working-agent summary (`λ[assistant@lispm…]') repeat the
  ;; same agent and take most of the bar, while the token readout spelled
  ;; out both token directions.  In a chat buffer show the agent by its role
  ;; ("✦ assistant"), its own state as a dot, and only the context
  ;; occupancy ("183k/1.0M"); the full buffer name, token counts and
  ;; threshold stay in the tooltips.  Other buffers keep LispM's own text.
  (defun my/lispm--chat-agent ()
    "The agent whose chat buffer is the current buffer, or nil."
    (and (derived-mode-p 'lispm-chat-mode)
         (bound-and-true-p lispm-chat-agent)
         (fboundp 'lispm-agent-p)
         (lispm-agent-p lispm-chat-agent)
         lispm-chat-agent))

  (defun my/lispm--chat-mode-line-name (agent)
    "Short mode line name of AGENT: its role after a chat mark, \"✦ assistant\"."
    (let* ((role (ignore-errors (lispm-agent-role agent)))
           (role-name (cond ((stringp role) role)
                            ((symbolp role) (symbol-name role))
                            ((and role (fboundp 'lispm-role-name))
                             (symbol-name (lispm-role-name role)))))
           (short (or role-name
                      (car (split-string (or (lispm-agent-name agent) "") "@")))))
      (format "✦ %s" short)))

  (defun my/lispm--short-buffer-info (orig)
    "Call ORIG for `buffer-info', shortening a LispM chat buffer's name.
The real buffer name stays; the mode line shows the agent's role and the
tooltip gives the full name."
    (let ((str (funcall orig)))
      (if-let* ((agent (my/lispm--chat-agent))
                ((stringp str))
                (full (buffer-name))
                (pos (string-search full str)))
          (let ((short (my/lispm--chat-mode-line-name agent)))
            (concat (substring str 0 pos)
                    (propertize short
                                'face (get-text-property pos 'face str)
                                'mouse-face 'doom-modeline-highlight
                                'local-map (get-text-property pos 'local-map str)
                                'help-echo (format "%s (%s)\nmouse-1: Previous buffer\nmouse-3: Next buffer"
                                                   short full))
                    (substring str (+ pos (length full)))))
        str)))

  (defun my/lispm--mode-line-around (orig)
    "Call ORIG `lispm--mode-line', shortening this chat buffer's own agent.
In AGENT's chat buffer AGENT itself is a dot (● working, ! awaiting an
answer) instead of its name in λ[...]; λ[...] lists the other working
agents as LispM does."
    (if-let* ((own (my/lispm--chat-agent))
              (state (lispm-agent-state own))
              ((not (eq state 'idle))))
        (let* ((id (lispm-agent-id own))
               (others (seq-filter
                        (lambda (a)
                          (and (lispm-agent-busy-p a)
                               (not (equal (lispm-agent-id a) id))))
                        (lispm-agents)))
               (waiting (eq state 'waiting))
               (name (lispm-agent-name own)))
          (concat
           (propertize (if waiting " !" " ●")
                       'face (if waiting 'warning 'shadow)
                       'help-echo (format "LispM %s: %s"
                                          name
                                          (if waiting
                                              "waiting for your answer"
                                            (lispm-state-name state))))
           (when others
             (concat " λ["
                     (mapconcat
                      (lambda (a)
                        (let ((w (eq (lispm-agent-state a) 'waiting)))
                          (propertize (format "%s%s"
                                              (lispm-agent-name a)
                                              (if w "!" "…"))
                                      'face (if w 'warning 'shadow))))
                      others " ")
                     "]"))))
      (funcall orig)))

  (with-eval-after-load 'lispm-agent
    (unless (advice-member-p #'my/lispm--mode-line-around 'lispm--mode-line)
      (advice-add 'lispm--mode-line :around #'my/lispm--mode-line-around)))

  (with-eval-after-load 'doom-modeline
    (unless (advice-member-p #'my/lispm--short-buffer-info
                             'doom-modeline-segment--buffer-info)
      (advice-add 'doom-modeline-segment--buffer-info :around
                  #'my/lispm--short-buffer-info)))

  ;;; Sum a session up at a share of its model's context window
  ;; LispM's own default, 120,000 tokens (`lispm-session-default-compact-threshold'),
  ;; suits a model whose window is a few hundred thousand; on one with a
  ;; million it hands the session over while most of the window is still
  ;; free.  Keep `lispm-compact-threshold' at this share of the window of
  ;; the model agents use, as far as `my/lispm-model-context-windows' knows
  ;; it; a model whose window is unknown leaves the threshold as it is.
  ;; Cap the result: LispM saves the whole session file on every model step,
  ;; so a threshold near the full window makes each save multi-megabyte
  ;; and each request carry far more tokens than a coding session needs.
  (defcustom my/lispm-compact-window-ratio 0.6
    "Share of a model's context window past which a session is summed up.
When the window of the model is known (see `my/lispm-model-context-windows'),
`lispm-compact-threshold' is kept at this fraction of it, capped by
`my/lispm-compact-max-tokens'.  nil leaves `lispm-compact-threshold' alone."
    :type '(choice (number :tag "Share of the context window")
                   (const :tag "Leave the threshold alone" nil))
    :group 'lispm)

  (defcustom my/lispm-compact-max-tokens 200000
    "Largest token count `lispm-compact-threshold' may be set to.
The threshold is `my/lispm-compact-window-ratio' of the model's window,
but never more than this: 0.6 of a 1M window would be 600,000 tokens,
which makes every model step re-send a huge context and every session
save write a multi-megabyte file.  nil leaves the ratio uncapped."
    :type '(choice (integer :tag "Maximum tokens")
                   (const :tag "No cap" nil))
    :group 'lispm)

  (defun my/lispm--compact-threshold-for (model)
    "Threshold for MODEL at `my/lispm-compact-window-ratio' of its window, or nil.
The result is capped by `my/lispm-compact-max-tokens'.  nil when the ratio
is off or `my/lispm-model-context-windows' does not know MODEL."
    (when (numberp my/lispm-compact-window-ratio)
      (let ((window (cdr (assoc model my/lispm-model-context-windows))))
        (and (integerp window) (> window 0)
             (let ((threshold (round (* window my/lispm-compact-window-ratio))))
               (if (and (integerp my/lispm-compact-max-tokens)
                        (> my/lispm-compact-max-tokens 0))
                   (min threshold my/lispm-compact-max-tokens)
                 threshold))))))

  (defun my/lispm--apply-compact-threshold (&optional agent)
    "Set `lispm-compact-threshold' to a share of its model's context window.
With AGENT, an agent whose model changed, use its model; otherwise the
model agents use by default.  A model whose window is unknown leaves the
threshold as it was."
    (when-let* ((model (if (and agent (fboundp 'lispm-agent-p) (lispm-agent-p agent))
                           (ignore-errors (lispm-agent-model* agent))
                         (ignore-errors
                           (or lispm-model
                               (plist-get (alist-get (lispm-backend-name) lispm-backends)
                                          :model))))))
      (when-let* ((threshold (my/lispm--compact-threshold-for model)))
        (unless (equal threshold lispm-compact-threshold)
          (setq lispm-compact-threshold threshold)
          (force-mode-line-update t)))))

  (defun my/lispm--watch-model (&rest _)
    "Recompute `lispm-compact-threshold' when the model or backends changed."
    (condition-case nil
        (my/lispm--apply-compact-threshold)
      (error nil)))

  (dolist (variable '(lispm-model lispm-backends
                      my/lispm-model-context-windows my/lispm-compact-window-ratio
                      my/lispm-compact-max-tokens))
    (when (boundp variable)
      (add-variable-watcher variable #'my/lispm--watch-model)))

  (when (boundp 'lispm-model-change-functions)
    (add-hook 'lispm-model-change-functions #'my/lispm--apply-compact-threshold))

  (my/lispm--apply-compact-threshold)

  ;;; Coalesce per-step session saves
  ;; LispM saves the entire session file on every model step and tool
  ;; result: `lispm-turns-request' and `lispm--dispatch' on the plain
  ;; runtime path, and `lispm-control-plane--apply-step-response' and
  ;; `lispm-control-plane--apply-tool-result' when the kernel control
  ;; plane drives the turn (as `lispm-kernel-sessions-mode' does).  A
  ;; long session is megabytes, so those saves dominate Emacs's writes
  ;; and block the UI while the file grows.  Defer saves made at those
  ;; checkpoints for a short window and merge them; all other saves
  ;; (turn start/end, approvals, handover, exit, ...) flush immediately.
  (defcustom my/lispm-save-debounce-delay 1.5
    "Seconds to coalesce per-step session saves.
`lispm-turns-request', `lispm--dispatch' and the kernel control plane's
`lispm-control-plane--apply-step-response' and
`lispm-control-plane--apply-tool-result' save the whole session file
for crash recovery.  Deferring those calls by this many seconds merges
saves made within one step and avoids saving a response while it is
still streaming.  Turn start/end, approvals, handover and exit still
save immediately.  nil restores saving at every call."
    :type '(choice (number :tag "Seconds")
                   (const :tag "Save every time" nil))
    :group 'lispm)

  (defvar my/lispm--defer-save nil
    "Non-nil while a per-step save should be coalesced.")
  (defvar my/lispm--force-save nil
    "Non-nil while a save must not be deferred.")
  (defvar my/lispm--pending-saves (make-hash-table :test #'eq)
    "Map session buffers to (TIMER . AGENT) for pending saves.")

  (defun my/lispm--streaming-p (buffer)
    "Non-nil when BUFFER has a response streaming into it."
    (with-current-buffer buffer
      (or (and (fboundp 'lispm-live-region) (lispm-live-region buffer))
          (save-restriction
            (widen)
            (text-property-not-all (point-min) (point-max) 'lispm-live nil)))))

  (defun my/lispm--cancel-pending-save (buffer)
    "Cancel the pending save of BUFFER, if any."
    (when-let* ((entry (gethash buffer my/lispm--pending-saves)))
      (cancel-timer (car entry))
      (remhash buffer my/lispm--pending-saves)))

  (defun my/lispm--schedule-session-save (buffer agent)
    "Save BUFFER's session for AGENT after `my/lispm-save-debounce-delay'.
If a timer is already pending for BUFFER, leave it in place: calls made
while it waits are merged into the same save."
    (unless (gethash buffer my/lispm--pending-saves)
      (puthash buffer
               (cons (run-at-time my/lispm-save-debounce-delay nil
                                  #'my/lispm--flush-pending-save buffer agent)
                     agent)
               my/lispm--pending-saves)))

  (defun my/lispm--flush-pending-save (buffer agent)
    "Timer callback: save BUFFER's session for AGENT, or wait for streaming."
    (remhash buffer my/lispm--pending-saves)
    (when (and (buffer-live-p buffer)
               (eq (ignore-errors (lispm-agent-buffer agent)) buffer)
               (bound-and-true-p lispm-save-sessions)
               (buffer-modified-p buffer))
      (if (my/lispm--streaming-p buffer)
          ;; A partial response is not valid recovery state; try again
          ;; once the final message has replaced the live region.
          (my/lispm--schedule-session-save buffer agent)
        (let ((my/lispm--force-save t))
          (lispm-save-session agent)))))

  (defun my/lispm--flush-save-on-kill ()
    "Save the current buffer's pending session save before it is killed."
    (when-let* ((entry (gethash (current-buffer) my/lispm--pending-saves))
                (agent (cdr entry)))
      (my/lispm--cancel-pending-save (current-buffer))
      (when (and (buffer-live-p (current-buffer))
                 (bound-and-true-p lispm-save-sessions)
                 (buffer-modified-p (current-buffer)))
        (let ((my/lispm--force-save t))
          (lispm-save-session agent)))))

  (defun my/lispm--session-mode-setup ()
    "Flush a pending session save before the buffer is killed."
    ;; `lispm-session-mode' adds `lispm--session-killed' to the same hook;
    ;; run ours first (add-hook prepends) while the agent still knows the buffer.
    (add-hook 'kill-buffer-hook #'my/lispm--flush-save-on-kill nil t))

  (defun my/lispm--flush-all-pending-saves ()
    "Save every pending session save before Emacs exits."
    (let (entries)
      (maphash (lambda (buffer entry) (push (list buffer (cdr entry)) entries))
               my/lispm--pending-saves)
      (dolist (item entries)
        (when-let* ((buffer (nth 0 item))
                    (agent (nth 1 item)))
          (my/lispm--cancel-pending-save buffer)
          (when (and (buffer-live-p buffer)
                     (bound-and-true-p lispm-save-sessions)
                     (buffer-modified-p buffer))
            (let ((my/lispm--force-save t))
              (lispm-save-session agent)))))))

  (defun my/lispm-save-session--around (orig agent)
    "Coalesce per-step session saves; flush all other saves immediately.
Keep saves out of *Messages*: `inhibit-message', which
`lispm-save-session' binds, hides the echo area only; `save-buffer'
still logs \"Saving file ...\" and `write-region' logs \"Wrote ...\".
`save-silently' suppresses the former and `message-log-max' the log."
    (let ((buffer (and (fboundp 'lispm-agent-buffer)
                       (ignore-errors (lispm-agent-buffer agent))))
          (save-silently t)
          (message-log-max nil))
      (cond
       ((or my/lispm--force-save
            (not my/lispm-save-debounce-delay)
            (not my/lispm--defer-save)
            (not (buffer-live-p buffer))
            (not (buffer-file-name buffer))
            (not (bound-and-true-p lispm-save-sessions)))
        (when (buffer-live-p buffer)
          (my/lispm--cancel-pending-save buffer))
        (funcall orig agent))
       ((buffer-modified-p buffer)
        (my/lispm--schedule-session-save buffer agent)))))

  (defun my/lispm--defer-save-around (orig &rest args)
    "Call ORIG with per-step saves deferred."
    (let ((my/lispm--defer-save t))
      (apply orig args)))

  (defun my/lispm--force-save-around (orig &rest args)
    "Call ORIG with session saves immediate."
    (let ((my/lispm--force-save t))
      (apply orig args)))

  (with-eval-after-load 'lispm-session
    (unless (advice-member-p #'my/lispm-save-session--around 'lispm-save-session)
      (advice-add 'lispm-save-session :around #'my/lispm-save-session--around))
    (add-hook 'lispm-session-mode-hook #'my/lispm--session-mode-setup))

  (with-eval-after-load 'lispm-turns
    (dolist (fn '(lispm-turns-request lispm--dispatch))
      (unless (advice-member-p #'my/lispm--defer-save-around fn)
        (advice-add fn :around #'my/lispm--defer-save-around)))
    (dolist (fn '(lispm-turns-start lispm-turns-finish))
      (unless (advice-member-p #'my/lispm--force-save-around fn)
        (advice-add fn :around #'my/lispm--force-save-around))))

  (with-eval-after-load 'lispm-approval
    (unless (advice-member-p #'my/lispm--force-save-around 'lispm--approval-event)
      (advice-add 'lispm--approval-event :around #'my/lispm--force-save-around)))

  (with-eval-after-load 'lispm-control-plane
    (dolist (fn '(lispm-control-plane--apply-step-response
                  lispm-control-plane--apply-tool-result))
      (unless (advice-member-p #'my/lispm--defer-save-around fn)
        (advice-add fn :around #'my/lispm--defer-save-around))))

  (add-hook 'kill-emacs-hook #'my/lispm--flush-all-pending-saves)

  ;;; LispM Browser (standalone; does not need LispM Desktop)
  ;; Requires an Emacs built with xwidgets on a graphical display (WebKitGTK
  ;; here).  Under WSLg there is no GPU compositing; without these variables
  ;; WebKitGTK shows a blank page or never runs page scripts.
  (when (and (display-graphic-p)
             (fboundp 'xwidget-webkit-new-session))
    (when (or (getenv "WSL_DISTRO_NAME")
              (getenv "WSL_INTEROP")
              (file-directory-p "/mnt/wslg"))
      (setenv "WEBKIT_DISABLE_DMABUF_RENDERER" "1")
      (setenv "WEBKIT_DISABLE_COMPOSITING_MODE" "1"))

    (require 'lispm-browser)
    (lispm-browser-setup)

    ;; Browser pages take their own keys (i, f, TAB, ...); Evil's normal state
    ;; would otherwise shadow them with Vim commands.
    (when (fboundp 'evil-set-initial-state)
      (evil-set-initial-state 'xwidget-webkit-mode 'emacs)))

  ;;; LispM Conversation | Transcript | Office tab keys
  ;; Conversation already has C-c C-t (transcript) and C-c C-o (office);
  ;; Office has C-c C-o (conversation) and t (transcript).  Add the missing
  ;; transcript-side keys so all three views can be reached without the mouse.
  (with-eval-after-load 'lispm-session
    (when (boundp 'lispm-session-mode-map)
      (keymap-set lispm-session-mode-map "C-c C-t" #'lispm-office--switch-to-conversation)
      (keymap-set lispm-session-mode-map "C-c C-o" #'lispm-office-switch)
      (keymap-set lispm-session-mode-map "C-c O" #'lispm-office-switch)))

  ;;; Keep LispM chat/session buffers free of visual-fill-column (see init-ui.el).
  (defun my/lispm-disable-visual-fill-column ()
    "Disable `visual-fill-column-mode' in the current LispM buffer."
    (when (or (derived-mode-p 'lispm-chat-mode)
              (bound-and-true-p lispm-session-mode))
      (visual-fill-column-mode -1)
      (setq-local visual-line-mode-hook
                  (remove #'visual-fill-column-mode visual-line-mode-hook))))

  (with-eval-after-load 'lispm-chat
    (add-hook 'lispm-chat-mode-hook #'my/lispm-disable-visual-fill-column))

  (with-eval-after-load 'lispm-session
    (add-hook 'lispm-session-mode-hook #'my/lispm-disable-visual-fill-column))

  ;;; One-cell glyphs for the symbols LispM pads its boxes with
  ;; LispM frames the welcome box and status lines with │ ─ ╭ ╮ and pads
  ;; each row by `string-width', which counts symbols like ✻ as one
  ;; column.  The default font here, Hack Nerd Font Mono, has no glyph
  ;; for ✻ (nor for ✢ ✳ ✶ ✽ ✓ ✗), so Emacs falls back to Unifont,
  ;; whose glyph is wider than one cell: the row overflows and the right
  ;; border of the welcome box no longer lines up.  Give just those
  ;; symbols a monospace font that draws them one cell wide.
  (defcustom my/lispm-symbol-font "DejaVu Sans Mono"
    "Monospace font used for LispM symbols the default font draws too wide.
Only symbols that the default font cannot draw at one cell width are
mapped to this font.  nil leaves the fontset alone."
    :type '(choice (string :tag "Font family") (const :tag "Leave alone" nil))
    :group 'lispm)

  (defconst my/lispm-one-cell-symbols "✢✳✶✻✽✓✗✦"
    "Symbols LispM uses in fixed-width fields but the default font lacks.")

  (defun my/lispm--fix-symbol-widths (&rest _)
    "Map LispM's box symbols to a one-cell font where the default font fails.
Does nothing unless a graphical frame is up and `my/lispm-symbol-font'
is installed.  Symbols the default font already draws one cell wide are
left alone, and running this again is harmless."
    (when (and my/lispm-symbol-font
               (display-graphic-p)
               (find-font (font-spec :family my/lispm-symbol-font)))
      (let ((cell (frame-char-width)))
        (dolist (ch (string-to-list my/lispm-one-cell-symbols))
          (when (> (string-pixel-width (string ch)) cell)
            (set-fontset-font t ch my/lispm-symbol-font))))))

  (my/lispm--fix-symbol-widths)
  (add-hook 'after-make-frame-functions #'my/lispm--fix-symbol-widths)

  ;;; Keep the conversation the main window when a stage pane opens.
  ;; LispM's own planner (`lispm-ui-stage-plan-initial-split', in
  ;; ~/.lispm/sys/lispm-ui/lispm-ui-stage.el) reserves at most 68 columns for
  ;; the conversation and hands all the rest to the stage, so on a wide frame
  ;; the stage ends up taking two thirds of the width.  Cap the stage at a
  ;; share of the frame, keep it on the right, and let the conversation keep
  ;; the remainder.
  (defcustom my/lispm-stage-width-ratio 0.4
    "Largest share of the frame width an agent stage pane may take.
The conversation window keeps the rest.  Stage panes always open on the
right (never below); narrow frames shrink the stage down to 20 columns
before giving up.  nil restores LispM's default planning."
    :type '(choice (number :tag "Ratio of frame width")
                   (const :tag "LispM default" nil))
    :group 'lispm)

  (defun my/lispm-stage--cap-initial-split (orig cur-w cur-h primary-min-w req-w req-h)
    "Plan the first stage split with ORIG, capped by `my/lispm-stage-width-ratio'.
CUR-W and CUR-H are the host window's size, PRIMARY-MIN-W the columns the
conversation needs, REQ-W and REQ-H the stage's minimum size.  Always splits
on the right, never below: the stage gets at most the ratio share (or what
the conversation can spare), and the conversation keeps the rest."
    (let* ((ratio my/lispm-stage-width-ratio)
           (avail (- cur-w primary-min-w 1))
           (wanted (and (numberp ratio) (floor (* cur-w ratio)))))
      (cond
       ((null wanted)
        (funcall orig cur-w cur-h primary-min-w req-w req-h))
       ((>= avail 20)
        (list :side 'right
              :size (- (max 20 (min (max req-w wanted) avail)))))
       (t
        (list :side 'right :size nil)))))

  (with-eval-after-load 'lispm-ui-stage
    (unless (advice-member-p #'my/lispm-stage--cap-initial-split
                             'lispm-ui-stage-plan-initial-split)
      (advice-add 'lispm-ui-stage-plan-initial-split :around
                  #'my/lispm-stage--cap-initial-split)))

  ;;; Popper popups while the LispM conversation is on screen
  ;; A bottom popup (Compile-Log, Help, Messages...) in a frame showing the
  ;; LispM conversation pushes the prompt/input area up and hides the
  ;; conversation output.  In such a frame, show popper popups as a
  ;; width-capped side window on the right instead; anywhere else popper
  ;; keeps its own bottom placement, untouched.
  (with-eval-after-load 'popper
    (defcustom my/lispm-popper-right-width-ratio 0.35
      "Largest share of the frame width a LispM popup window may take."
      :type 'number
      :group 'lispm)

    (defcustom my/lispm-popper-right-min-width 36
      "Minimum width in columns of a LispM popup window."
      :type 'integer
      :group 'lispm)

    (defcustom my/lispm-popper-right-max-width 72
      "Maximum width in columns of a LispM popup window."
      :type 'integer
      :group 'lispm)

    (defcustom my/lispm-popper-right-main-min-width 80
      "Columns kept for the main window when a LispM popup opens on wide frames."
      :type 'integer
      :group 'lispm)

    (defun my/lispm-popper--conversation-p ()
      "Non-nil when the selected frame shows a LispM conversation buffer."
      (seq-some (lambda (win)
                  (with-current-buffer (window-buffer win)
                    (or (derived-mode-p 'lispm-chat-mode)
                        (bound-and-true-p lispm-session-mode))))
                (window-list (selected-frame) 'no-minibuf)))

    (defun my/lispm-popper--fit-width (win)
      "Resize the right side window WIN to the capped popup width."
      (let* ((fw (frame-width (window-frame win)))
             (w (max my/lispm-popper-right-min-width
                     (min my/lispm-popper-right-max-width
                          (floor (* fw my/lispm-popper-right-width-ratio))
                          (max my/lispm-popper-right-min-width
                               (- fw my/lispm-popper-right-main-min-width))))))
        (ignore-errors
          (window-resize win (- w (window-total-width win)) t 'safe))))

    (defun my/lispm-popper-display-popup-at-right (buffer &optional alist)
      "Display popup BUFFER in a width-capped side window on the right."
      (let ((win (display-buffer-in-side-window
                  buffer
                  (append `((side . right)
                            (slot . 0)
                            (window-width . my/lispm-popper--fit-width)
                            (preserve-size . (t . nil)))
                          alist))))
        (when (window-live-p win)
          (my/lispm-popper--fit-width win)
          (select-window win))
        win))

    (defun my/lispm-popper-display-popup (buffer &optional alist)
      "Show popper BUFFER on the right in a LispM frame, at bottom otherwise."
      (if (my/lispm-popper--conversation-p)
          (my/lispm-popper-display-popup-at-right buffer alist)
        (popper-select-popup-at-bottom buffer alist)))

    (setq popper-display-function #'my/lispm-popper-display-popup)
    ;; `popper-mode' writes its `display-buffer-alist' entry when it starts,
    ;; using the value of `popper-display-function' at that time; update an
    ;; existing entry as well for when the mode is already on.
    (setq display-buffer-alist
          (mapcar (lambda (entry)
                    (if (and (consp entry)
                             (eq (car entry) 'popper-display-control-p))
                        '(popper-display-control-p (my/lispm-popper-display-popup))
                      entry))
                  display-buffer-alist))))

  ;;; Trusted working directories outside an agent's root
  ;; LispM asks for approval on every write outside an agent's root directory
  ;; (`lispm-tools--in-root-p'), whatever the permission preset.  When the
  ;; user works on a project whose directory lies outside the root, the
  ;; approval prompt for the first outside write offers, as an extra answer,
  ;; to trust that whole directory from now on.  The answer is saved in
  ;; `custom-file' (`my/lispm-trusted-directories') and survives restarts, so
  ;; a new project asks once, never again.  Only the write / target check is
  ;; widened: `always-ask' tools and denied classes still ask or refuse.
  (defcustom my/lispm-trusted-directories nil
    "Directories agents may write to without approval, beyond their roots.
Each entry is an absolute directory name (with a trailing slash).  A file
inside one of them is treated as lying inside the agent's root by
`lispm-tools--in-root-p', so write tools run without asking.  The chat
approval prompt offers to add a directory here the first time an agent
writes outside its root."
    :type '(repeat directory)
    :group 'lispm)

  (defun my/lispm--broad-directory-p (dir)
    "Non-nil if DIR is too broad to trust as a whole (home, /, system dirs)."
    (let ((d (file-name-as-directory (file-truename (expand-file-name dir)))))
      (and (or (member d (list (file-name-as-directory (file-truename (expand-file-name "~/")))
                               "/" "/usr/" "/etc/" "/var/" "/opt/" "/bin/" "/sbin/"
                               "/lib/" "/lib64/" "/boot/" "/dev/" "/proc/" "/sys/"
                               "/home/" "/root/" "/mnt/" "/media/"))
               (string-prefix-p "/usr/" d)
               (string-prefix-p "/etc/" d))
           t)))

  (defun my/lispm--trusted-dir-p (file)
    "Non-nil when FILE (a truename) lies under one of `my/lispm-trusted-directories'."
    (seq-some (lambda (dir)
                (and (stringp dir)
                     (file-name-absolute-p dir)
                     (file-in-directory-p file dir)))
              my/lispm-trusted-directories))

  (defun my/lispm--in-root-or-trusted-p (orig agent file)
    "ORIG `lispm-tools--in-root-p' result, or non-nil when FILE is in a trusted directory."
    (or (funcall orig agent file)
        (let ((full (file-truename (expand-file-name file (lispm-principal-root agent)))))
          (my/lispm--trusted-dir-p full))))

  (defun my/lispm-trust-directory (dir)
    "Trust DIR and everything under it for writes without approval, for good.
Saves the answer in `custom-file'.  Returns the directory, or nil when DIR
is too broad to trust (see `my/lispm--broad-directory-p')."
    (let ((d (file-name-as-directory (file-truename (expand-file-name dir)))))
      (unless (my/lispm--broad-directory-p d)
        (unless (member d my/lispm-trusted-directories)
          (customize-save-variable 'my/lispm-trusted-directories
                                   (cons d my/lispm-trusted-directories)))
        d)))

  ;; --- The chat approval prompt offers trusting a new directory -------------

  (defcustom my/lispm-project-roots
    (list (expand-file-name "~/project/") (expand-file-name "~/projects/")
          (expand-file-name "~/src/") (expand-file-name "~/work/")
          (expand-file-name "~/code/") (expand-file-name "~/dev/"))
    "Directories holding one subdirectory per project.
For a file below one of them, the directory to offer trusting is that
project's own top-level subdirectory (e.g. ~/project/foo/), whatever
marker files happen to live higher up."
    :type '(repeat directory)
    :group 'lispm)

  (defun my/lispm--offer-directory-for (file)
    "Directory to offer trusting for FILE, as an absolute name with a trailing slash.
The top-level project directory below one of `my/lispm-project-roots'
when FILE is there; else the nearest ancestor of FILE holding a project
marker (`.git', `package.json', ...) that is not too broad to trust;
else the directory holding FILE."
    (let* ((dir (file-name-as-directory (file-truename (file-name-directory file))))
           (root (seq-find (lambda (r)
                             (file-in-directory-p dir (expand-file-name r)))
                           my/lispm-project-roots)))
      (if root
          ;; first path component below the project root, e.g. ~/project/foo/
          (let* ((base (file-name-as-directory (file-truename (expand-file-name root))))
                 (rel (file-relative-name dir base))
                 (top (car (split-string rel "/" t))))
            (if (and top (not (member top '("." ".."))))
                (expand-file-name (concat top "/") base)
              dir))
        (let ((marked nil)
              (d dir))
          ;; walk up, nearest marker wins
          (while (and (not marked)
                      (not (my/lispm--broad-directory-p d)))
            (when (seq-some (lambda (m) (file-exists-p (expand-file-name m d)))
                            '(".git" "package.json" "pyproject.toml" "Cargo.toml"
                              "go.mod" "CMakeLists.txt" "pom.xml" "build.gradle"))
              (setq marked d))
            (let ((parent (file-name-parent-directory d)))
              (if (or (null parent) (equal parent d)) (setq d nil) (setq d parent))))
          (or marked dir)))))

  (defun my/lispm--chat-trust-offer (&optional agent)
    "Directory AGENT's pending approval could be trusted whole, or nil.
Non-nil when the call awaits approval only because it writes files outside
AGENT's root, all targets lie in one trustable directory not yet trusted."
    (when-let* ((agent (or agent (bound-and-true-p lispm-chat-agent)))
                ((not (lispm-asked-condition agent)))
                (id (car (lispm-waiting-calls agent)))
                (call (gethash id (lispm-agent-pending agent)))
                (asked (lispm-asked call))
                (tool (plist-get asked :tool))
                (input (plist-get asked :input))
                ((consp input))
                ((eq (lispm-tool-call-permission tool input) 'write))
                (targets (lispm-tools--targets agent tool input))
                ((consp targets))
                (dirs (delete-dups
                       (mapcar (lambda (f)
                                 (my/lispm--offer-directory-for
                                  (expand-file-name f (lispm-principal-root agent))))
                               targets)))
                ((= (length dirs) 1))
                (dir (car dirs))
                ((not (my/lispm--broad-directory-p dir)))
                ((not (file-in-directory-p dir (lispm-principal-root agent))))
                ((not (my/lispm--trusted-dir-p dir)))
                ((lispm-tool-outside-write-p agent tool input)))
      dir))

  (defun my/lispm--chat-trust-label (dir)
    "The approval option offering to trust DIR for good."
    (format (lispm-tr "Yes, and always allow writes under %s (remembered)")
            (abbreviate-file-name dir)))

  (defun my/lispm--chat-options-around (orig options)
    "ORIG `lispm-chat--options', adding the trust option to a write approval prompt."
    (if (and (= (length options) 3)
             (equal (nth 0 options) (lispm-tr "Yes")))
        (if-let* ((dir (my/lispm--chat-trust-offer)))
            (funcall orig (append (seq-take options 2)
                                  (list (my/lispm--chat-trust-label dir))
                                  (last options)))
          (funcall orig options))
      (funcall orig options)))

  (defun my/lispm--chat-answers-around (orig)
    "ORIG `lispm-chat--answers', counting the trust option when offered."
    (let ((n (funcall orig)))
      (if (and (= n 3) (my/lispm--chat-trust-offer)) 4 n)))

  (defun my/lispm--chat-answer-around (orig n)
    "ORIG `lispm-chat-answer' for N, handling the trust option when offered.
Answer 3 trusts the directory and then answers \"Yes\"; the plain \"No\"
moves to answer 4."
    (if-let* (((not (lispm-chat-condition)))
              (dir (my/lispm--chat-trust-offer))
              ((memq n '(3 4))))
        (if (= n 3)
            (progn (my/lispm-trust-directory dir)
                   (funcall orig 1))
          (funcall orig 3))
      (funcall orig n)))

  (with-eval-after-load 'lispm-tool-permissions
    (unless (advice-member-p #'my/lispm--in-root-or-trusted-p
                             'lispm-tools--in-root-p)
      (advice-add 'lispm-tools--in-root-p :around
                  #'my/lispm--in-root-or-trusted-p)))

  (with-eval-after-load 'lispm-chat-view
    (unless (advice-member-p #'my/lispm--chat-options-around 'lispm-chat--options)
      (advice-add 'lispm-chat--options :around #'my/lispm--chat-options-around))
    (unless (advice-member-p #'my/lispm--chat-answers-around 'lispm-chat--answers)
      (advice-add 'lispm-chat--answers :around #'my/lispm--chat-answers-around))
    (unless (advice-member-p #'my/lispm--chat-answer-around 'lispm-chat-answer)
      (advice-add 'lispm-chat-answer :around #'my/lispm--chat-answer-around)))

  ;;; Let /model NAME switch to the backend that offers NAME
  ;; LispM's `/model NAME' (`lispm-chat-model') looks NAME up in
  ;; `lispm-model-choices' only when the agent has no backend of its own
  ;; (`lispm-backend-name' nil).  With a default backend configured
  ;; (`bailian-deepseek'), `/model kimi/kimi-k3' keeps that backend and sends
  ;; the Kimi model name to the DeepSeek gateway.  Pick the backend whose
  ;; choices offer NAME, so switching between DeepSeek and Kimi works.
  (defun my/lispm--chat-model-around (orig agent argument)
    "Call ORIG `lispm-chat-model' for AGENT and ARGUMENT.
When ARGUMENT names a model another backend offers, use that backend so
`/model kimi/kimi-k3' reaches the Kimi gateway, not the default one."
    (if (string-empty-p argument)
        (funcall orig agent argument)
      (let* ((choice (and (fboundp 'lispm-model-choices)
                          (seq-find (lambda (c)
                                      (equal (plist-get c :model) argument))
                                    (lispm-model-choices))))
             (backend (plist-get choice :backend)))
        (if (and backend (lispm-backend backend))
            (progn
              ;; `orig' prefers the agent's own backend when it has one; nil
              ;; when this is the default backend, so no needless pinning.
              (setf (lispm-agent-backend agent)
                    (unless (eq backend lispm-backend) backend))
              (prog1 (funcall orig agent argument)
                (run-hook-with-args 'lispm-model-change-functions agent)))
          (funcall orig agent argument)))))

  (with-eval-after-load 'lispm-chat-commands
    (unless (advice-member-p #'my/lispm--chat-model-around 'lispm-chat-model)
      (advice-add 'lispm-chat-model :around #'my/lispm--chat-model-around)))

(provide 'init-lispm)
;;; init-lispm.el ends here
