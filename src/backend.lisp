(in-package #:agent-runtime-backend-ax)

;;; Thin ax.io/v1alpha1 mapping over grpc-protocol.
;;; AX owns placement/snapshots. We own manifests, secret refs, and the journal.
;;; No Redis, ax-controller, or Agent Substrate ateapi/atelet.
;;; Tests inject CALL-FN — no cluster required.

(defparameter +ax-service+ "/ax.io.v1alpha1.AX")
(defparameter +update-task+ "/ax.io.v1alpha1.AX/UpdateTask")
(defparameter +get-task+ "/ax.io.v1alpha1.AX/GetTask")
(defparameter +watch-task+ "/ax.io.v1alpha1.AX/WatchTask")
(defparameter +suspend-task+ "/ax.io.v1alpha1.AX/SuspendTask")
(defparameter +resume-task+ "/ax.io.v1alpha1.AX/ResumeTask")
(defparameter +delete-task+ "/ax.io.v1alpha1.AX/DeleteTask")
(defparameter +default-atespace+ "default")

(defclass ax-runtime-backend (rt:runtime-backend)
  ((target :initarg :target :accessor ax-runtime-target :initform "127.0.0.1:8494")
   (atespace :initarg :atespace :accessor ax-runtime-atespace
             :initform +default-atespace+)
   (channel :initarg :channel :accessor ax-runtime-channel :initform nil)
   (call-fn :initarg :call-fn :accessor ax-runtime-call-fn :initform nil)
   (journal :initarg :journal :accessor ax-runtime-journal :initform nil)
   (tasks :initform (make-hash-table :test 'equal)
          :reader ax-runtime-tasks)))

(defun ax-runtime-backend-p (object)
  (typep object 'ax-runtime-backend))

(defun make-ax-runtime-backend (&key target atespace channel call-fn journal)
  (make-instance 'ax-runtime-backend
                 :target (or target "127.0.0.1:8494")
                 :atespace (or atespace +default-atespace+)
                 :channel channel
                 :call-fn call-fn
                 :journal journal))

(defun use-ax-runtime-backend (&rest args &key &allow-other-keys)
  (setf rt:*runtime-backend* (apply #'make-ax-runtime-backend args)))

(defun secret-ref-plist (ref)
  (list :name (rt:secret-ref-name ref)
        :key (rt:secret-ref-key ref)
        :inject (rt:secret-ref-inject ref)))

(defun %require-name (spec)
  (let ((name (rt:runtime-task-spec-name spec)))
    (unless (and name (plusp (length name)))
      (error 'rt:runtime-error :message "runtime-task-spec needs :name"))
    name))

(defun encode-ax-task (spec &key (atespace +default-atespace+) suspend)
  "ax.io/v1alpha1 Task plist. Secrets are refs only."
  (let ((spec (rt:coerce-runtime-task-spec spec)))
    (list :api-version "ax.io/v1alpha1"
          :kind "Task"
          :metadata (list :name (%require-name spec)
                          :atespace atespace)
          :spec (list :image (rt:runtime-task-spec-image spec)
                      :command (rt:runtime-task-spec-command spec)
                      :workspaces
                      (mapcar (lambda (ws)
                                (list :name (rt:runtime-workspace-spec-name ws)
                                      :path (rt:runtime-workspace-spec-path ws)
                                      :git (rt:runtime-workspace-spec-git ws)
                                      :goal (rt:runtime-workspace-spec-goal ws)))
                              (rt:runtime-task-spec-workspaces spec))
                      :network (let ((n (rt:runtime-task-spec-network spec)))
                                 (cond
                                   ((rt:runtime-network-policy-p n)
                                    (list :egress
                                          (mapcar (lambda (r)
                                                    (list :host (rt:runtime-egress-rule-host r)
                                                          :port (rt:runtime-egress-rule-port r)))
                                                  (rt:runtime-network-policy-egress n))))
                                   (t n)))
                      :secrets (mapcar #'secret-ref-plist
                                       (rt:runtime-task-spec-secrets spec))
                      :debug (rt:runtime-task-spec-debug spec)
                      :suspend suspend))))

(defun encode-ax-name-request (id &key (atespace +default-atespace+))
  (list :atespace atespace :name id))

(defun %phase-of (wire)
  (let ((p (or (and (symbolp wire) wire)
               (and (stringp wire)
                    (intern (string-upcase wire) :keyword))
               wire)))
    (cond
      ((member p '(:pending :running :suspended :failed :terminating)) p)
      ((member p '(:deleting :terminating)) :terminating)
      (t :pending))))

(defun decode-ax-status (response)
  "Map an AX Task (or GetTask response) to RUNTIME-STATUS."
  (let* ((task (or (getf response :task) response))
         (status (or (getf task :status) response))
         (phase (%phase-of (or (getf status :phase)
                               (getf response :phase)
                               :running)))
         (conditions (mapcar (lambda (c)
                               (rt:make-runtime-condition
                                :type (let ((ty (or (getf c :type) (getf c :kind))))
                                        (cond
                                          ((member ty '(:workspace-ready :workspaceready
                                                        "WorkspaceReady")
                                                   :test #'equal)
                                           :workspace-ready)
                                          ((member ty '(:gateway-ready :gatewayready
                                                        "GatewayReady")
                                                   :test #'equal)
                                           :gateway-ready)
                                          (t :ready)))
                                :status (let ((s (getf c :status)))
                                          (if (stringp s)
                                              (not (member s '("False" "false") :test #'string=))
                                              s))
                                :reason (let ((r (getf c :reason)))
                                          (when r
                                            (if (keywordp r)
                                                r
                                                (intern (substitute #\- #\_
                                                                    (string-upcase (string r)))
                                                        :keyword))))))
                             (or (getf status :conditions)
                                 (getf response :conditions)
                                 nil)))
         (ready (or (find :ready conditions :key #'rt:runtime-condition-type)
                    (rt:make-runtime-condition
                     :type :ready
                     :status (eq phase :running)
                     :reason (when (eq phase :suspended) :task-suspended)))))
    (unless (find :ready conditions :key #'rt:runtime-condition-type)
      (push ready conditions))
    (rt:make-runtime-status
     :phase phase
     :conditions conditions
     :snapshot-ref (or (getf status :snapshot) (getf response :snapshot))
     :worker-id (or (getf status :worker) (getf response :worker) "ax"))))

(defun %call (backend method request)
  (let ((fn (ax-runtime-call-fn backend)))
    (if fn
        (funcall fn method request)
        (let ((channel (or (ax-runtime-channel backend)
                           (grpc:grpc-connect (ax-runtime-target backend)))))
          (setf (ax-runtime-channel backend) channel)
          (grpc:grpc-call channel method request)))))

(defun %journal (backend id from to &key secret-refs snapshot-ref)
  (let ((journal (ax-runtime-journal backend)))
    (when journal
      (task:journal-runtime-transition
       journal
       :task-id id
       :runtime-id id
       :from-phase from
       :to-phase to
       :snapshot-ref snapshot-ref
       :worker-id "ax"
       :secret-refs secret-refs))))

(defun %remember (backend id spec status)
  (setf (gethash id (ax-runtime-tasks backend)) (cons spec status))
  status)

(defun %known (backend id)
  (or (gethash id (ax-runtime-tasks backend))
      (error 'rt:runtime-not-found
             :id id
             :message (format nil "unknown task ~s" id))))

(defmethod rt:apply-task ((backend ax-runtime-backend) spec)
  (let* ((spec (rt:coerce-runtime-task-spec spec))
         (id (%require-name spec))
         (request (list :task (encode-ax-task spec
                                              :atespace (ax-runtime-atespace backend))))
         (response (%call backend +update-task+ request))
         (status (decode-ax-status (or response
                                       (list :phase :running
                                             :conditions '((:type :ready :status t)))))))
    (%journal backend id :pending (rt:runtime-status-phase status)
              :secret-refs (mapcar #'secret-ref-plist
                                   (rt:runtime-task-spec-secrets spec))
              :snapshot-ref (rt:runtime-status-snapshot-ref status))
    (%remember backend id spec status)))

(defmethod rt:describe-task ((backend ax-runtime-backend) id)
  (%known backend id)
  (let ((response (%call backend +get-task+
                         (encode-ax-name-request
                          id :atespace (ax-runtime-atespace backend)))))
    (let ((status (decode-ax-status (or response (cdr (%known backend id))))))
      (setf (cdr (gethash id (ax-runtime-tasks backend))) status)
      status)))

(defmethod rt:watch-task ((backend ax-runtime-backend) id)
  (let ((response (%call backend +watch-task+
                         (encode-ax-name-request
                          id :atespace (ax-runtime-atespace backend)))))
    (decode-ax-status (or response (rt:describe-task backend id)))))

(defmethod rt:suspend-task ((backend ax-runtime-backend) id)
  (let ((pair (%known backend id)))
    (let* ((response (%call backend +suspend-task+
                            (encode-ax-name-request
                             id :atespace (ax-runtime-atespace backend))))
           (status (decode-ax-status
                    (or response
                        (list :phase :suspended
                              :conditions '((:type :ready :status nil
                                             :reason :task-suspended)))))))
      (%journal backend id (rt:runtime-status-phase (cdr pair))
                (rt:runtime-status-phase status)
                :secret-refs (mapcar #'secret-ref-plist
                                     (rt:runtime-task-spec-secrets (car pair)))
                :snapshot-ref (rt:runtime-status-snapshot-ref status))
      (%remember backend id (car pair) status))))

(defmethod rt:resume-task ((backend ax-runtime-backend) id)
  (let ((pair (%known backend id)))
    (let* ((response (%call backend +resume-task+
                            (encode-ax-name-request
                             id :atespace (ax-runtime-atespace backend))))
           (status (decode-ax-status
                    (or response
                        (list :phase :running
                              :conditions '((:type :ready :status t)))))))
      (%journal backend id :suspended (rt:runtime-status-phase status)
                :snapshot-ref (rt:runtime-status-snapshot-ref status))
      (%remember backend id (car pair) status))))

(defmethod rt:delete-task ((backend ax-runtime-backend) id)
  (let ((pair (%known backend id)))
    (%call backend +delete-task+
           (encode-ax-name-request id :atespace (ax-runtime-atespace backend)))
    (let ((status (rt:make-runtime-status
                   :phase :terminating
                   :conditions (rt:runtime-status-conditions (cdr pair))
                   :worker-id "ax")))
      (%journal backend id (rt:runtime-status-phase (cdr pair)) :terminating)
      (remhash id (ax-runtime-tasks backend))
      status)))

(defmethod rt:exec-in-task ((backend ax-runtime-backend) id argv)
  (declare (ignore argv))
  (let ((pair (%known backend id)))
    (unless (rt:runtime-task-spec-debug (car pair))
      (error 'rt:runtime-denied
             :id id :policy :debug
             :message "exec-in-task requires :debug t"))
    (error 'rt:runtime-error
           :id id
           :message "AX exec is cluster-side (ax ssh); not implemented here")))
