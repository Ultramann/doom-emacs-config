;;; tab-bar-stats.el --- Pure computation of top-bar system stats -*- lexical-binding: t; -*-

;; Functional core for the top bar's system-stats display.  Takes the raw
;; output of the stats subprocess plus prior counters and returns plain values;
;; the imperative shell (subprocess management, faces) lives in config.el.

(require 'subr-x)

(defun cmg/tab-bar-stats--sections (raw)
  "Split RAW into an alist of (NAME . TEXT), keyed by ===NAME=== marker lines."
  (let (sections cur-name cur)
    (dolist (line (split-string raw "\n"))
      (if (string-match "\\`===\\([A-Z]+\\)===\\'" line)
          (progn
            (when cur-name
              (push (cons cur-name (string-join (nreverse cur) "\n")) sections))
            (setq cur-name (match-string 1 line) cur nil))
        (when cur-name (push line cur))))
    (when cur-name
      (push (cons cur-name (string-join (nreverse cur) "\n")) sections))
    sections))

(defun cmg/compute-tab-bar-stats (raw memsize ncpu prev-in prev-out prev-time now)
  "Compute top-bar system stats from batched probe output RAW.

RAW is the delimited stats-subprocess output (===CPU===, ===VM===, ===NET===,
===BATT===, ===BRANCH=== sections).  MEMSIZE and NCPU are the machine byte
total and core count.  PREV-IN, PREV-OUT and PREV-TIME are the network byte
counters and `float-time' from the previous tick (PREV-TIME nil on first run).
NOW is the current `float-time'.

Return a plist:
  :cpu-pct   CPU use across all cores, percent
  :mem-pct   used memory (active+wired+compressed) as percent of MEMSIZE
  :in-rate   inbound network bytes/second since the previous tick
  :out-rate  outbound network bytes/second since the previous tick
  :in-bytes  current inbound byte counter
  :out-bytes current outbound byte counter
  :batt      battery percentage string (e.g. \"95%\"), or \"\"
  :branch    git branch name, or \"\""
  (let* ((sections (cmg/tab-bar-stats--sections raw))
         (sec (lambda (name) (string-trim (or (cdr (assoc name sections)) ""))))
         (cpu-raw (string-to-number (funcall sec "CPU")))
         (cpu-pct (/ cpu-raw (max 1 ncpu)))
         (vm (funcall sec "VM"))
         (page-size (if (string-match "page size of \\([0-9]+\\)" vm)
                        (string-to-number (match-string 1 vm)) 16384))
         (active (if (string-match "Pages active:[ \t]+\\([0-9]+\\)\\." vm)
                     (string-to-number (match-string 1 vm)) 0))
         (wired (if (string-match "Pages wired down:[ \t]+\\([0-9]+\\)\\." vm)
                    (string-to-number (match-string 1 vm)) 0))
         (compressed (if (string-match "Pages occupied by compressor:[ \t]+\\([0-9]+\\)\\." vm)
                         (string-to-number (match-string 1 vm)) 0))
         (mem-used (* (float (+ active wired compressed)) page-size))
         (mem-pct (if (> memsize 0) (* 100.0 (/ mem-used memsize)) 0.0))
         (net-parts (split-string (funcall sec "NET")))
         (in-bytes (string-to-number (or (nth 0 net-parts) "0")))
         (out-bytes (string-to-number (or (nth 1 net-parts) "0")))
         (dt (if prev-time (max 0.1 (- now prev-time)) 1.0))
         (in-rate (if (> prev-in 0) (/ (max 0 (- in-bytes prev-in)) dt) 0.0))
         (out-rate (if (> prev-out 0) (/ (max 0 (- out-bytes prev-out)) dt) 0.0)))
    (list :cpu-pct cpu-pct
          :mem-pct mem-pct
          :in-rate in-rate
          :out-rate out-rate
          :in-bytes in-bytes
          :out-bytes out-bytes
          :batt (funcall sec "BATT")
          :branch (funcall sec "BRANCH"))))

(provide 'tab-bar-stats)
;;; tab-bar-stats.el ends here
