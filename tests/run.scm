(require "tests/test-support.scm")
(require "xit/xit/import-smoke.scm")
(require "tests/test-core.scm")
(require "tests/test-workflows.scm")
(require "tests/test-ui-contracts.scm")
(require "tests/test-state-writer.scm")
(require "tests/test-state-forward.scm")

(xit-test-assert! (xit-import-smoke)
  "nested module resolves the cog-level Git core")

(xit-test-set-shared-state! 'updated)
(xit-test-equal! 'updated (unbox xit-test-shared-state)
  "required modules share mutable exported state")

(xit-with-temp-dir
  (lambda (root)
    (xit-run-core-tests)
    (xit-run-workflow-tests root)
    (xit-run-ui-contract-tests)))

(display (string-append "xit regression tests passed: "
          (number->string (xit-test-count)) " assertions\n"))