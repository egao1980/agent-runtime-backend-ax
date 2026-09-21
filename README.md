# agent-runtime-backend-ax

Fleet [agent-runtime-protocol](https://github.com/egao1980/agent-runtime-protocol) backend. Thin `ax.io/v1alpha1` mapping over [`grpc-protocol`](https://github.com/egao1980/grpc-protocol).

RPCs: `UpdateTask` `GetTask` `WatchTask` `SuspendTask` `ResumeTask` `DeleteTask` on `/ax.io.v1alpha1.AX`. AX/Substrate own placement and snapshots. We own manifests, secret refs, and the journal. No Redis, `ax-controller`, or `ateapi`/`atelet`.

AX is v1alpha1 and will break. Tests inject `call-fn` — no cluster required.

```lisp
(asdf:load-system "agent-runtime-backend-ax")

(agent-runtime-backend-ax:make-ax-runtime-backend
 :target "127.0.0.1:8494"
 :call-fn (lambda (method request)
            (declare (ignore method request))
            '(:phase :running :conditions ((:type :ready :status t)))))
```

```bash
sbcl --load examples/contract.lisp
```

## License

MIT
