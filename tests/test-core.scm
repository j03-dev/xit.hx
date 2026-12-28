(require "xit/xit-core.scm")
(require "tests/test-support.scm")

(provide xit-run-core-tests)

(define (xit-test-graph-commit short parents subject)
  (hash 'hash short 'full short 'parents parents 'author "Author"
    'subject subject 'decoration ""))

(define (xit-run-graph-rendering-tests)
  (let* ([commits
           (list (xit-test-graph-commit "aaaaaaa" '("bbbbbbb" "ccccccc") "Merge")
             (xit-test-graph-commit "bbbbbbb" '("ddddddd") "Main")
             (xit-test-graph-commit "ccccccc" '("ddddddd") "Topic")
             (xit-test-graph-commit "ddddddd" '() "Root"))]
         [rows (commits-display-lines commits)])
    (xit-test-equal! '() (commits-display-lines '()) "empty graph has no rows")
    (xit-test-equal! '("aaaaaaa" "bbbbbbb" "ccccccc" "ddddddd")
      (map commit-hash-from-line rows)
      "graph renders each commit in history order")
    (xit-test-contains! (car rows) "o─"
      "merge row connects to a second parent lane")
    (xit-test-contains! (cadr rows) "│"
      "topic lane stays visible while the main parent is rendered")
    (xit-test-contains! (list-ref rows 3) "Root"
      "both lanes reach their shared root")))

(define (xit-run-core-tests)
  (xit-run-graph-rendering-tests)
  (let* ([branch (parse-branch-header
                   "## feature...origin/feature [ahead 2, behind 1]")]
         [nul (string (integer->char 0))]
         [paths "staged λ [*].txt"]
         [unstaged-path "unstaged path.txt"]
         [untracked-path "new [file]*.txt"]
         [unmerged-path "conflict file.txt"]
         [status (parse-porcelain-status
                   (string-append
                     "## feature...origin/feature [ahead 2, behind 1]" nul
                     "M  " paths nul
                     " M " unstaged-path nul
                     "?? " untracked-path nul
                     "UU " unmerged-path nul))]
         [target-lines
           (list "Unstaged (1)" "> M  unstaged path.txt" "    +diff line")]
         [target (parse-line-target target-lines 1)]
         [sections (parse-buffer-sections
                     (list "Staged (1)" "> M  staged λ [*].txt"
                       "Unstaged (1)" "> M  unstaged path.txt"
                       "Untracked (1)" "> ?  new [file]*.txt"
                       "Unmerged (1)" "> UU  conflict file.txt"))]
         [actions
           (calculate-save-actions
             (hash 'staged '("staged.txt")
               'unstaged '("modified.txt" "discarded.txt")
               'untracked '("new.txt" "removed-new.txt"))
             (hash 'staged '("modified.txt" "new.txt" "added.txt")
               'unstaged '("staged.txt")
               'untracked '()))]
         [conflict-text
           (string-append "before\n<<<<<<< HEAD\nours one\n=======\ntheirs one\n"
             ">>>>>>> feature\nafter\n<<<<<<< HEAD\nours two\n=======\n"
             "theirs two\n>>>>>>> feature\n")]
         [blocks (parse-conflict-blocks conflict-text)]
         [resolved (resolve-conflict-blocks conflict-text '(ours both))]
         [diff-columns
           (split-diff-columns
             (string-append "diff --git a/file b/file\nindex 1..2\n"
               "--- a/file\n+++ b/file\n@@ -1 +1 @@\n-old\n+new\n"))]
         [nbsp (string (integer->char 160))]
         [commit-line (string-append "abc1234 Author" nbsp "o" nbsp "Subject")])
    (xit-test-equal! "feature" (hash-ref branch 'branch) "branch header name")
    (xit-test-equal! "origin/feature" (hash-ref branch 'upstream)
      "branch header upstream")
    (xit-test-equal! 2 (hash-ref branch 'ahead) "branch header ahead count")
    (xit-test-equal! 1 (hash-ref branch 'behind) "branch header behind count")
    (xit-test-equal! "diverged" (hash-ref branch 'status)
      "diverged branch status")
    (xit-test-equal! (list (cons "M" paths)) (hash-ref status 'staged)
      "porcelain staged path remains literal")
    (xit-test-equal! (list (cons "M" unstaged-path))
      (hash-ref status 'unstaged) "porcelain unstaged path")
    (xit-test-equal! (list untracked-path) (hash-ref status 'untracked)
      "porcelain untracked path")
    (xit-test-equal! (list (cons "UU" unmerged-path))
      (hash-ref status 'unmerged) "porcelain conflict path")
    (xit-test-equal! 'entry (hash-ref target 'type) "line target type")
    (xit-test-equal! 'unstaged (hash-ref target 'section)
      "line target section")
    (xit-test-equal! "unstaged path.txt" (hash-ref target 'path)
      "line target keeps spaces")
    (xit-test-equal! 'diff-line
      (hash-ref (parse-line-target target-lines 2) 'type)
      "inline diff is not a stageable target")
    (xit-test-equal! 'none (hash-ref (parse-line-target target-lines 3) 'type)
      "out-of-range line target")
    (xit-test-equal! "new [file]*.txt"
      (extract-entry-path "> ?  new [file]*.txt")
      "extract entry path with glob syntax")
    (xit-test-equal! #false (extract-entry-path "    +not an entry")
      "ignore inline diff when extracting paths")
    (xit-test-equal! '("staged λ [*].txt") (hash-ref sections 'staged)
      "parse staged buffer section")
    (xit-test-equal! '("unstaged path.txt") (hash-ref sections 'unstaged)
      "parse unstaged buffer section")
    (xit-test-equal! '("new [file]*.txt") (hash-ref sections 'untracked)
      "parse untracked buffer section")
    (xit-test-equal! '("conflict file.txt") (hash-ref sections 'unmerged)
      "parse unmerged buffer section")
    (xit-test-equal! '("modified.txt" "new.txt") (hash-ref actions 'stage)
      "save actions stage moved entries")
    (xit-test-equal! '("staged.txt") (hash-ref actions 'unstage)
      "save actions unstage moved entry")
    (xit-test-equal! '("discarded.txt") (hash-ref actions 'discard)
      "save actions discard removed unstaged")
    (xit-test-equal! '("removed-new.txt") (hash-ref actions 'clean)
      "save actions clean removed untracked")
    (xit-test-equal! 2 (length blocks) "parse multiple conflict blocks")
    (xit-test-equal! "ours one" (hash-ref (car blocks) 'ours)
      "parse ours conflict block")
    (xit-test-equal! "theirs one" (hash-ref (car blocks) 'theirs)
      "parse theirs conflict block")
    (xit-test-contains! resolved "before\nours one\nafter"
      "resolve ours while retaining context")
    (xit-test-contains! resolved "ours two\ntheirs two"
      "resolve both conflict sides")
    (xit-test-equal! "abc1234" (commit-hash-from-line commit-line)
      "parse hash from graph row")
    (xit-test-equal! "Subject" (commit-subject-from-line commit-line)
      "parse subject from graph row")
    (xit-test-equal! "topic" (parse-branch-line "* topic  origin/topic")
      "parse branch row")
    (xit-test-equal! #false (parse-branch-line "Keys: branch manager")
      "ignore branch manager header")
    (xit-test-contains! (format-conflict-diff "conflict file.txt" blocks
                         '(ours #false) 1 "main" "feature" conflict-text)
      "Resolved 1/2" "format conflict resolver progress")
    (xit-test-equal! "@@ -1 +1 @@\n-old\n" (car diff-columns)
      "split diff old side")
    (xit-test-equal! "@@ -1 +1 @@\n+new\n" (cdr diff-columns)
      "split diff new side")
    void))
