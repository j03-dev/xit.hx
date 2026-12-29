(require "xit/xit-core.scm")
(require "tests/test-support.scm")

(provide xit-run-workflow-tests)

(define (xit-run-status-diff-commit-tests root)
  (let* ([repo (xit-new-repo! root "working repo")]
         [tracked "tracked [*] λ.txt"]
         [untracked "new file [glob]*.txt"]
         [tracked-path (path-join repo tracked)]
         [untracked-path (path-join repo untracked)])
    (xit-write-text! tracked-path "original\n")
    (xit-commit-all! repo "Initial snapshot")
    (xit-write-text! tracked-path "modified\n")
    (let* ([entries (git-status-entries repo)]
           [unstaged (car (hash-ref entries 'unstaged))]
           [target (hash 'type 'entry 'section 'unstaged 'path tracked)])
      (xit-test-equal! tracked (cdr unstaged)
        "status reports literal path with spaces, unicode, and glob syntax")
      (xit-test-contains! (git-diff-target repo target) "+modified"
        "show unstaged file diff"))
    (let ([target (hash 'type 'entry 'section 'unstaged 'path tracked)])
      (xit-test-assert! (hash-ref (git-stage-target! repo target) 'success)
        "stage a literal path")
      (let* ([entries (git-status-entries repo)]
             [staged-target
               (hash 'type 'entry 'section 'staged 'path tracked)])
        (xit-test-equal! tracked
          (cdr (car (hash-ref entries 'staged)))
          "staged status preserves the exact path")
        (xit-test-contains! (git-diff-target repo staged-target) "+modified"
          "show staged file diff")
        (xit-test-assert! (hash-ref (git-unstage-target! repo staged-target)
                           'success)
          "unstage literal path")
        (xit-test-assert! (hash-ref (git-discard-target! repo target) 'success)
          "discard changes to literal path")
        (xit-test-equal! '() (hash-ref (git-status-entries repo) 'unstaged)
          "discard restores tracked file")))
    (xit-write-text! untracked-path "new content\n")
    (let* ([target (hash 'type 'entry 'section 'untracked 'path untracked)]
           [selection (git-stage-targets! repo (list target))])
      (xit-test-assert! (hash-ref selection 'success)
        "stage selected untracked file")
      (xit-test-equal! 1 (hash-ref selection 'count)
        "selection stage count")
      (let ([unstaged
              (git-unstage-targets! repo
                (list (hash 'type 'entry 'section 'staged 'path untracked)))])
        (xit-test-assert! (hash-ref unstaged 'success)
          "selection unstage eligible entry")
        (xit-test-equal! 1 (hash-ref unstaged 'count)
          "selection unstage count"))
      (xit-test-equal! (list untracked) (hash-ref (git-status-entries repo)
                                         'untracked)
        "selection unstage restores untracked entry"))
    (xit-test-assert! (hash-ref (git-stage-all! repo) 'success)
      "stage all changes")
    (xit-test-equal! '() (hash-ref (git-status-entries repo) 'untracked)
      "stage all includes untracked files")
    (xit-test-assert! (hash-ref (git-unstage-all! repo) 'success)
      "unstage all changes")
    (xit-test-equal! (list untracked) (hash-ref (git-status-entries repo)
                                       'untracked)
      "unstage all returns new file to untracked")
    (xit-test-assert! (hash-ref
                       (git-discard-target! repo
                         (hash 'type 'entry 'section 'untracked 'path untracked))
                       'success)
      "discard untracked literal path")
    (xit-test-equal! '() (hash-ref (git-status-entries repo) 'untracked)
      "discard removes only selected untracked path")
    (xit-write-text! tracked-path "commit me\n")
    (xit-write-text! untracked-path "also commit me\n")
    (xit-test-assert! (hash-ref (git-stage-all! repo) 'success)
      "stage changes for commit")
    (xit-test-assert! (hash-ref (git-commit! repo "Workflow commit") 'success)
      "commit staged changes")
    (xit-test-assert! (git-has-commits? repo) "repository has a commit")
    (let* ([entries (git-status-entries repo)]
           [commits (git-recent-commits repo)]
           [head (git-head-info repo)]
           [status-buffer (format-status-buffer repo head entries commits #false)])
      (xit-test-equal! "Workflow commit"
        (hash-ref (car commits) 'subject)
        "recent commits include new commit")
      (xit-test-contains! status-buffer "Head:    main (local)"
        "render current branch and status")
      (xit-test-contains! status-buffer "Commit Graph"
        "render commit graph in status buffer")
      (xit-test-contains! status-buffer "Working tree clean"
        "render clean working tree"))
    (xit-test-assert! (hash-ref (git-commit! repo "Amended workflow commit" #true)
                       'success)
      "amend current commit")
    (xit-test-equal! "Amended workflow commit"
      (hash-ref (car (git-recent-commits repo)) 'subject)
      "amend updates graph subject")
    void))

(define (xit-run-branch-graph-tests root)
  (let* ([repo (xit-new-repo! root "branch repo")]
         [tracked-path (path-join repo "base.txt")])
    (xit-write-text! tracked-path "base\n")
    (xit-commit-all! repo "base commit")
    (xit-test-assert! (hash-ref (git-branch-create! repo "topic" "main")
                       'success)
      "create branch from checked-out branch")
    (xit-write-text! (path-join repo "topic.txt") "topic\n")
    (xit-commit-all! repo "topic commit")
    (xit-test-assert! (hash-ref (git-branch-checkout! repo "main") 'success)
      "checkout local branch")
    (xit-test-equal! "main" (hash-ref (git-head-info repo) 'branch)
      "checkout changes current branch")
    (xit-test-assert! (hash-ref (git-branch-rename! repo "topic" "renamed-topic")
                       'success)
      "rename local branch")
    (xit-test-assert! (git-local-branch? repo "renamed-topic")
      "renamed branch exists")
    (xit-test-assert! (not (hash-ref (git-branch-delete! repo "main") 'success))
      "refuse deleting checked-out branch")
    (xit-test-assert! (hash-ref (git-branch-delete! repo "renamed-topic")
                       'success)
      "delete non-current branch")
    (xit-test-assert! (hash-ref (git-branch-create! repo "merge-source" "main")
                       'success)
      "create merge source branch")
    (xit-write-text! (path-join repo "merged.txt") "merge result\n")
    (xit-commit-all! repo "merge source change")
    (xit-test-assert! (hash-ref (git-branch-checkout! repo "main") 'success)
      "return to target branch")
    (xit-test-contains! (git-branch-diff repo "main" "merge-source")
      "+merge result"
      "branch diff returns text for selected comparison")
    (let ([merge (git-branch-merge! repo "merge-source")])
      (xit-test-assert! (hash-ref merge 'success) "merge selected branch")
      (xit-test-assert! (not (hash-ref merge 'conflicts))
        "non-conflicting merge completes"))
    (let ([tag-result (git-tag-create! repo (xit-head-hash repo) "graph-tag")])
      (xit-test-assert! (hash-ref tag-result 'success)
        "create tag for graph decoration"))
    (let* ([branches (git-branch-list repo)]
           [head (git-head-info repo)]
           [branch-buffer (format-branch-buffer repo head branches #false)]
           [commits (git-recent-commits repo)]
           [graph-buffer (format-graph-buffer head commits)]
           [tagged-subject
             (string-append "graph-tag"
               (string (integer->char 160))
               (hash-ref (car commits) 'subject))])
      (xit-test-assert! (>= (length branches) 2)
        "list branches including current and merged topic")
      (xit-test-contains! branch-buffer "Branches ("
        "render branch manager")
      (xit-test-contains! branch-buffer "main"
        "branch manager shows current branch")
      (xit-test-contains! graph-buffer "Branch Graph"
        "render full branch graph")
      (xit-test-contains! graph-buffer "merge source change"
        "graph includes branch commit subject")
      (xit-test-contains! graph-buffer tagged-subject
        "graph shows local tag before commit subject")
      (xit-test-not-contains! graph-buffer (string (integer->char 2060))
        "graph tag decoration uses no zero-width marker characters")
      (xit-test-contains! (car (commits-display-lines commits)) "o"
        "graph rows include commit nodes"))
    (xit-test-assert! (member "graph-tag" (git-tag-list repo))
      "tag list includes local tag for branch source picker")
    (xit-git-ok! repo '("checkout" "-b" "unmerged-only" "main"))
    (xit-write-text! (path-join repo "unmerged-only.txt") "unmerged\n")
    (xit-commit-all! repo "unmerged-only subject")
    (let ([branch-fingerprint (git-refs-fingerprint repo)])
      (xit-test-assert! (member "unmerged-only subject"
                         (map (lambda (commit) (hash-ref commit 'subject))
                           (git-recent-commits repo)))
        "graph includes commits reachable from the current branch")
      (xit-git-ok! repo '("checkout" "main"))
      (xit-test-assert! (not (member "unmerged-only subject"
                            (map (lambda (commit) (hash-ref commit 'subject))
                              (git-recent-commits repo))))
        "graph excludes commits from other local branches")
      (xit-test-assert! (not (string=? branch-fingerprint
                                (git-refs-fingerprint repo)))
        "graph fingerprint changes when HEAD switches branches"))
    void))

(define (xit-run-conflict-tests root)
  (let* ([repo (xit-new-repo! root "conflict repo")]
         [ours-path (path-join repo "ours file.txt")]
         [theirs-path (path-join repo "theirs file.txt")])
    (xit-write-text! ours-path "base ours\n")
    (xit-write-text! theirs-path "base theirs\n")
    (xit-commit-all! repo "conflict base")
    (xit-test-assert! (hash-ref (git-branch-create! repo "incoming" "main")
                       'success)
      "create incoming conflict branch")
    (xit-write-text! ours-path "incoming ours\n")
    (xit-write-text! theirs-path "incoming theirs\n")
    (xit-commit-all! repo "incoming changes")
    (xit-test-assert! (hash-ref (git-branch-checkout! repo "main") 'success)
      "checkout conflict target branch")
    (xit-write-text! ours-path "current ours\n")
    (xit-write-text! theirs-path "current theirs\n")
    (xit-commit-all! repo "current changes")
    (let ([merge (git-branch-merge! repo "incoming")])
      (xit-test-assert! (hash-ref merge 'success) "start conflicting merge")
      (xit-test-assert! (hash-ref merge 'conflicts)
        "report conflicts without losing merge state"))
    (xit-test-assert! (git-merge-in-progress? repo)
      "detect merge in progress")
    (xit-test-equal! "incoming" (git-merge-branch-name repo)
      "identify incoming branch")
    (let* ([snapshot (git-repo-snapshot repo)]
           [merge-info (hash-ref snapshot 'merge-info)]
           [buffer (format-status-buffer repo (hash-ref snapshot 'head)
                     (hash-ref snapshot 'entries) (hash-ref snapshot 'commits)
                     #false '("ours file.txt") (hash-ref snapshot 'graph-lines)
                     merge-info (box (hash)))])
      (xit-test-contains! buffer "Merging: incoming (2 unresolved)"
        "status renders merge metadata from the snapshot")
      (xit-test-contains! buffer "incoming ours"
        "expanded conflict renders incoming content from the selected file")
      (xit-test-not-contains! buffer "incoming theirs"
        "collapsed conflict omits the other file's diff"))
    (let ([unmerged (hash-ref (git-status-entries repo) 'unmerged)])
      (xit-test-equal! 2 (length unmerged) "status lists both conflict files")
      (xit-test-assert! (hash-ref (git-resolve-ours! repo "ours file.txt")
                         'success)
        "resolve conflict using current branch")
      (xit-test-assert! (hash-ref (git-resolve-theirs! repo "theirs file.txt")
                         'success)
        "resolve conflict using incoming branch"))
    (xit-test-equal! "current ours\n" (xit-read-text ours-path)
      "ours resolution writes current contents")
    (xit-test-equal! "incoming theirs\n" (xit-read-text theirs-path)
      "theirs resolution writes incoming contents")
    (xit-test-equal! '() (hash-ref (git-status-entries repo) 'unmerged)
      "resolved files are staged")
    (xit-test-assert! (hash-ref (git-merge-continue! repo) 'ok)
      "continue resolved merge")
    (xit-test-assert! (not (git-merge-in-progress? repo))
      "merge continuation clears merge state")
    (xit-test-equal! (hash 'active #false 'branch #false)
      (hash-ref (git-repo-snapshot repo) 'merge-info)
      "a fresh snapshot clears merge metadata after continuation")
    void))

(define (xit-run-remote-tests root)
  (let* ([remote (xit-new-bare-repo! root "origin repo.git")]
         [repo (xit-new-repo! root "remote worktree")]
         [clone-path (path-join root "remote clone")])
    (xit-write-text! (path-join repo "file.txt") "first\n")
    (xit-commit-all! repo "first remote commit")
    (xit-git-ok! repo (list "remote" "add" "origin" remote))
    (xit-test-equal! '("push" "--set-upstream" "--tags" "origin" "main")
      (git-push-args repo)
      "first push publishes and tracks branch")
    (xit-test-assert! (hash-ref (git-push! repo) 'success)
      "push to local bare remote")
    (xit-git-ok! root (list "clone" remote clone-path))
    (xit-configure-repo! clone-path)
    (xit-write-text! (path-join clone-path "file.txt") "second\n")
    (xit-commit-all! clone-path "remote update")
    (xit-test-assert! (hash-ref (git-push! clone-path) 'success)
      "push update from cloned worktree")
    (xit-git-ok! repo '("fetch" "origin"))
    (let* ([branches (git-branch-list repo)]
           [main (car (filter (lambda (branch)
                               (string=? (hash-ref branch 'name) "main"))
                       branches))]
           [sources (git-remote-branch-sources repo)])
      (xit-test-equal! 1 (hash-ref main 'behind)
        "branch manager sees remote commits to pull")
      (xit-test-equal! "need pull" (hash-ref main 'status)
        "branch manager reports pull requirement")
      (xit-test-assert! (member "origin/main" sources)
        "list cached remote branch source"))
    (xit-test-assert! (hash-ref (git-pull! repo) 'success)
      "pull from local bare remote")
    (xit-test-equal! "remote update"
      (hash-ref (car (git-recent-commits repo)) 'subject)
      "pull updates local history")
    (xit-write-text! (path-join repo "file.txt") "third\n")
    (xit-commit-all! repo "local update")
    (let* ([branches (git-branch-list repo)]
           [main (car (filter (lambda (branch)
                               (string=? (hash-ref branch 'name) "main"))
                       branches))])
      (xit-test-equal! 1 (hash-ref main 'ahead)
        "branch manager sees local commits to push")
      (xit-test-equal! 0 (hash-ref main 'behind)
        "ahead branch has no remote commits to pull")
      (xit-test-equal! "need push" (hash-ref main 'status)
        "branch manager reports push requirement"))
    (xit-test-equal! '("push" "--tags" "origin" "main") (git-push-args repo)
      "tracked upstream uses ordinary push")
    (xit-test-assert! (hash-ref (git-push! repo) 'success)
      "push local update")
    (xit-git-ok! clone-path '("switch" "-c" "topic"))
    (xit-write-text! (path-join clone-path "topic.txt") "remote topic\n")
    (xit-commit-all! clone-path "remote topic commit")
    (xit-test-assert! (hash-ref (git-push! clone-path) 'success)
      "push new remote branch")
    (xit-git-ok! repo '("fetch" "origin"))
    (xit-test-assert! (member "origin/topic" (git-remote-branch-sources repo))
      "show fetched remote branch as a source")
    (xit-test-assert! (hash-ref (git-branch-checkout! repo "origin/topic")
                       'success)
      "check out remote branch as local tracking branch")
    (xit-test-equal! "topic" (hash-ref (git-head-info repo) 'branch)
      "remote checkout switches to local tracking branch")
    (xit-git-ok! repo
      '("remote" "set-url" "origin" "/tmp/xit.hx-test-missing-remote"))
    (xit-test-assert! (member "origin/main" (git-remote-branch-sources repo))
      "cached remote refs remain available after remote failure")
    (xit-test-assert! (member "origin/topic" (git-remote-branch-sources repo))
      "cached topic ref remains available offline")
    (xit-test-assert! (not (hash-ref (git-push! repo) 'success))
      "failed push reports failure without network access")
    (xit-test-assert! (not (hash-ref (git-pull! repo) 'success))
      "failed pull reports failure without network access")
    void))

(define (xit-run-merge-abort-tests root)
  (let* ([repo (xit-new-repo! root "abort-repo")]
         [path (path-join repo "conflict.txt")])
    (xit-write-text! path "base\n")
    (xit-commit-all! repo "abort base")
    (xit-test-assert! (hash-ref (git-branch-create! repo "incoming" "main")
                       'success)
      "create branch for abort workflow")
    (xit-write-text! path "incoming\n")
    (xit-commit-all! repo "incoming change")
    (xit-test-assert! (hash-ref (git-branch-checkout! repo "main") 'success)
      "return to branch before abort workflow")
    (xit-write-text! path "current\n")
    (xit-commit-all! repo "current change")
    (let ([merge (git-branch-merge! repo "incoming")])
      (xit-test-assert! (hash-ref merge 'success)
        "start merge to abort")
      (xit-test-assert! (hash-ref merge 'conflicts)
        "abort workflow begins with unresolved conflict"))
    (xit-test-assert! (git-merge-in-progress? repo)
      "merge is active before abort")
    (xit-test-assert! (hash-ref (git-merge-abort! repo) 'ok)
      "abort unresolved merge")
    (xit-test-assert! (not (git-merge-in-progress? repo))
      "merge abort clears merge state")
    (xit-test-equal! '() (hash-ref (git-status-entries repo) 'unmerged)
      "merge abort removes conflict entries")
    (xit-test-equal! "current\n" (xit-read-text path)
      "merge abort restores current branch content")
    void))

(define (xit-run-reword-tests root)
  (let* ([repo (xit-new-repo! root "reword-repo")]
         [tracked (path-join repo "history.txt")])
    (xit-write-text! tracked "one\n")
    (xit-commit-all! repo "old subject\n\nold body")
    (let ([old-hash (xit-head-hash repo)])
      (xit-write-text! tracked "two\n")
      (xit-commit-all! repo "new subject")
      (let ([result (git-commit-reword! repo old-hash
                     "rewritten old subject\n\nrewritten body")])
        (xit-test-assert! (hash-ref result 'success)
          (string-append "reword linear ancestor commit: "
            (hash-ref result 'message))))
      (xit-test-equal! "rewritten old subject"
        (hash-ref (list-ref (git-recent-commits repo) 1) 'subject)
        "graph shows reworded ancestor")
      (xit-test-assert! (hash-ref (git-commit-reword! repo (xit-head-hash repo)
                                   "new head title\n\nnew head body")
                         'success)
        "reword checked-out commit")
      (xit-test-equal! "new head title"
        (hash-ref (car (git-recent-commits repo)) 'subject)
        "graph shows reworded HEAD"))
    (xit-test-assert! (not (hash-ref (git-commit-reword! repo ""
                                      "empty target")
                            'success))
      "reject missing reword target")
    (xit-test-assert! (not (hash-ref (git-commit-reword! repo
                                      (xit-head-hash repo)
                                      "\nbody only")
                            'success))
      "reject empty reword subject")
    (xit-test-assert! (hash-ref (git-branch-create! repo "other" "main")
                       'success)
      "create unrelated branch for reword refusal")
    (xit-write-text! (path-join repo "other.txt") "other branch\n")
    (xit-commit-all! repo "other branch commit")
    (let ([other-hash (xit-head-hash repo)])
      (xit-test-assert! (hash-ref (git-branch-checkout! repo "main") 'success)
        "checkout before rewording other branch commit")
      (xit-test-assert! (not (hash-ref (git-commit-reword! repo other-hash
                                        "should be refused")
                              'success))
        "refuse rewording commit from another branch"))
    (xit-test-assert! (hash-ref (git-branch-merge! repo "other") 'success)
      "merge unrelated branch to create graph merge")
    (let ([merge-hash (xit-head-hash repo)])
      (xit-write-text! tracked "after merge\n")
      (xit-commit-all! repo "after merge commit")
      (xit-test-assert! (not (hash-ref (git-commit-reword! repo merge-hash
                                        "should not rewrite merge")
                              'success))
        "refuse rewording older merge commit"))
    void))

(define (xit-run-git-process-safety-tests root)
  (let* ([repo (xit-new-repo! root "process safety repo")]
         [env-args
           '("-c"
             "alias.xit-env=!printf 'prompt=<%s> extra=<%s>' \"${GIT_TERMINAL_PROMPT-unset}\" \"${XIT_TEST_GIT_EXTRA-unset}\""
             "xit-env")]
         [remote-env-args
           '("-c"
             "alias.xit-remote-env=!printf 'prompt=<%s> ssh=<%s> git_ssh=<%s>' \"${GIT_TERMINAL_PROMPT-unset}\" \"${GIT_SSH_COMMAND-unset}\" \"${GIT_SSH-unset}\""
             "xit-remote-env")]
         [stdin-args
           '("-c"
             "alias.xit-stdin=!sh -c 'if read line; then printf got:%s \"$line\"; else printf eof; fi'"
             "xit-stdin")]
         [prompt-enabled (list (cons "GIT_TERMINAL_PROMPT" "1"))]
         [default-env (git-exec repo env-args)]
         [override-env (git-exec repo env-args
                        (cons (cons "XIT_TEST_GIT_EXTRA" "two words")
                          prompt-enabled))]
         [reset-env (git-exec repo env-args '())]
         [stdin-result (git-exec repo stdin-args)]
         [override-stdin-result (git-exec repo stdin-args prompt-enabled)]
         [remote-default (git-remote-exec repo remote-env-args)]
         [remote-caller-ssh
           (git-remote-exec repo remote-env-args
             (list (cons "GIT_SSH_COMMAND" "custom-ssh")))]
         [remote-caller-git-ssh
           (git-remote-exec repo remote-env-args
             (list (cons "GIT_SSH" "custom-git-ssh")))]
         [fake-bin (path-join root "fake-ssh-bin")]
         [fake-ssh (path-join fake-bin "ssh")]
         [ssh-log (path-join root "ssh-args.log")]
         [path-value (env-var "PATH")])
    (xit-test-assert! (hash-ref default-env 'ok)
      "git-exec runs command with default process safety settings")
    (xit-test-equal! "prompt=<0> extra=<unset>" (hash-ref default-env 'stdout)
      "git-exec disables git terminal prompts by default")
    (xit-test-assert! (hash-ref override-env 'ok)
      "git-exec runs command with caller environment settings")
    (xit-test-equal! "prompt=<1> extra=<two words>" (hash-ref override-env 'stdout)
      "git-exec preserves both the prompt override and other caller settings")
    (xit-test-assert! (hash-ref reset-env 'ok)
      "git-exec runs command with an explicit empty environment list")
    (xit-test-equal! (hash-ref default-env 'stdout) (hash-ref reset-env 'stdout)
      "git-exec applies the defaults again after a call with overrides")
    (xit-test-assert! (hash-ref stdin-result 'ok)
      "git-exec completes commands that read stdin")
    (xit-test-equal! "eof" (trim (hash-ref stdin-result 'stdout))
      "git-exec redirects child stdin away from the Helix terminal")
    (xit-test-assert! (hash-ref override-stdin-result 'ok)
      "git-exec completes a stdin reader even with prompts enabled")
    (xit-test-equal! "eof" (trim (hash-ref override-stdin-result 'stdout))
      "git-exec still redirects stdin when the caller enables terminal prompts")
    (xit-test-assert! (hash-ref remote-default 'ok)
      "git-remote-exec runs remote safety alias")
    (xit-test-equal!
      "prompt=<0> ssh=<ssh -o BatchMode=yes> git_ssh=<unset>"
      (trim (hash-ref remote-default 'stdout))
      "git-remote-exec adds a non-interactive SSH default")
    (xit-test-equal!
      "prompt=<0> ssh=<custom-ssh> git_ssh=<unset>"
      (trim (hash-ref remote-caller-ssh 'stdout))
      "git-remote-exec preserves caller GIT_SSH_COMMAND")
    (xit-test-equal!
      "prompt=<0> ssh=<unset> git_ssh=<custom-git-ssh>"
      (trim (hash-ref remote-caller-git-ssh 'stdout))
      "git-remote-exec does not override caller GIT_SSH")
    (xit-git-ok! repo '("config" "core.sshCommand" "config-ssh"))
    (xit-test-equal!
      "prompt=<0> ssh=<unset> git_ssh=<unset>"
      (trim (hash-ref (git-remote-exec repo remote-env-args) 'stdout))
      "git-remote-exec respects configured core.sshCommand")
    (xit-git-ok! repo '("config" "--unset" "core.sshCommand"))
    (xit-test-assert! (hash-ref
                       (xit-run-process "mkdir" (list "-p" fake-bin))
                       'ok)
      "create fake ssh directory")
    (xit-write-text! fake-ssh
      "#!/bin/sh\nprintf '%s\\n' \"$@\" > \"$XIT_SSH_LOG\"\nexit 1\n")
    (xit-test-assert! (hash-ref
                       (xit-run-process "chmod" (list "+x" fake-ssh))
                       'ok)
      "mark fake ssh executable")
    (let ([result
            (git-remote-exec repo
              '("ls-remote" "ssh://example.invalid/repo")
              (list (cons "PATH" (string-append fake-bin ":" path-value))
                (cons "XIT_SSH_LOG" ssh-log)))])
      (xit-test-assert! (not (hash-ref result 'ok))
        "remote command with unreachable SSH host fails")
      (xit-test-contains! (xit-read-text ssh-log) "BatchMode=yes"
        "git-remote-exec invokes ssh in non-interactive batch mode"))
    void))

(define (xit-run-tag-tests root)
  (let* ([remote (xit-new-bare-repo! root "tag origin.git")]
         [repo (xit-new-repo! root "tag repo")]
         [tracked (path-join repo "tag.txt")])
    (xit-write-text! tracked "base\n")
    (xit-commit-all! repo "tag base")
    (let* ([base-hash (xit-head-hash repo)]
           [created (begin
                     (xit-write-text! tracked "head\n")
                     (xit-commit-all! repo "tag head")
                     (git-tag-create! repo base-hash "v1"))])
      (xit-test-assert! (hash-ref created 'success)
        (string-append "create lightweight tag: "
          (hash-ref created 'message)))
      (let ([tagged (git-exec repo '("rev-parse" "v1^{commit}"))])
        (xit-test-assert! (hash-ref tagged 'ok)
          "created tag resolves")
        (xit-test-equal! base-hash (trim (hash-ref tagged 'stdout))
          "tag points at the selected commit"))
      (let ([tag-type (git-exec repo '("cat-file" "-t" "refs/tags/v1"))])
        (xit-test-equal! "commit" (trim (hash-ref tag-type 'stdout))
          "tag object is lightweight"))
      (xit-git-ok! repo '("config" "tag.gpgSign" "true"))
      (let ([signed (git-tag-create! repo base-hash "v-signed")])
        (xit-test-assert! (hash-ref signed 'success)
          "create lightweight tag when tag.gpgSign is enabled")
        (xit-test-equal! "commit"
          (trim (hash-ref (git-exec repo
                           '("cat-file" "-t" "refs/tags/v-signed"))
                 'stdout))
          "tag.gpgSign does not turn tag into an annotated object"))
      (xit-git-ok! repo '("config" "--unset" "tag.gpgSign"))
      (xit-git-ok! repo (list "branch" "v1" base-hash))
      (xit-git-ok! repo (list "branch" "refs/tags/release" base-hash))
      (let ([release (git-tag-create! repo base-hash "release")]
            [comma (git-tag-create! repo base-hash "release,one")])
        (xit-test-assert! (hash-ref release 'success)
          "create tag when a branch named refs/tags/release exists")
        (xit-test-assert! (hash-ref comma 'success)
          "create tag name containing a comma"))
      (let ([tags (git-tag-list repo)])
        (xit-test-assert! (member "v1" tags)
          "tag list strips namespace when a branch has the same name")
        (xit-test-assert! (not (member "tags/v1" tags))
          "tag list does not use ambiguous short refname")
        (xit-test-assert! (member "release,one" tags)
          "tag list preserves commas in tag names"))
      (let ([checkout (git-tag-checkout! repo "v1")])
        (xit-test-assert! (hash-ref checkout 'success)
          "check out local tag even when a branch has the same name")
        (xit-test-equal! base-hash (xit-head-hash repo)
          "tag checkout moves HEAD to tagged commit")
        (xit-test-equal! "HEAD (detached)"
          (hash-ref (git-head-info repo) 'branch)
          "tag checkout leaves detached HEAD"))
      (let* ([commits (git-recent-commits repo)]
             [graph-buffer (format-graph-buffer (git-head-info repo) commits)])
        (xit-test-contains! graph-buffer "release,one"
          "graph preserves commas in tag decorations"))
      (xit-test-assert! (hash-ref (git-branch-create! repo "from-tag" "HEAD")
                         'success)
        "create branch from detached HEAD")
      (xit-test-assert! (not (hash-ref (git-tag-checkout! repo "missing-tag")
                              'success))
        "reject checking out missing tag")
      (xit-test-assert! (not (hash-ref (git-tag-create! repo base-hash "v1")
                              'success))
        "reject duplicate tag name")
      (xit-test-assert! (not (hash-ref (git-tag-create! repo base-hash "   ")
                              'success))
        "reject empty tag name")
      (xit-test-assert! (not (hash-ref (git-tag-create! repo base-hash "bad name")
                              'success))
        "reject invalid tag name")
      (xit-test-assert! (not (hash-ref (git-tag-create! repo
                                        "0000000000000000000000000000000000000000"
                                        "v2")
                              'success))
        "reject tag on missing commit")
      (xit-git-ok! repo (list "remote" "add" "origin" remote))
      (let ([args (git-push-args repo)])
        (xit-test-assert! (member "--tags" args)
          "push action publishes local tags")
        (let ([push (git-remote-exec repo args)])
          (xit-test-assert! (hash-ref push 'ok)
            "push local tags to bare remote")))
      (let ([ls (git-exec repo '("ls-remote" "--tags" "origin" "refs/tags/v1"))])
        (xit-test-assert! (hash-ref ls 'ok)
          "list pushed tag from origin")
        (xit-test-contains! (hash-ref ls 'stdout) "refs/tags/v1"
          "origin has the pushed tag")))
    void))

(define (xit-run-performance-cache-tests root)
  (let* ([repo (xit-new-repo! root "cache repo")]
         [tracked "cache file.txt"]
         [path (path-join repo tracked)])
    (xit-write-text! path "base\n")
    (xit-commit-all! repo "cache base")
    (let* ([snap-one (git-graph-snapshot repo)]
           [reused (git-graph-snapshot repo snap-one #false)]
           [head-commit (car (hash-ref snap-one 'commits))])
      (xit-test-assert! (eq? snap-one reused)
        "graph snapshot reuses cache while refs are unchanged")
      (xit-test-equal! (hash-ref head-commit 'full)
        (hash-ref (hash-try-get (hash-ref snap-one 'index)
                   (hash-ref head-commit 'hash))
          'full)
        "graph snapshot indexes commits by short hash")
      (git-store-graph-snapshot! repo snap-one)
      (xit-test-assert! (eq? snap-one (git-cached-graph-snapshot repo))
        "graph snapshot stores in repository cache")
      (let ([partials '()])
        (let* ([snapshot
                 (git-repo-snapshot repo #false #false
                   (lambda (partial)
                     (set! partials (cons partial partials))))]
               [reuse-partials '()])
          (xit-test-equal! 1 (length partials)
            "graph miss emits one fast partial status snapshot")
          (xit-test-equal! '() (hash-ref (car partials) 'commits)
            "partial snapshot renders before the commit graph loads")
          (xit-test-equal! (hash-ref snapshot 'entries)
            (hash-ref (car partials) 'entries)
            "partial snapshot already carries status entries")
          (xit-test-assert! (hash-ref (car partials) 'graph-loading?)
            "partial snapshot marks the commit graph as loading")
          (git-repo-snapshot repo snap-one #false
            (lambda (partial)
              (set! reuse-partials (cons partial reuse-partials))))
          (xit-test-equal! '() reuse-partials
            "cached graph reuse skips the partial render")))
      (xit-write-text! path "second\n")
      (xit-commit-all! repo "cache second")
      (let ([snap-two (git-graph-snapshot repo snap-one #false)])
        (xit-test-assert! (not (eq? snap-one snap-two))
          "graph snapshot reloads after a new commit")
        (xit-test-equal! "cache second"
          (hash-ref (car (hash-ref snap-two 'commits)) 'subject)
          "refreshed graph includes new commit")
        (xit-test-assert! (not (string=? (hash-ref snap-one 'fingerprint)
                                (hash-ref snap-two 'fingerprint)))
          "refs fingerprint changes with new commit")
        (let* ([snapshot (git-repo-snapshot repo snap-two)]
               [snapshot-head (hash-ref snapshot 'head)]
               [actual-head (git-head-info repo)]
               [entries (hash-ref snapshot 'entries)])
          (xit-test-equal! (hash-ref actual-head 'branch)
            (hash-ref snapshot-head 'branch)
            "repository snapshot status supplies branch name")
          (xit-test-equal! (hash-ref actual-head 'status)
            (hash-ref snapshot-head 'status)
            "repository snapshot status supplies branch state")
          (xit-test-equal! (hash-ref actual-head 'ahead)
            (hash-ref snapshot-head 'ahead)
            "repository snapshot status supplies branch tracking counts")
          (xit-test-equal! (hash-ref entries 'staged)
            (hash-ref (git-status-entries repo) 'staged)
            "repository snapshot carries status entries")
          (xit-test-equal! (hash-ref snapshot 'commits)
            (hash-ref (hash-ref snapshot 'graph) 'commits)
            "repository snapshot exposes cached commits"))
        (xit-test-assert! (hash-ref (git-tag-create! repo (xit-head-hash repo)
                                     "cache-tag")
                           'success)
          "create tag to invalidate snapshot")
        (let* ([tagged (git-graph-snapshot repo snap-two #false)]
               [tagged-commit (car (hash-ref tagged 'commits))])
          (xit-test-assert! (not (eq? snap-two tagged))
            "tag ref change invalidates cached graph snapshot")
          (xit-test-contains! (hash-ref tagged-commit 'decoration)
            "tag: cache-tag"
            "refreshed snapshot includes new tag decoration"))))
    (xit-write-text! path "first change\n")
    (let* ([entries (git-status-entries repo)]
           [head (hash-ref entries 'branch)]
           [commits (hash-ref (git-graph-snapshot repo) 'commits)]
           [cache (box (hash))]
           [expanded (list tracked)]
           [buffer-one (format-status-buffer repo head entries commits #false
                        expanded
                        #false
                        #false
                        cache)])
      (xit-test-contains! buffer-one "+first change"
        "expanded status file includes its diff")
      (xit-write-text! path "second change\n")
      (let ([buffer-two (format-status-buffer repo head entries commits #false
                         expanded
                         #false
                         #false
                         cache)])
        (xit-test-contains! buffer-two "+first change"
          "status diff cache reuses diff for unchanged snapshot")
        (xit-test-not-contains! buffer-two "+second change"
          "cached status render avoids spawning a new diff")))
    (let* ([snapshot (git-repo-snapshot repo)]
           [custom-lines (list "CUSTOM GRAPH LINE")]
           [buffer (format-status-buffer repo (hash-ref snapshot 'head)
                    (hash-ref snapshot 'entries)
                    (hash-ref snapshot 'commits)
                    #false
                    (list)
                    custom-lines
                    (hash-ref snapshot 'merge-info)
                    (box (hash)))])
      (xit-test-contains! buffer "CUSTOM GRAPH LINE"
        "status renderer accepts pre-rendered graph lines")
      (let ([loading-status
              (format-status-buffer repo (hash-ref snapshot 'head)
                (hash-ref snapshot 'entries)
                '()
                #false
                (list)
                '()
                (hash-ref snapshot 'merge-info)
                (box (hash))
                #true)]
            [loading-graph (format-graph-buffer (hash-ref snapshot 'head) '()
                            '()
                            #true)])
        (xit-test-contains! loading-status "Commit Graph (loading...)"
          "partial status render shows a loading commit graph")
        (xit-test-contains! loading-graph "Loading commit graph..."
          "partial graph render shows a loading placeholder")))
    (xit-test-assert! (hash-ref (git-stage-all! repo) 'success)
      "stage change for combined commit preview")
    (xit-test-contains! (git-staged-diff repo) "+second change"
      "commit preview uses staged diff output")
    (let* ([branches (git-branch-list repo)]
           [derived (git-branch-head-info branches)])
      (xit-test-equal! "main" (hash-ref derived 'branch)
        "branch list supplies branch manager head info")
      (xit-test-equal! "local" (hash-ref derived 'status)
        "derived head info carries branch tracking status"))
    void))

(define (xit-run-tracking-cache-tests root)
  (let* ([remote (xit-new-bare-repo! root "tracking origin.git")]
         [repo (xit-new-repo! root "tracking repo")]
         [clone (path-join root "tracking clone")]
         [file (path-join repo "tracked.txt")])
    (xit-write-text! file "base\n")
    (xit-commit-all! repo "tracking base")
    (xit-git-ok! repo (list "remote" "add" "origin" remote))
    (xit-test-assert! (hash-ref (git-push! repo) 'success)
      "push base branch to tracking remote")
    (xit-git-ok! root (list "clone" remote clone))
    (xit-configure-repo! clone)
    (xit-write-text! file "local\n")
    (xit-commit-all! repo "local side")
    (xit-write-text! (path-join clone "tracked.txt") "remote\n")
    (xit-commit-all! clone "remote side")
    (xit-test-assert! (hash-ref (git-push! clone) 'success)
      "push remote side")
    (xit-git-ok! repo '("fetch" "origin"))
    (let* ([branches (git-branch-list repo)]
           [main (car (filter (lambda (branch)
                               (string=? (hash-ref branch 'name) "main"))
                       branches))])
      (xit-test-equal! 1 (hash-ref main 'ahead)
        "branch tracking parses ahead count from diverged upstream")
      (xit-test-equal! 1 (hash-ref main 'behind)
        "branch tracking parses behind count from diverged upstream")
      (xit-test-equal! "diverged" (hash-ref main 'status)
        "branch tracking reports diverged upstream"))
    (xit-git-ok! remote '("update-ref" "-d" "refs/heads/main"))
    (xit-git-ok! repo '("fetch" "--prune" "origin"))
    (let* ([branches (git-branch-list repo)]
           [main (car (filter (lambda (branch)
                               (string=? (hash-ref branch 'name) "main"))
                       branches))])
      (xit-test-equal! "origin/main" (hash-ref main 'upstream)
        "branch tracking retains gone upstream label")
      (xit-test-equal! 0 (hash-ref main 'ahead)
        "gone upstream reports zero ahead")
      (xit-test-equal! 0 (hash-ref main 'behind)
        "gone upstream reports zero behind"))
    void))

(define (xit-run-graph-refresh-tests root)
  (let* ([repo (xit-new-repo! root "graph refresh repo")]
         [path (path-join repo "history.txt")])
    (xit-write-text! path "old\n")
    (xit-commit-all! repo "old graph subject")
    (let* ([previous (git-graph-snapshot repo)]
           [forced (git-graph-snapshot repo previous #true
                     (hash-ref previous 'fingerprint))])
      (xit-test-assert! (not (eq? previous forced))
        "forced refresh rebuilds a graph even with matching refs")
      (xit-test-equal! (hash-ref previous 'lines) (hash-ref forced 'lines)
        "forced refresh preserves graph output for unchanged history")
      (xit-write-text! path "new\n")
      (xit-commit-all! repo "new graph subject")
      (xit-write-text! path "pending\n")
      (let* ([partials '()]
             [snapshot (git-repo-snapshot repo previous #false
                         (lambda (partial)
                           (set! partials (cons partial partials))))])
        (xit-test-equal! 1 (length partials)
          "refresh after a commit emits one intermediate snapshot")
        (let* ([partial (car partials)]
               [head (hash-ref partial 'head)]
               [commits (hash-ref partial 'commits)]
               [lines (hash-ref partial 'graph-lines)]
               [loading? (hash-ref partial 'graph-loading?)]
               [graph (format-graph-buffer head commits lines loading?)]
               [status (format-status-buffer repo head (hash-ref partial 'entries)
                         commits #false '() lines (hash-ref partial 'merge-info)
                         #false loading?)])
          (xit-test-assert! loading? "intermediate snapshot marks loading")
          (xit-test-contains! graph "old graph subject"
            "graph keeps previous history visible while loading")
          (xit-test-not-contains! graph "Loading commit graph..."
            "graph does not replace available commits with a placeholder")
          (xit-test-contains! status "old graph subject"
            "status keeps previous history visible while loading")
          (xit-test-contains! status "Unstaged (1)"
            "intermediate status already reflects new worktree changes")
          (xit-test-not-contains! status "new graph subject"
            "intermediate status still displays the previous graph"))
        (xit-test-equal! "new graph subject"
          (hash-ref (car (hash-ref snapshot 'commits)) 'subject)
          "completed refresh replaces the previous graph")))
    (xit-git-ok! repo '("checkout" "--detach" "HEAD"))
    (let ([branches (git-branch-list repo)])
      (xit-test-equal! 1 (length branches)
        "detaching HEAD leaves the local branch listed")
      (xit-test-equal! #false (git-branch-head-info branches)
        "detached HEAD does not report the listed branch as current"))
    (let* ([shallow-file (path-join repo ".git/shallow")]
           [before (git-graph-snapshot repo)])
      (xit-write-text! shallow-file (string-append (xit-head-hash repo) "\n"))
      (let ([with-shallow (git-graph-snapshot repo before #false)])
        (xit-test-assert! (not (eq? before with-shallow))
          "shallow boundary change invalidates cached graph snapshot"))
      (delete-file! shallow-file))
    (let* ([failed-snap (hash 'fingerprint #false 'commits '() 'lines '() 'index (hash))]
           [fresh-repo (xit-new-repo! root "failed cache repo")])
      (git-store-graph-snapshot! fresh-repo failed-snap)
      (xit-test-equal! #false (git-cached-graph-snapshot fresh-repo)
        "failed graph snapshot is not stored in cache")
      (xit-write-text! (path-join fresh-repo "a.txt") "hello\n")
      (xit-commit-all! fresh-repo "after failure")
      (let ([recovered (git-graph-snapshot fresh-repo failed-snap #false)])
        (xit-test-equal! 1 (length (hash-ref recovered 'commits))
          "graph snapshot retries after a failed snapshot")))
    void))

(define (xit-run-staged-preview-tests root)
  (let* ([repo (xit-new-repo! root "staged preview repo")]
         [tracked "preview [literal].txt"]
         [path (path-join repo tracked)]
         [added (path-join repo "new preview.txt")])
    (xit-write-text! path "initial text\n")
    (xit-commit-all! repo "preview base")
    (xit-write-text! path "index text\n")
    (xit-write-text! added "new staged file\n")
    (xit-git-ok! repo '("add" "--all"))
    (xit-write-text! path "worktree text\n")
    (let* ([preview (git-staged-diff repo)]
           [snapshot (git-repo-snapshot repo)]
           [buffer (format-status-buffer repo (hash-ref snapshot 'head)
                     (hash-ref snapshot 'entries) (hash-ref snapshot 'commits)
                     #false (list tracked) (hash-ref snapshot 'graph-lines)
                     (hash-ref snapshot 'merge-info) (box (hash)))])
      (xit-test-contains! preview "+index text"
        "commit preview includes the staged version of a partially staged file")
      (xit-test-contains! preview "+new staged file"
        "commit preview includes changes from multiple staged files")
      (xit-test-not-contains! preview "worktree text"
        "commit preview excludes changes that were never staged")
      (xit-test-contains! buffer "-initial text\n    +index text"
        "expanded staged entry compares the index with HEAD")
      (xit-test-contains! buffer "-index text\n    +worktree text"
        "expanded unstaged entry has a separate diff for the same path"))
    (xit-git-ok! repo '("reset" "HEAD" "--"))
    (xit-test-equal! "" (git-staged-diff repo)
      "commit preview is empty when only worktree changes remain")
    void))

(define (xit-run-workflow-tests root)
  (xit-run-git-process-safety-tests root)
  (xit-run-status-diff-commit-tests root)
  (xit-run-branch-graph-tests root)
  (xit-run-conflict-tests root)
  (xit-run-remote-tests root)
  (xit-run-reword-tests root)
  (xit-run-tag-tests root)
  (xit-run-merge-abort-tests root)
  (xit-run-performance-cache-tests root)
  (xit-run-tracking-cache-tests root)
  (xit-run-graph-refresh-tests root)
  (xit-run-staged-preview-tests root)
  void)
