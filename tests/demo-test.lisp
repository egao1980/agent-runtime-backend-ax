(in-package #:agent-runtime-backend-ax/tests)

(eval-when (:compile-toplevel :load-toplevel :execute)
  (load (asdf:system-relative-pathname "agent-runtime-backend-ax"
                                       "examples/contract.lisp")))

(deftest contract-demo-runs
  (let ((status (agent-runtime-backend-ax/demo:run (make-broadcast-stream))))
    (ok (agent-runtime-protocol:runtime-status-p status))
    (ok (eq :running (agent-runtime-protocol:runtime-status-phase status)))))
