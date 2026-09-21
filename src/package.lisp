(defpackage #:agent-runtime-backend-ax
  (:use #:cl)
  (:local-nicknames (#:rt #:agent-runtime-protocol)
                    (#:grpc #:grpc-protocol)
                    (#:task #:task-protocol))
  (:export #:+ax-service+
           #:+update-task+
           #:+get-task+
           #:+watch-task+
           #:+suspend-task+
           #:+resume-task+
           #:+delete-task+
           #:+default-atespace+
           #:ax-runtime-backend
           #:ax-runtime-backend-p
           #:make-ax-runtime-backend
           #:use-ax-runtime-backend
           #:ax-runtime-target
           #:ax-runtime-atespace
           #:encode-ax-task
           #:encode-ax-name-request
           #:decode-ax-status
           #:secret-ref-plist))

(in-package #:agent-runtime-backend-ax)
