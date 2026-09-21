(in-package #:agent-runtime-backend-ax/tests)

(defun %handler (box)
  (lambda (method request)
    (push (list method request) (car box))
    (cond
      ((equal method agent-runtime-backend-ax:+update-task+)
       '(:phase :running
         :worker "ax-1"
         :conditions ((:type :ready :status t))))
      ((equal method agent-runtime-backend-ax:+get-task+)
       '(:phase :running :conditions ((:type :ready :status t))))
      ((equal method agent-runtime-backend-ax:+suspend-task+)
       '(:phase :suspended
         :snapshot "snap-1"
         :conditions ((:type :ready :status nil :reason :task-suspended))))
      ((equal method agent-runtime-backend-ax:+resume-task+)
       '(:phase :running :conditions ((:type :ready :status t))))
      ((equal method agent-runtime-backend-ax:+delete-task+)
       '(:phase :terminating))
      ((equal method agent-runtime-backend-ax:+watch-task+)
       '(:phase :running :conditions ((:type :ready :status t))))
      (t (error "unexpected method ~s" method)))))

(defun %spec (&key (name "demo") secrets)
  (agent-runtime-protocol:make-runtime-task-spec
   :name name
   :image "alpine"
   :workspaces (list (agent-runtime-protocol:make-runtime-workspace-spec
                      :name "ws"
                      :git '((:repo "https://example.com/foo.git"
                              :branch "main" :name "foo"))))
   :network (agent-runtime-protocol:make-runtime-network-policy
             :egress '(("example.com" 443)))
   :secrets secrets))

(deftest apply-update-task-contract
  (let* ((box (list nil))
         (backend (agent-runtime-backend-ax:make-ax-runtime-backend
                   :call-fn (%handler box)))
         (status (agent-runtime-protocol:apply-task backend (%spec))))
    (ok (eq :running (agent-runtime-protocol:runtime-status-phase status)))
    (ok (equal "ax-1" (agent-runtime-protocol:runtime-status-worker-id status)))
    (let* ((call (first (car box)))
           (method (first call))
           (task (getf (second call) :task)))
      (ok (equal agent-runtime-backend-ax:+update-task+ method))
      (ok (equal "Task" (getf task :kind)))
      (ok (equal "ax.io/v1alpha1" (getf task :api-version))))))

(deftest suspend-resume-delete
  (let* ((box (list nil))
         (backend (agent-runtime-backend-ax:make-ax-runtime-backend
                   :call-fn (%handler box))))
    (agent-runtime-protocol:apply-task backend (%spec :name "life"))
    (let ((suspended (agent-runtime-protocol:suspend-task backend "life")))
      (ok (eq :suspended (agent-runtime-protocol:runtime-status-phase suspended)))
      (ok (eq :task-suspended
              (agent-runtime-protocol:runtime-condition-reason
               (agent-runtime-protocol:find-runtime-condition suspended :ready)))))
    (ok (eq :running
            (agent-runtime-protocol:runtime-status-phase
             (agent-runtime-protocol:resume-task backend "life"))))
    (ok (eq :terminating
            (agent-runtime-protocol:runtime-status-phase
             (agent-runtime-protocol:delete-task backend "life"))))
    (ok (signals (agent-runtime-protocol:describe-task backend "life")
                 'agent-runtime-protocol:runtime-not-found))
    (let ((methods (mapcar #'first (reverse (car box)))))
      (ok (equal agent-runtime-backend-ax:+update-task+ (first methods)))
      (ok (equal agent-runtime-backend-ax:+suspend-task+ (second methods)))
      (ok (equal agent-runtime-backend-ax:+resume-task+ (third methods)))
      (ok (equal agent-runtime-backend-ax:+delete-task+ (fourth methods))))))

(deftest secrets-are-refs-only
  (let* ((box (list nil))
         (journal (task-protocol:make-in-memory-journal))
         (ref (agent-runtime-protocol:make-secret-ref
               :name "vault" :key "token" :inject :env))
         (backend (agent-runtime-backend-ax:make-ax-runtime-backend
                   :call-fn (%handler box)
                   :journal journal)))
    (agent-runtime-protocol:apply-task
     backend (%spec :name "sec" :secrets (list ref)))
    (let* ((request (second (first (car box))))
           (printed (prin1-to-string request))
           (ev (find-if #'task-protocol:runtime-transition-p
                        (task-protocol:journal-events journal "sec"))))
      (ok (search "vault" printed))
      (ng (search "s3cret" printed))
      (ok (task-protocol:runtime-transition-p ev))
      (ng (search "s3cret"
                  (prin1-to-string (task-protocol:event-plist ev))
                  :test #'char-equal)))))

(deftest encode-task-has-no-material-slot
  (let* ((ref (agent-runtime-protocol:make-secret-ref
               :name "vault" :key "token"))
         (wire (agent-runtime-backend-ax:encode-ax-task
                (%spec :secrets (list ref)))))
    (ok (equal "Task" (getf wire :kind)))
    (ok (equal "vault" (getf (first (getf (getf wire :spec) :secrets)) :name)))
    (ok (null (getf (first (getf (getf wire :spec) :secrets)) :material)))))
