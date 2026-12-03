(require "tests/test-state.scm")

(provide xit-test-set-shared-state!)

(define (xit-test-set-shared-state! value)
  (set-box! xit-test-shared-state value))