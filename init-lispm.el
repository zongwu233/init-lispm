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
      ("Deepseek-V4-Flash" . 128000)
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

  (defcustom my/lispm-compact-idle 0.5
    "Share of `lispm-compact-threshold' past which a session is compacted at idle.
LispM's own `lispm-compact-idle' (0.75) waits until a session is past
three quarters of the threshold before it makes room and hands the
session over once Emacs is idle; a smaller share hands it over sooner,
after the turn ends, while the agent is free.  nil compacts only when
a turn starts, as in LispM."
    :type '(choice (number :tag "Share of the threshold")
                   (const :tag "Only when a turn starts" nil))
    :group 'lispm)

  (defun my/lispm--apply-compact-idle (&optional _symbol newval operation _where)
    "Set `lispm-compact-idle' from `my/lispm-compact-idle' or NEWVAL.
NEWVAL and OPERATION are given when called as a variable watcher, which
runs before the variable holds its new value."
    (let ((value (if operation newval my/lispm-compact-idle)))
      (when (and (boundp 'lispm-compact-idle)
                 (not (equal lispm-compact-idle value)))
        (setq lispm-compact-idle value))))

  (when (boundp 'lispm-compact-idle)
    (add-variable-watcher 'my/lispm-compact-idle #'my/lispm--apply-compact-idle)
    (my/lispm--apply-compact-idle)
    (add-hook 'after-init-hook #'my/lispm--apply-compact-idle))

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

  ;;; Keep the final assistant reply in a handover
  ;; `lispm--kept-turns' bounds the kept tail at the start of the last
  ;; input before the input area: the memory-saving `* Event: compaction',
  ;; or the last `* User'.  A reply written after that input -- the rest of
  ;; the turn the event interrupted, or the reply the user just got -- sits
  ;; past that bound and is dropped from the continuation even when it fits
  ;; the byte budget: the new session shows the question but not the answer.
  ;; Append the session's final assistant section when it is not already in
  ;; the kept text and fits within the same budget.
  (defcustom my/lispm-keep-final-reply t
    "Non-nil to keep the final assistant reply in a compaction handover.
When `lispm--kept-turns' drops the session's final assistant section (it
lies past the bound the kept tail is taken from), append it to the
continuation, provided it fits within the same byte budget."
    :type 'boolean
    :group 'lispm)

  (defun my/lispm--kept-turns-keep-final-reply (orig agent)
    "Append AGENT's final assistant reply when `lispm--kept-turns' drops it.
Call ORIG with AGENT; if the session's final assistant section is not in
the result's text and fits the byte budget, return the text with it
appended.  When ORIG returns nil (no turns fit the budget), still try to
keep just the final assistant reply."
    (let ((result (funcall orig agent)))
      (if (not my/lispm-keep-final-reply)
          result
        (let* ((text (if (and (consp result) (stringp (car result)))
                         (car result)
                       ""))
               (limit (* 3 (/ (or lispm-compact-threshold
                                  lispm-session-default-compact-threshold)
                              4)))
               (room (- limit (string-bytes text)))
               (buffer (lispm-agent-buffer agent))
               (tail (when (and (> room 0) (buffer-live-p buffer))
                       (with-current-buffer buffer
                         (save-excursion
                           (save-restriction
                             (widen)
                             (goto-char (point-max))
                             (when (re-search-backward
                                    (lispm-transcript-heading-regexp 'assistant) nil t)
                               (let* ((start (point))
                                      ;; The reply runs to the next top-level
                                      ;; heading (the empty "* User" input
                                      ;; area), or to the end of the buffer.
                                      (end (save-excursion
                                             (forward-line 1)
                                             (if (re-search-forward "^\\* " nil t)
                                                 (match-beginning 0)
                                               (point-max))))
                                      (body (buffer-substring-no-properties start end)))
                                 (and body
                                      (<= (string-bytes body) room)
                                      (not (string-blank-p body))
                                      (not (string-search body text))
                                      body)))))))))
          (cond
           ((and tail (consp result))
            (cons (concat text tail "\n") (cdr result)))
           (tail
            ;; ORIG returned nil: keep just the final reply.
            (cons (concat tail "\n") "the final assistant reply"))
           (t result))))))

  (with-eval-after-load 'lispm-runtime
    (advice-add 'lispm--kept-turns :around #'my/lispm--kept-turns-keep-final-reply))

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

  ;;; Popper popups
  ;; Popper popups (*Messages*, *Compile-Log*, *Warnings*, help, shells...)
  ;; keep popper's default bottom placement everywhere, including frames
  ;; showing the LispM conversation.  The right side of a LispM frame is
  ;; reserved for the files panel (`my/lispm-files-*') and the stage, which
  ;; show what the agent is reading or editing.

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

  (defvar-local my/lispm--chat-trust nil
    "(DIR . ID) of the pending call whose directory the trust option offers.
Set while the approval options are built, read when the option's action
runs; nil when no trust option is offered.")

  (defun my/lispm-chat-trust-directory ()
    "Trust the offered directory for good, then approve the call.
Action of the remembered-trust approval option; the native directory
option before it is remembered for the session only."
    (interactive)
    (pcase-let ((`(,dir . ,id) my/lispm--chat-trust))
      (setq my/lispm--chat-trust nil)
      (when dir
        (my/lispm-trust-directory dir))
      (if id
          (lispm-approve-for lispm-chat-agent id)
        (lispm-chat-yes))))

  (defun my/lispm--approval-options-around (orig agent id name)
    "ORIG `lispm-chat--approval-options', appending the trust option.
The native options keep their fixed numbers (`lispm-chat-yes',
`lispm-chat-yes-always', `lispm-chat-no', `lispm-chat-yes-directory'
answer by position); the trust option goes last."
    (let ((options (funcall orig agent id name)))
      (if-let* ((dir (my/lispm--chat-trust-offer agent)))
          (progn
            (setq my/lispm--chat-trust (cons dir id))
            (append options
                    (list (cons 'my/lispm-chat-trust-directory
                                (my/lispm--chat-trust-label dir)))))
        (setq my/lispm--chat-trust nil)
        options)))

  (with-eval-after-load 'lispm-tool-permissions
    (unless (advice-member-p #'my/lispm--in-root-or-trusted-p
                             'lispm-tools--in-root-p)
      (advice-add 'lispm-tools--in-root-p :around
                  #'my/lispm--in-root-or-trusted-p)))

  (with-eval-after-load 'lispm-chat-approval
    (unless (advice-member-p #'my/lispm--approval-options-around
                             'lispm-chat--approval-options)
      (advice-add 'lispm-chat--approval-options :around
                  #'my/lispm--approval-options-around)))

  ;;; Let /model NAME switch to the backend that offers NAME
  ;; LispM's `/model NAME' (`lispm-chat-model') looks NAME up in
  ;; `lispm-model-choices' only when the agent has no backend of its own
  ;; (`lispm-backend-name' nil).  With a default backend configured
  ;; (`moma-kimi'), `/model deepseek-v4.1-flash-1214' keeps that backend and
  ;; sends the DeepSeek model name to the Moma gateway.  Pick the backend
  ;; whose choices offer NAME, so switching between DeepSeek, Moma DeepSeek
  ;; and Kimi works.
  (defun my/lispm--chat-model-around (orig agent argument)
    "Call ORIG `lispm-chat-model' for AGENT and ARGUMENT.
When ARGUMENT names a model another backend offers, use that backend so
`/model kimi/kimi-k3' or `/model Deepseek-V4-Flash' reaches the Moma
gateway, not the default one."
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

  ;;; Expand "~/" in tool file paths before resolving against the root
  ;; `lispm-tools-file' uses `substitute-in-file-name', which expands only
  ;; environment variables, not "~".  `expand-file-name' expands a "~" only
  ;; at the head of the path, so "~/foo" glued after the root keeps the "~"
  ;; literally ("/root/~/foo"), and read_file fails with a generic read
  ;; error instead of "No such file".  Expand a leading "~" against the
  ;; user's home directory first; remote roots are unaffected (the expanded
  ;; path is absolute without a machine prefix, so `lispm-expand-file-name'
  ;; still maps it onto the root's machine).
  (defun my/lispm--tools-file-around (orig path)
    "Call ORIG `lispm-tools-file' for PATH, expanding a leading \"~\" first."
    (let* ((ref (lispm-tools-reference path))
           (file (car ref)))
      (funcall orig
               (if (string-match "\\`~" file)
                   (concat (expand-file-name file)
                           (and (cdr ref) (format "::%d" (cdr ref))))
                 path))))

  (with-eval-after-load 'lispm-tool-buffers
    (unless (advice-member-p #'my/lispm--tools-file-around 'lispm-tools-file)
      (advice-add 'lispm-tools-file :around #'my/lispm--tools-file-around)))

  ;;; Live list of files the agent is reading or editing
  ;; LispM's stage opens a file the agent touches as a tiled pane on the
  ;; right: the pane takes half the frame, stays on the first file a turn
  ;; touched, and is a stage-managed window `C-x 0' cannot delete.  Instead,
  ;; show a narrow, ordinary right-side window listing every file the agent
  ;; read or changed this turn, updated live.  `q', `C-x 0' or `C-x 1' close
  ;; it; it stays closed until the next turn.  File previews from
  ;; `lispm-stage-window' with kind `code' are suppressed while this is on;
  ;; shell and eval stages are untouched.
  (defcustom my/lispm-files-panel t
    "Non-nil shows a live files panel on the right instead of file stage panes.
The panel lists the files the agent is reading or changing this turn.  nil
restores LispM's own file preview panes."
    :type 'boolean
    :group 'lispm)

  (defcustom my/lispm-files-width-ratio 0.30
    "Largest share of the frame width the files panel may take."
    :type 'number
    :group 'lispm)

  (defcustom my/lispm-files-min-width 24
    "Minimum width in columns of the files panel."
    :type 'integer
    :group 'lispm)

  (defcustom my/lispm-files-max-width 60
    "Maximum width in columns of the files panel."
    :type 'integer
    :group 'lispm)

  (defcustom my/lispm-files-main-min-width 72
    "Columns kept for the conversation window when the files panel opens."
    :type 'integer
    :group 'lispm)

  (defvar my/lispm-files--sessions (make-hash-table :test #'eq)
    "Agent -> plist of the files panel state for that agent's current turn.")

  (defvar my/lispm-files--frame-function nil
    "If non-nil, a function of an agent returning the frame to use (for tests).")

  (defvar my/lispm-files--buffer-agent nil
    "Agent whose files the current panel buffer lists.")
  (put 'my/lispm-files--buffer-agent 'permanent-local t)

  (defconst my/lispm-files--tools
    '(("read_file" . read)
      ("read_buffer" . read)
      ("xref_definitions" . read)
      ("xref_references" . read)
      ("flymake_diagnostics" . read)
      ("edit_file" . edit)
      ("edit_buffer" . edit)
      ("edit_definition" . edit)
      ("write_file" . write)
      ("eval_definition" . eval))
    "File tools the files panel lists, and the action each is shown as.")

  (defun my/lispm-files--root (agent)
    "Root agent whose files panel AGENT's activity belongs to."
    (if (and agent (fboundp 'lispm-stage-root-agent))
        (or (ignore-errors (lispm-stage-root-agent agent)) agent)
      agent))

  (defun my/lispm-files--session (agent &optional create)
    "Return AGENT's files panel state, creating it when CREATE is non-nil."
    (or (gethash agent my/lispm-files--sessions)
        (and create
             (puthash agent
                      (list :turn (ignore-errors (lispm-agent-turn agent))
                            :busy (and (fboundp 'lispm-agent-busy-p)
                                       (ignore-errors (lispm-agent-busy-p agent)))
                            :entries nil :window nil :buffer nil :closed nil)
                      my/lispm-files--sessions))))

  (defun my/lispm-files--set (agent &rest pairs)
    "Set keys of AGENT's files panel state from PAIRS; return the state."
    (let ((session (my/lispm-files--session agent 'create)))
      (while pairs
        (setq session (plist-put session (pop pairs) (pop pairs))))
      (puthash agent session my/lispm-files--sessions)
      session))

  (defun my/lispm-files--sync-turn (agent)
    "Reset AGENT's files list when a new turn has begun."
    (let* ((turn (ignore-errors (lispm-agent-turn agent)))
           (session (my/lispm-files--session agent))
           (busy (and (fboundp 'lispm-agent-busy-p)
                      (ignore-errors (lispm-agent-busy-p agent)))))
      (unless (and session (eql (plist-get session :turn) turn))
        (when session
          (when-let* ((win (plist-get session :window)))
            (when (window-live-p win)
              (let ((ignore-window-parameters t))
                (ignore-errors (delete-window win)))))
          (when-let* ((buf (plist-get session :buffer)))
            (when (buffer-live-p buf)
              (kill-buffer buf))))
        (setq session (list :turn turn :busy busy
                            :entries nil :window nil :buffer nil :closed nil))
        (puthash agent session my/lispm-files--sessions))
      session))

  (defun my/lispm-files--width (frame)
    "Width in columns for the files panel on FRAME."
    (let* ((fw (frame-width frame))
           (reserve (max my/lispm-files-main-min-width
                         (if (boundp 'lispm-stage-chat-min-width)
                             lispm-stage-chat-min-width
                           52)))
           (fits (floor (* fw my/lispm-files-width-ratio)))
           (room (- fw reserve 1)))
      (min my/lispm-files-max-width
           (max my/lispm-files-min-width
                (min fits (max my/lispm-files-min-width room))))))

  (defun my/lispm-files--frame (agent)
    "Frame showing AGENT's conversation, or nil when there is none."
    (if my/lispm-files--frame-function
        (funcall my/lispm-files--frame-function agent)
      (let* ((view (and (fboundp 'lispm-agent-view)
                        (ignore-errors (lispm-agent-view agent))))
             (session (and (fboundp 'lispm-agent-buffer)
                           (ignore-errors (lispm-agent-buffer agent))))
             (win (or (and (buffer-live-p view) (get-buffer-window view t))
                      (and (buffer-live-p session) (get-buffer-window session t))))
             (frame (and win (window-frame win)))
             (chat-min (if (boundp 'lispm-stage-chat-min-width)
                           lispm-stage-chat-min-width
                         52)))
        (when (and (frame-live-p frame)
                   (eq (frame-visible-p frame) t)
                   (not (frame-parameter frame 'unsplittable))
                   (>= (frame-width frame)
                       (+ my/lispm-files-min-width chat-min 1)))
          frame))))

  (defun my/lispm-files--buffer-name (agent)
    "Name of the panel buffer of AGENT."
    (format "*lispm-files %s*"
            (if (fboundp 'lispm-principal-name)
                (lispm-principal-name agent)
              agent)))

  (defun my/lispm-files--buffer (agent)
    "Return AGENT's panel buffer, creating it in `my/lispm-files-mode'."
    (let ((name (my/lispm-files--buffer-name agent)))
      (or (get-buffer name)
          (with-current-buffer (get-buffer-create name)
            (my/lispm-files-mode)
            (setq-local my/lispm-files--buffer-agent agent)
            (current-buffer)))))

  (defun my/lispm-files--action-word (action active)
    "Word for ACTION, in progress when ACTIVE."
    (pcase action
      ('read (if active (lispm-tr "reading") (lispm-tr "read")))
      ('edit (if active (lispm-tr "editing") (lispm-tr "edited")))
      ('write (if active (lispm-tr "writing") (lispm-tr "written")))
      ('eval (if active (lispm-tr "evaluating") (lispm-tr "evaluated")))
      (_ (symbol-name action))))

  (defun my/lispm-files--shorten (string width)
    "STRING shortened to fit in WIDTH columns.
Keeps the file name and, when they fit, the directories just above it."
    (if (<= (length string) width)
        string
      (let* ((parts (split-string string "/" t))
             (name (or (car (last parts)) string))
             (rest (butlast parts)))
        (cond
         ((> (length name) width)
          (concat "…" (substring name (- (length name) (max 1 (1- width))))))
         (t
          ;; Add parent directory names while the result still fits.
          (let ((acc name))
            (while (and rest
                        (<= (+ (length acc) 1 (length (car (last rest))) 1)
                            width))
              (setq acc (concat (car (last rest)) "/" acc)
                    rest (butlast rest)))
            (if rest (concat "…/" acc) acc)))))))

  (defun my/lispm-files--fit-word (word width)
    "WORD cut to at most WIDTH characters."
    (if (> (length word) width) (substring word 0 width) word))

  (defun my/lispm-files--label (entry root)
    "Relative label of ENTRY's file or buffer under ROOT."
    (if-let* ((file (plist-get entry :file)))
        (if (and (stringp root) (file-in-directory-p file root))
            (file-relative-name file root)
          (abbreviate-file-name file))
      (or (plist-get entry :buffer) "?")))

  (defun my/lispm-files--line (entry root width)
    "Panel line for ENTRY, fitted to WIDTH columns, ending in a newline."
    (let* ((active (plist-get entry :active))
           (errorp (plist-get entry :error))
           (word (my/lispm-files--action-word (plist-get entry :action) active))
           (glyph (cond (errorp "✗")
                        (active "●")
                        (t "·")))
           (glyph-face (cond (errorp 'error)
                             (active 'success)
                             (t 'shadow)))
           (label (my/lispm-files--shorten
                   (my/lispm-files--label entry root)
                   (max 4 (- width 2 11 1))))
           (text (concat
                  (propertize (concat glyph " ") 'face glyph-face)
                  (propertize (format "%-10s " (my/lispm-files--fit-word word 10))
                              'face (if active 'default 'shadow))
                  (propertize label 'face (if active 'bold 'shadow))))
           (object (if (plist-get entry :file)
                       (list 'file (plist-get entry :file) nil)
                     (list 'buffer (plist-get entry :buffer)))))
      (concat (if (fboundp 'lispm-present)
                  (lispm-present text object)
                text)
              "\n")))

  (defun my/lispm-files--render (agent)
    "Redraw AGENT's files panel buffer from its session entries."
    (let* ((session (my/lispm-files--session agent))
           (buf (and session (plist-get session :buffer)))
           (win (and session (plist-get session :window))))
      (when (buffer-live-p buf)
        (let* ((win (and (window-live-p win) (eq (window-buffer win) buf) win))
               (width (max 16 (if win (window-body-width win)
                                my/lispm-files-min-width)))
               (entries (plist-get session :entries))
               (root (and (fboundp 'lispm-principal-root)
                          (ignore-errors (lispm-principal-root agent)))))
          (with-current-buffer buf
            (let ((inhibit-read-only t)
                  (pos (point)))
              (erase-buffer)
              (setq-local header-line-format
                          (concat " "
                                  (propertize "λ Files" 'face 'bold)
                                  (if entries (format " (%d)" (length entries)) "")
                                  " "))
              (if (null entries)
                  (insert (propertize (lispm-tr "No files yet") 'face 'shadow))
                (dolist (entry entries)
                  (insert (my/lispm-files--line entry root width))))
              (goto-char (min (max pos (point-min)) (point-max)))
              (force-mode-line-update t)))))))

  (defun my/lispm-files--panel-window-p (win)
    "Non-nil when WIN is a files panel window."
    (and (window-live-p win)
         (eq (window-parameter win 'my/lispm-files-panel) t)))

  (defun my/lispm-files--window-on-frame (frame)
    "Return FRAME's files panel window, if any."
    (seq-find #'my/lispm-files--panel-window-p
              (window-list frame 'no-minibuf)))

  (defun my/lispm-files--window-for-agent (agent)
    "Return the live files panel window of AGENT on any frame."
    (seq-some (lambda (frame)
                (and (frame-live-p frame)
                     (seq-find (lambda (win)
                                 (and (my/lispm-files--panel-window-p win)
                                      (eq (window-parameter win 'my/lispm-files-agent)
                                          agent)))
                               (window-list frame 'no-minibuf))))
              (frame-list)))

  (defun my/lispm-files--close-window (win agent &optional user)
    "Delete AGENT's files panel window WIN.
With USER non-nil the user closed it: do not reopen it this turn."
    (when user
      (my/lispm-files--set agent :closed t :window nil))
    (when (window-live-p win)
      (let ((ignore-window-parameters t))
        (condition-case nil
            (delete-window win)
          (error
           (set-window-parameter win 'delete-window nil)
           (set-window-parameter win 'no-delete-other-windows t)))))
    (my/lispm-files--set agent :window nil))

  (defun my/lispm-files--window-delete (win)
    "Delete panel window WIN, remembering that the user closed it.
Used as WIN's `delete-window' parameter, for `C-x 0' and `delete-window'."
    (let ((agent (window-parameter win 'my/lispm-files-agent)))
      (when agent
        (my/lispm-files--set agent :closed t :window nil)))
    (let ((ignore-window-parameters t))
      (when (window-live-p win)
        (delete-window win))))

  (defun my/lispm-files--delete-window-around (orig &optional window)
    "Make `C-x 0' in the conversation close the files panel when it is alone.
When WINDOW is the main window and the files panel is its only sibling,
delete the panel instead of failing with \"Attempt to delete main window\"."
    (let* ((win (window-normalize-window window t))
           (frame (window-frame win))
           (panel (my/lispm-files--window-on-frame frame)))
      (if (and panel
               (eq win (window-main-window frame))
               (not (window-parameter win 'window-side))
               (null (seq-remove (lambda (w) (window-parameter w 'window-side))
                                 (delq win (window-list frame 'no-minibuf)))))
          (progn
            (my/lispm-files--close-window
             panel (window-parameter panel 'my/lispm-files-agent) t)
            nil)
        (funcall orig window))))

  (defun my/lispm-files--fit-width (win width)
    "Resize panel window WIN to WIDTH columns when it has room."
    (when (window-live-p win)
      (ignore-errors
        (window-resize win (- width (window-total-width win)) t 'safe))))

  (defun my/lispm-files--ensure-window (agent session)
    "Show AGENT's files panel on the right of its conversation frame.
Respect a close by the user: a panel closed this turn is not reopened."
    (let* ((win (plist-get session :window))
           (buf (plist-get session :buffer))
           (frame (my/lispm-files--frame agent)))
      (cond
       ((and (window-live-p win)
             (eq (window-buffer win) buf)
             (my/lispm-files--panel-window-p win))
        win)
       ;; The window was deleted behind our back (`C-x 1', mouse, ...).
       ((and win (not (window-live-p win)))
        (my/lispm-files--set agent :window nil :closed t)
        nil)
       ((and (window-live-p win) (not (eq (window-buffer win) buf)))
        ;; The user switched the side window to another buffer: leave it be.
        (set-window-parameter win 'delete-window nil)
        (set-window-parameter win 'my/lispm-files-panel nil)
        (set-window-parameter win 'my/lispm-files-agent nil)
        (my/lispm-files--set agent :window nil :closed t)
        nil)
       ((my/lispm-files--window-for-agent agent)
        (let ((existing (my/lispm-files--window-for-agent agent)))
          (my/lispm-files--set agent :window existing
                               :buffer (window-buffer existing))
          existing))
       ((or (plist-get session :closed) (null frame))
        nil)
       (t
        (let* ((buf (my/lispm-files--buffer agent))
               (width (my/lispm-files--width frame))
               (win (with-selected-frame frame
                      (display-buffer-in-side-window
                       buf
                       (list (cons 'side 'right)
                             (cons 'slot 1)
                             (cons 'window-width width)
                             (cons 'dedicated nil)
                             (cons 'preserve-size '(t . nil))
                             (cons 'window-parameters
                                   (list (cons 'my/lispm-files-panel t)
                                         (cons 'my/lispm-files-agent agent)
                                         (cons 'delete-window
                                               #'my/lispm-files--window-delete))))))))
          (when (window-live-p win)
            (set-window-parameter win 'no-delete-other-windows nil)
            (set-window-dedicated-p win nil)
            (my/lispm-files--set agent :window win :buffer buf :closed nil)
            (my/lispm-files--fit-width win width)
            win))))))

  (defun my/lispm-files--resolve (agent tool-name input root)
    "Return (KEY FILE BUFFER) for TOOL-NAME on INPUT under ROOT, or nil."
    (let ((default-directory root)
          (lispm-current-agent agent))
      (pcase tool-name
        ((or "read_file" "edit_file" "write_file"
             "xref_definitions" "xref_references" "flymake_diagnostics")
         (when-let* ((path (or (alist-get 'path input) (alist-get 'file input)))
                     ((stringp path))
                     (file (ignore-errors (lispm-tools-file path))))
           (list file file nil)))
        ((or "read_buffer" "edit_buffer")
         (when-let* ((raw (alist-get 'buffer input))
                     ((stringp raw)))
           (let* ((name (or (ignore-errors (lispm-tools-buffer-name raw)) raw))
                  (buf (get-buffer name))
                  (file (and buf (buffer-file-name buf))))
             (if file
                 (list file file nil)
               (list (concat "buffer:" name) nil name)))))
        ((or "edit_definition" "eval_definition")
         (let* ((name (alist-get 'name input))
                (kind (alist-get 'kind input))
                (path (alist-get 'path input))
                (file (if (and (stringp path) (not (string-empty-p path)))
                          (ignore-errors (lispm-tools-file path))
                        (and (stringp name)
                             (fboundp 'lispm-develop--definition)
                             (ignore-errors
                               (nth 1 (lispm-develop--definition name kind nil)))))))
           (when (stringp file)
             (list file file nil)))))))

  (defun my/lispm-files--record (agent phase tool input errorp)
    "Note AGENT's call of TOOL on INPUT at PHASE in the files panel."
    (when (and my/lispm-files-panel (lispm-agent-p agent))
      (let* ((tool-name (and tool (fboundp 'lispm-tool-name)
                             (ignore-errors (lispm-tool-name tool))))
             (action (cdr (assoc tool-name my/lispm-files--tools))))
        (when action
          (let* ((root (my/lispm-files--root agent))
                 (root-dir (or (and (fboundp 'lispm-principal-root)
                                    (ignore-errors (lispm-principal-root root)))
                               default-directory))
                 (resolved (ignore-errors
                             (my/lispm-files--resolve agent tool-name input root-dir)))
                 (key (nth 0 resolved))
                 (file (nth 1 resolved))
                 (buffer (nth 2 resolved))
                 (active (eq phase 'start)))
            (when key
              (my/lispm-files--sync-turn root)
              (let* ((session (my/lispm-files--session root 'create))
                     (entries (plist-get session :entries))
                     (old (seq-find (lambda (e) (equal (plist-get e :key) key)) entries))
                     (entry (list :key key :file file :buffer buffer
                                  :action action :active active
                                  :error (and (eq phase 'finish) errorp t)
                                  :time (float-time)
                                  :count (1+ (or (and old (plist-get old :count)) 0))))
                     (rest (seq-remove (lambda (e) (equal (plist-get e :key) key))
                                       entries)))
                (my/lispm-files--set root :entries (cons entry (seq-take rest 39)))
                (when active
                  (my/lispm-files--ensure-window root
                                                 (my/lispm-files--session root)))
                ;; Redraw only what is already on screen (or after opening).
                (my/lispm-files--render root))))))))

  (defun my/lispm-files--quit-window-around (orig &optional window bury-or-kill)
    "Close a files panel window instead of letting ORIG switch buffers in it.
Whatever closes it -- `q', `quit-window', evil's quit -- counts as the user
closing the panel, so it is not reopened this turn."
    (let ((win (window-normalize-window window t)))
      (if (my/lispm-files--panel-window-p win)
          (my/lispm-files--close-window
           win (window-parameter win 'my/lispm-files-agent) t)
        (funcall orig window bury-or-kill))))

  (defun my/lispm-files--delete-other-windows-around (orig &optional window)
    "Keep the conversation when `C-x 1' is pressed inside the files panel.
From the panel, delete it and leave the conversation alone; from the
conversation, ORIG deletes the panel as any other window."
    (let ((win (window-normalize-window window t)))
      (if (my/lispm-files--panel-window-p win)
          (progn
            (my/lispm-files--close-window
             win (window-parameter win 'my/lispm-files-agent) t)
            nil)
        (funcall orig window))))

  (defun my/lispm-files--on-tool-call (agent phase tool input _result errorp)
    "Record AGENT's file tool calls at PHASE `start' and `finish'."
    (when my/lispm-files-panel
      (ignore-errors
        (my/lispm-files--record agent
                                (if (eq phase 'start) 'start 'finish)
                                tool input errorp))))

  (defun my/lispm-files--finish-turn (agent)
    "Close AGENT's files panel and forget this turn's file list."
    (let* ((session (my/lispm-files--session agent))
           (win (and session (plist-get session :window)))
           (buf (and session (plist-get session :buffer))))
      (when (window-live-p win)
        (let ((ignore-window-parameters t))
          (ignore-errors (delete-window win))))
      (when (buffer-live-p buf)
        (let ((kill-buffer-query-functions nil))
          (with-current-buffer buf (set-buffer-modified-p nil))
          (kill-buffer buf)))
      (my/lispm-files--set agent :busy nil :entries nil :window nil
                           :buffer nil :closed nil)))

  (defun my/lispm-files--on-state-change (agent)
    "Open or close AGENT's files panel as AGENT starts and stops working."
    (when (and my/lispm-files-panel (lispm-agent-p agent))
      (let* ((root (my/lispm-files--root agent))
             (busy (and (fboundp 'lispm-agent-busy-p)
                        (ignore-errors (lispm-agent-busy-p root)))))
        (if busy
            (let ((session (my/lispm-files--sync-turn root)))
              (my/lispm-files--set root :busy t)
              (when (and (plist-get session :entries)
                         (not (plist-get session :closed)))
                (my/lispm-files--ensure-window
                 root (my/lispm-files--session root))))
          (when-let* ((session (my/lispm-files--session root)))
            (when (plist-get session :busy)
              (my/lispm-files--finish-turn root)))))))

  (defun my/lispm-files--on-session-end (agent)
    "Remove files panel state when AGENT's session ends."
    (dolist (key (delete-dups (list agent (my/lispm-files--root agent))))
      (when (gethash key my/lispm-files--sessions)
        (my/lispm-files--finish-turn key)
        (remhash key my/lispm-files--sessions))))

  (defun my/lispm-files-open ()
    "Open the file or buffer on the line at point in the files panel."
    (interactive)
    (let ((object (and (fboundp 'lispm-object-at) (lispm-object-at))))
      (if object
          (lispm-act object)
        (user-error "%s" (lispm-tr "Nothing to act on here")))))

  (defun my/lispm-files-quit ()
    "Close the files panel window, keeping it closed for this turn."
    (interactive)
    (let ((win (selected-window)))
      (if (my/lispm-files--panel-window-p win)
          (my/lispm-files--close-window
           win (window-parameter win 'my/lispm-files-agent) t)
        (quit-window))))

  (defun my/lispm-files-refresh ()
    "Redraw the files panel."
    (interactive)
    (let ((agent (or (bound-and-true-p my/lispm-files--buffer-agent)
                     (window-parameter (selected-window) 'my/lispm-files-agent))))
      (when agent
        (my/lispm-files--render agent))))

  (defvar-keymap my/lispm-files-mode-map
    :doc "Keymap of `my/lispm-files-mode'."
    :parent special-mode-map
    "q" #'my/lispm-files-quit
    "RET" #'my/lispm-files-open
    "<return>" #'my/lispm-files-open
    "g" #'my/lispm-files-refresh)

  (define-derived-mode my/lispm-files-mode special-mode "LispM-Files"
    "Major mode of the LispM files panel.
Lists the files the agent is reading or changing this turn; RET or a click
opens one, `q' closes the panel."
    (setq-local truncate-lines t)
    (setq buffer-read-only t)
    (setq-local header-line-format
                (concat " " (propertize "λ Files" 'face 'bold) " "))
    ;; Evil's normal state keeps its own `q' (`quit-window') in an
    ;; auxiliary keymap that would hide ours; bind there too.
    (when (fboundp 'evil-define-key)
      (evil-define-key 'normal my/lispm-files-mode-map
        (kbd "q") #'my/lispm-files-quit
        (kbd "RET") #'my/lispm-files-open
        (kbd "g") #'my/lispm-files-refresh)))

  (defun my/lispm-files-toggle ()
    "Show or hide the files panel of the agent in this conversation."
    (interactive)
    (let* ((agent (or (and (fboundp 'my/lispm--mode-line-agent)
                           (my/lispm--mode-line-agent))
                      (bound-and-true-p lispm-current-agent)
                      (bound-and-true-p lispm-chat-agent)))
           (root (and agent (my/lispm-files--root agent))))
      (unless root
        (user-error "%s" (lispm-tr "No LispM agent here")))
      (let* ((session (my/lispm-files--sync-turn root))
             (win (plist-get session :window))
             (panel (or (and (my/lispm-files--panel-window-p win) win)
                        (my/lispm-files--window-for-agent root))))
        (if panel
            (my/lispm-files--close-window panel root t)
          (my/lispm-files--set root :closed nil)
          (if (my/lispm-files--ensure-window root (my/lispm-files--session root))
              (my/lispm-files--render root)
            (user-error "%s" (lispm-tr "No room for the files panel")))))))

  (defun my/lispm-files--stage-window-around (orig buffer &optional follow agent kind)
    "Return nil for file previews while the files panel is on; else ORIG."
    (if (and my/lispm-files-panel (eq (or kind 'code) 'code))
        nil
      (funcall orig buffer follow agent kind)))

  (with-eval-after-load 'lispm-stage
    (unless (advice-member-p #'my/lispm-files--stage-window-around
                             'lispm-stage-window)
      (advice-add 'lispm-stage-window :around
                  #'my/lispm-files--stage-window-around)))

  (with-eval-after-load 'lispm-chat
    (when (boundp 'lispm-chat-mode-map)
      (keymap-set lispm-chat-mode-map "C-c f" #'my/lispm-files-toggle)))

  (dolist (pair '((delete-window . my/lispm-files--delete-window-around)
                  (quit-window . my/lispm-files--quit-window-around)
                  (delete-other-windows . my/lispm-files--delete-other-windows-around)))
    (unless (advice-member-p (cdr pair) (car pair))
      (advice-add (car pair) :around (cdr pair))))

  (add-hook 'lispm-tool-call-functions #'my/lispm-files--on-tool-call)
  (add-hook 'lispm-state-change-functions #'my/lispm-files--on-state-change)
  (add-hook 'lispm-session-end-functions #'my/lispm-files--on-session-end)
  )

(provide 'init-lispm)
;;; init-lispm.el ends here
