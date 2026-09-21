;;;; Offline AX contract demo — call-fn mock, no cluster.
;;;;   sbcl --load examples/contract.lisp

(eval-when (:compile-toplevel :load-toplevel :execute)
  (unless (find-package :agent-runtime-backend-ax)
    (require :asdf)
    (asdf:load-system "agent-runtime-backend-ax")))

(defpackage #:agent-runtime-backend-ax/demo
  (:use #:cl)
  (:local-nicknames (#:rt #:agent-runtime-protocol)
                    (#:ax #:agent-runtime-backend-ax))
  (:export #:run))

(in-package #:agent-runtime-backend-ax/demo)

(defun run (&optional (stream *standard-output*))
  (let* ((backend (ax:make-ax-runtime-backend
                   :call-fn (lambda (method request)
                              (declare (ignore request))
                              (cond
                                ((equal method ax:+update-task+)
                                 '(:phase :running :conditions ((:type :ready :status t))))
                                ((equal method ax:+suspend-task+)
                                 '(:phase :suspended
                                   :conditions ((:type :ready :status nil
                                                 :reason :task-suspended))))
                                ((equal method ax:+resume-task+)
                                 '(:phase :running :conditions ((:type :ready :status t))))
                                ((equal method ax:+delete-task+)
                                 '(:phase :terminating))
                                (t '(:phase :running))))))
         (spec (rt:make-runtime-task-spec
                :name "demo"
                :image "alpine"
                :workspaces (list (rt:make-runtime-workspace-spec :name "ws")))))
    (assert (eq :running (rt:runtime-status-phase (rt:apply-task backend spec))))
    (assert (eq :suspended (rt:runtime-status-phase (rt:suspend-task backend "demo"))))
    (let ((resumed (rt:resume-task backend "demo")))
      (format stream "~&; ax apply=:running suspend=:suspended resume=~s~%"
              (rt:runtime-status-phase resumed))
      (assert (eq :running (rt:runtime-status-phase resumed)))
      (rt:delete-task backend "demo")
      resumed)))

#+sbcl
(when (and *load-truename*
           (equal (pathname-name *load-truename*) "contract")
           (find "examples/contract.lisp" sb-ext:*posix-argv* :test #'search))
  (run)
  (uiop:quit 0))
