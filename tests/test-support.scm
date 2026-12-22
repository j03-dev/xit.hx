(require-builtin steel/process)

(require "xit/xit-core.scm")

(provide xit-test-assert!
  xit-test-equal!
  xit-test-contains!
  xit-test-not-contains!
  xit-test-count
  xit-with-temp-dir
  xit-run-process
  xit-git-ok!
  xit-configure-repo!
  xit-new-repo!
  xit-new-bare-repo!
  xit-write-text!
  xit-read-text
  xit-commit-all!
  xit-head-hash)

(define *xit-test-count* 0)

(define (xit-test-count) *xit-test-count*)

(define (xit-test-assert! condition label)
  (set! *xit-test-count* (+ *xit-test-count* 1))
  (unless condition
    (error (string-append "Failed: " label))))

(define (xit-test-equal! expected actual label)
  (xit-test-assert! (equal? expected actual)
    (string-append label " (expected " (to-string expected) ", got "
      (to-string actual)
      ")")))

(define (xit-test-contains! text needle label)
  (xit-test-assert!
    (let ([needle-length (string-length needle)]
          [text-length (string-length text)])
      (let loop ([index 0])
        (cond
          [(> (+ index needle-length) text-length) #false]
          [(string=? (substring text index (+ index needle-length)) needle)
            #true]
          [else (loop (+ index 1))])))
    label))

(define (xit-test-not-contains! text needle label)
  (xit-test-assert!
    (let ([needle-length (string-length needle)]
          [text-length (string-length text)])
      (let loop ([index 0])
        (cond
          [(> (+ index needle-length) text-length) #true]
          [(string=? (substring text index (+ index needle-length)) needle)
            #false]
          [else (loop (+ index 1))])))
    label))

(define (xit-run-process program args)
  (let ([proc (~> (command program args)
               with-stdout-piped
               with-stderr-piped
               spawn-process)])
    (if (Ok? proc)
      (let* ([child (Ok->value proc)]
             [stdout (read-port-to-string (child-stdout child))]
             [stderr (read-port-to-string (child-stderr child))]
             [status (wait child)]
             [code (if (Ok? status) (Ok->value status) #false)])
        (hash 'ok (equal? code 0) 'stdout stdout 'stderr stderr))
      (hash 'ok #false 'stdout "" 'stderr "Failed to start process"))))

(define (xit-strip-newline text)
  (let ([length (string-length text)])
    (if (and (> length 0)
         (char=? (string-ref text (- length 1)) #\newline))
      (substring text 0 (- length 1))
      text)))

(define (xit-prefix? text prefix)
  (and (>= (string-length text) (string-length prefix))
    (string=? (substring text 0 (string-length prefix)) prefix)))

(define (xit-with-temp-dir thunk)
  (let* ([created
           (xit-run-process "mktemp" '("-d" "/tmp/xit.hx-test.XXXXXX"))]
         [root (xit-strip-newline (hash-ref created 'stdout))])
    (unless (and (hash-ref created 'ok)
             (xit-prefix? root "/tmp/xit.hx-test."))
      (error (string-append "Could not create isolated test directory: "
              (hash-ref created 'stderr))))
    (dynamic-wind
      (lambda () void)
      (lambda () (thunk root))
      (lambda ()
        (xit-run-process "rm" (list "-rf" root))
        void))))

(define (xit-git-ok! dir args)
  (let ([result (git-exec dir args)])
    (unless (hash-ref result 'ok)
      (error (string-append "git " (string-join args " ") " failed: "
              (hash-ref result 'stderr))))
    result))

(define (xit-configure-repo! dir)
  (xit-git-ok! dir '("config" "user.name" "xit regression tests"))
  (xit-git-ok! dir '("config" "user.email" "xit-tests@example.invalid"))
  (xit-git-ok! dir '("config" "commit.gpgsign" "false"))
  void)

(define (xit-new-repo! root name)
  (xit-git-ok! root (list "init" "-b" "main" name))
  (let ([dir (path-join root name)])
    (xit-configure-repo! dir)
    dir))

(define (xit-new-bare-repo! root name)
  (xit-git-ok! root (list "init" "--bare" "-b" "main" name))
  (path-join root name))

(define (xit-write-text! path text)
  (when (path-exists? path)
    (delete-file! path))
  (call-with-output-file path
    (lambda (out) (display text out)))
  void)

(define (xit-read-text path)
  (call-with-input-file path read-port-to-string))

(define (xit-commit-all! dir message)
  (xit-git-ok! dir '("add" "-A"))
  (let ([result (git-commit! dir message)])
    (unless (hash-ref result 'success)
      (error (string-append "Commit failed: " (hash-ref result 'message))))
    result))

(define (xit-head-hash dir)
  (let ([result (git-exec dir '("rev-parse" "--verify" "HEAD"))])
    (and (hash-ref result 'ok) (xit-strip-newline (hash-ref result 'stdout)))))
