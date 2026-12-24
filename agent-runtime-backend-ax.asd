(defsystem "agent-runtime-backend-ax"
  :version "0.1.0"
  :description "AX gRPC backend for agent-runtime-protocol (thin ax.io/v1alpha1 mapping)"
  :author "Nikolai Matiushev"
  :license "MIT"
  :depends-on ("agent-runtime-protocol" "grpc-protocol" "task-protocol")
  :serial t
  :pathname "src"
  :components ((:file "package")
               (:file "backend"))
  :in-order-to ((test-op (test-op "agent-runtime-backend-ax/tests"))))

(defsystem "agent-runtime-backend-ax/tests"
  :depends-on ("agent-runtime-backend-ax" (:version "rove" "0.15.1") (:version "rove-fixtures" "0.1.2"))
  :pathname "tests"
  :serial t
  :components ((:file "package")
               (:file "backend-test")
               (:file "demo-test"))
  :perform (test-op (o c)
             (unless (symbol-call :rove :run c)
               (error "tests failed for ~A" (component-name c)))))
