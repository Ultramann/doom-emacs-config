;;; tab-bar-stats-test.el --- ERT tests for the pure tab-bar stats core -*- lexical-binding: t; -*-

;; Run: emacs -Q --batch -L . -l tab-bar-stats-test.el -f ert-run-tests-batch-and-exit

(require 'ert)
(require 'tab-bar-stats)

(defun cmg-test--approx (a b)
  "Non-nil when floats A and B are within 1e-6."
  (< (abs (- a b)) 1e-6))

(defconst cmg-test--vm
  "Mach Virtual Memory Statistics: (page size of 16384 bytes)
Pages free:                          123456.
Pages active:                        100000.
Pages inactive:                       50000.
Pages speculative:                     2000.
Pages wired down:                     50000.
Pages purgeable:                       1000.
Pages occupied by compressor:         25000."
  "A vm_stat fixture: page size 16384; active 100000, wired 50000, compressed 25000.")

(defun cmg-test--raw (&optional cpu net batt branch)
  "Build a batched-probe RAW string with overridable sections."
  (concat "===CPU===\n" (or cpu "800.0") "\n"
          "===VM===\n" cmg-test--vm "\n"
          "===NET===\n" (or net "2000 5000") "\n"
          "===BATT===\n" (or batt "95%") "\n"
          "===BRANCH===\n" (or branch "main")))

(ert-deftest cmg-stats-cpu-divided-by-cores ()
  (let ((s (cmg/compute-tab-bar-stats (cmg-test--raw "800.0") 28672000000 8 1000 4000 98.0 100.0)))
    (should (cmg-test--approx (plist-get s :cpu-pct) 100.0))))

(ert-deftest cmg-stats-cpu-other-core-count ()
  (let ((s (cmg/compute-tab-bar-stats (cmg-test--raw "200.0") 28672000000 4 0 0 nil 100.0)))
    (should (cmg-test--approx (plist-get s :cpu-pct) 50.0))))

(ert-deftest cmg-stats-memory-percent ()
  ;; (100000 active + 50000 wired + 25000 compressed) * 16384 / 28672000000 = 10%
  (let ((s (cmg/compute-tab-bar-stats (cmg-test--raw) 28672000000 8 1000 4000 98.0 100.0)))
    (should (cmg-test--approx (plist-get s :mem-pct) 10.0))))

(ert-deftest cmg-stats-memory-zero-memsize-is-zero ()
  (let ((s (cmg/compute-tab-bar-stats (cmg-test--raw) 0 8 0 0 nil 100.0)))
    (should (cmg-test--approx (plist-get s :mem-pct) 0.0))))

(ert-deftest cmg-stats-network-rates ()
  ;; dt = 2s; (2000-1000)/2 = 500 B/s in, (5000-4000)/2 = 500 B/s out
  (let ((s (cmg/compute-tab-bar-stats (cmg-test--raw nil "2000 5000") 28672000000 8 1000 4000 98.0 100.0)))
    (should (cmg-test--approx (plist-get s :in-rate) 500.0))
    (should (cmg-test--approx (plist-get s :out-rate) 500.0))
    (should (= (plist-get s :in-bytes) 2000))
    (should (= (plist-get s :out-bytes) 5000))))

(ert-deftest cmg-stats-first-run-has-zero-rates ()
  (let ((s (cmg/compute-tab-bar-stats (cmg-test--raw nil "2000 5000") 28672000000 8 0 0 nil 100.0)))
    (should (cmg-test--approx (plist-get s :in-rate) 0.0))
    (should (cmg-test--approx (plist-get s :out-rate) 0.0))
    (should (= (plist-get s :in-bytes) 2000))
    (should (= (plist-get s :out-bytes) 5000))))

(ert-deftest cmg-stats-empty-netstat-is-zero ()
  (let ((s (cmg/compute-tab-bar-stats (cmg-test--raw nil "") 28672000000 8 1000 4000 98.0 100.0)))
    (should (= (plist-get s :in-bytes) 0))
    (should (= (plist-get s :out-bytes) 0))
    (should (cmg-test--approx (plist-get s :in-rate) 0.0))))

(ert-deftest cmg-stats-missing-battery-is-empty ()
  (let ((s (cmg/compute-tab-bar-stats (cmg-test--raw nil nil "") 28672000000 8 0 0 nil 100.0)))
    (should (equal (plist-get s :batt) ""))))

(ert-deftest cmg-stats-battery-and-branch-parsed ()
  (let ((s (cmg/compute-tab-bar-stats (cmg-test--raw nil nil "95%" "feature/x") 28672000000 8 0 0 nil 100.0)))
    (should (equal (plist-get s :batt) "95%"))
    (should (equal (plist-get s :branch) "feature/x"))))

(provide 'tab-bar-stats-test)
;;; tab-bar-stats-test.el ends here
