(require "tests/test-support.scm")

(provide xit-run-ui-contract-tests)

(define (xit-run-ui-contract-tests)
  (let ([plugin (xit-read-text "xit.scm")]
        [commit (xit-read-text "xit/commit.scm")]
        [state (xit-read-text "xit/state.scm")]
        [readme (xit-read-text "README.md")]
        [graph (xit-read-text "xit/graph.scm")])
    (xit-test-not-contains! state "get-language-config"
      "language selection does not use an unavailable Helix identifier")
    (xit-test-contains! state "(require \"helix/components.scm\")"
      "state module imports Helix component event APIs")
    (xit-test-contains! state "(key-event-modifier event)"
      "key event modifier uses the component event API")
    (xit-test-contains! state "key-modifier-shift"
      "shift modifier uses the component event API")
    (xit-test-contains! state "key-modifier-ctrl"
      "control modifier uses the component event API")
    (for-each
      (lambda (import)
        (xit-test-contains! (xit-read-text (car import))
          (string-append "(require \"" (cadr import) "\")")
          (string-append (car import) " resolves module " (cadr import))))
      '(("xit/status.scm" "xit/xit/state.scm")
        ("xit/diff.scm" "xit/xit/state.scm")
        ("xit/diff.scm" "xit/xit/status.scm")
        ("xit/commit.scm" "xit/xit/state.scm")
        ("xit/commit.scm" "xit/xit/status.scm")
        ("xit/conflict.scm" "xit/xit/state.scm")
        ("xit/conflict.scm" "xit/xit/status.scm")
        ("xit/conflict.scm" "xit/xit/diff.scm")
        ("xit/branches.scm" "xit/xit/state.scm")
        ("xit/branches.scm" "xit/xit/status.scm")
        ("xit/branches.scm" "xit/xit/diff.scm")
        ("xit/graph.scm" "xit/xit/state.scm")
        ("xit/graph.scm" "xit/xit/status.scm")
        ("xit/graph.scm" "xit/xit/commit.scm")
        ("xit/graph.scm" "xit/xit/branches.scm")))
    (for-each
      (lambda (module)
        (xit-test-contains! (xit-read-text module)
          "(require \"xit/xit-core.scm\")"
          (string-append module " imports the cog-level Git core")))
      '("xit/status.scm"
        "xit/diff.scm"
        "xit/commit.scm"
        "xit/conflict.scm"
        "xit/branches.scm"
        "xit/graph.scm"))
    (let ([actions
            '(("stage" "git-stage")
              ("unstage" "git-unstage")
              ("discard" "git-discard")
              ("activate-target" "git-activate-target")
              ("fold-toggle" "git-fold-toggle")
              ("open" "git-open")
              ("resolve-ours" "git-resolve-ours")
              ("resolve-theirs-or-tag" "git-resolve-theirs-or-tag")
              ("merge-continue" "git-merge-continue")
              ("merge-abort" "git-merge-abort")
              ("commit" "git-commit")
              ("commit-amend" "git-commit-amend")
              ("graph-reword" "git-graph-reword")
              ("graph-tag" "git-graph-tag")
              ("stage-all" "git-stage-all")
              ("unstage-all" "git-unstage-all")
              ("push" "git-push")
              ("pull" "git-pull")
              ("branches" "git-branches")
              ("refresh" "git-refresh")
              ("close" "git-close")
              ("help" "git-help")
              ("branches-checkout" "git-branches-checkout")
              ("branches-diff" "git-branches-diff")
              ("branches-create" "git-branches-create")
              ("branches-delete" "git-branches-delete")
              ("branches-rename" "git-branches-rename")
              ("branches-merge" "git-branches-merge")
              ("branches-refresh" "git-branches-refresh")
              ("branches-close" "git-branches-close")
              ("branches-help" "git-branches-help")
              ("graph-refresh" "git-graph-refresh")
              ("graph-close" "git-graph-close")
              ("commit-abort" "git-commit-abort")
              ("diff-toggle-split" "git-diff-toggle-split")
              ("conflict-next" "git-conflict-next")
              ("conflict-prev" "git-conflict-prev")
              ("conflict-ours" "git-conflict-ours")
              ("conflict-theirs" "git-conflict-theirs")
              ("conflict-both" "git-conflict-both")
              ("conflict-save" "git-conflict-save"))])
      (for-each
        (lambda (action)
          (xit-test-contains! plugin
            (string-append "(cons \"" (car action) "\" " (cadr action) ")")
            (string-append "dispatch action " (car action)))
          (xit-test-contains! state
            (string-append ":xit-ui-action " (car action))
            (string-append "keymap route " (car action))))
        actions))
    (xit-test-contains! plugin
      "(provide Git git git-diff git-diff-selection xit-ui-action)"
      "facade exposes only the public command routes")
    (xit-test-contains! plugin "(define (Git . args)"
      "Git command accepts documented subcommand arguments")
    (xit-test-contains! plugin "(define (xit-ui-action action-id)"
      "facade provides a single UI action dispatcher")
    (xit-test-contains! plugin "(string=? subcmd \"diff\")"
      "Git diff subcommand dispatch")
    (xit-test-contains! plugin "(string=? subcmd \"branches\")"
      "Git branches subcommand dispatch")
    (xit-test-contains! plugin "(string=? subcmd \"graph\")"
      "Git graph subcommand dispatch")
    (xit-test-contains! plugin "git-diff-selection"
      "selection diff command remains provided")
    (xit-test-contains! state ":xit-ui-action stage"
      "status keymap dispatches stage action")
    (xit-test-contains! state ":xit-ui-action conflict-next"
      "diff keymap dispatches conflict navigation")
    (xit-test-contains! state ":xit-ui-action branches-checkout"
      "branch keymap dispatches checkout action")
    (xit-test-contains! state ":xit-ui-action graph-reword"
      "graph keymap dispatches reword action")
    (xit-test-contains! state "\"T\" \":xit-ui-action graph-tag\""
      "graph keymap dispatches tag action")
    (xit-test-contains! readme "lightweight tag"
      "README documents tag creation")
    (xit-test-contains! readme "`--tags`"
      "README documents tag pushing with P")
    (xit-test-not-contains! graph "xit-remote!"
      "tag creation leaves pushing to the P action")
    (xit-test-contains! state ":xit-ui-action commit-abort"
      "commit keymap dispatches abort action")
    (xit-test-contains! commit "(register-hook 'document-saved"
      "document save hook remains registered")
    (xit-test-contains! plugin "(register-hook 'terminal-focus-gained"
      "focus refresh hook remains registered")
    (xit-test-contains! readme ":Git diff"
      "README documents Git diff command")
    (xit-test-contains! readme ":Git branches"
      "README documents branch manager command")
    (xit-test-contains! readme ":Git graph"
      "README documents graph command")
    (xit-test-contains! readme ":git-diff-selection"
      "README documents selection diff command")
    (xit-test-contains! readme ":xit-ui-action"
      "README documents the internal dispatch boundary")
    void))
