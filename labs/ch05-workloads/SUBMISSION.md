# Lab 5 — Deploy, roll out and roll back

Cluster: kind `k8s-course` (1 control plane + 2 workers, Kubernetes v1.37.0), namespace `vote-app`.
Run on 2026-12-11. All output below is real.

| File | What it is |
|---|---|
| `vote-deployment.yaml` | vote, 3 replicas, RollingUpdate maxSurge 1 / maxUnavailable 0 |
| `result-deployment.yaml` | result, 1 replica |
| `worker-deployment.yaml` | worker, 1 replica |
| `redis-deployment.yaml` | redis:7-alpine, 1 replica |
| `db-deployment.yaml` | postgres:15-alpine, emptyDir data, strategy Recreate |
| `heartbeat-cronjob.yaml` | CronJob every 2 minutes |
| `node-hello-daemonset.yaml` | stretch 6 DaemonSet |
| `stretch/probe-pod.yaml`, `stretch/measure-rollout.sh` | stretch 5 downtime measurement |

Every object carries `app: <name>` and `app.kubernetes.io/part-of: voting-app`.

## 1. Five Deployments

The bare Pods from Lab 4 (`vote`, `worker`, `podinfo`) were deleted first.

```
$ kubectl get deploy -n vote-app
NAME     READY   UP-TO-DATE   AVAILABLE   AGE
db       1/1     1            1           42s
redis    1/1     1            1           42s
result   1/1     1            1           43s
vote     3/3     3            3           43s
worker   1/1     1            1           43s

$ kubectl get deploy,rs,pods -n vote-app -l app=vote
NAME                   READY   UP-TO-DATE   AVAILABLE   AGE
deployment.apps/vote   3/3     3            3           43s

NAME                             DESIRED   CURRENT   READY   AGE
replicaset.apps/vote-cff85b879   3         3         3       43s

NAME                       READY   STATUS    RESTARTS   AGE
pod/vote-cff85b879-54bl7   1/1     Running   0          43s
pod/vote-cff85b879-fn6wd   1/1     Running   0          43s
pod/vote-cff85b879-tkh9v   1/1     Running   0          43s

$ kubectl logs deploy/worker --tail=2      # expected until Chapter 6 adds the db Service
Waiting for db
Waiting for db
```

## 2. Self-healing

Deleted two vote Pods at once (18:09:22 IST) while `kubectl get pods -l app=vote -w --output-watch-events` ran:

```
EVENT      NAME                   READY   STATUS              RESTARTS   AGE
MODIFIED   vote-cff85b879-54bl7   1/1     Terminating         0          49s
MODIFIED   vote-cff85b879-fn6wd   1/1     Terminating         0          50s
ADDED      vote-cff85b879-jptsk   0/1     Pending             0          0s
ADDED      vote-cff85b879-mmnph   0/1     Pending             0          0s
MODIFIED   vote-cff85b879-jptsk   0/1     ContainerCreating   0          1s
MODIFIED   vote-cff85b879-mmnph   0/1     ContainerCreating   0          1s
MODIFIED   vote-cff85b879-jptsk   1/1     Running             0          1s
MODIFIED   vote-cff85b879-mmnph   1/1     Running             0          1s
DELETED    vote-cff85b879-54bl7   0/1     Completed           0          51s
DELETED    vote-cff85b879-fn6wd   0/1     Completed           0          52s
```

The ReplicaSet saw 1 of 3 Pods (Terminating Pods do not count) and created two replacements at once. They were Running about one second later, before the old ones were even gone.

## 3. Roll out vote:after, then roll back

The image was changed in `vote-deployment.yaml` (not with `kubectl set image`), then applied.

ReplicaSets **before** the rollout:
```
NAME             DESIRED   CURRENT   READY   AGE   CONTAINERS   IMAGES
vote-cff85b879   3         3         3       69s   vote         dockersamples/examplevotingapp_vote:before
```

```
$ kubectl apply -f labs/ch05-workloads/vote-deployment.yaml
$ kubectl annotate deploy/vote kubernetes.io/change-cause="vote: before -> after" --overwrite
$ kubectl rollout status deploy/vote
Waiting for deployment "vote" rollout to finish: 1 out of 3 new replicas have been updated...
Waiting for deployment "vote" rollout to finish: 2 out of 3 new replicas have been updated...
Waiting for deployment "vote" rollout to finish: 1 old replicas are pending termination...
deployment "vote" successfully rolled out
```

ReplicaSets **after** the rollout (old RS kept at 0 for undo):
```
NAME              DESIRED   CURRENT   READY   AGE   CONTAINERS   IMAGES
vote-54dd7f668d   3         3         3       6s    vote         dockersamples/examplevotingapp_vote:after
vote-cff85b879    0         0         0       76s   vote         dockersamples/examplevotingapp_vote:before

$ kubectl rollout history deploy/vote
REVISION  CHANGE-CAUSE
1         vote: initial release (before)
2         vote: before -> after
```

Undo:
```
$ kubectl rollout undo deploy/vote
Warning: resource deployments/vote was previously managed with 'kubectl apply'. Rolling back will not update
the kubectl.kubernetes.io/last-applied-configuration annotation ...
deployment.apps/vote rolled back
```

ReplicaSets **after the undo** (the old RS is scaled back up; no new RS is made):
```
NAME              DESIRED   CURRENT   READY   AGE   CONTAINERS   IMAGES
vote-54dd7f668d   0         0         0       18s   vote         dockersamples/examplevotingapp_vote:after
vote-cff85b879    3         3         3       88s   vote         dockersamples/examplevotingapp_vote:before

$ kubectl rollout history deploy/vote
REVISION  CHANGE-CAUSE
2         vote: before -> after
3         vote: initial release (before)
```

Revision 1 became revision 3: an undo re-uses the old ReplicaSet and gives it a new number.

After the undo the cluster ran `:before` but the file said `:after` (`kubectl diff` showed the image line). The file was set back to `:before` so Git matches the cluster; `kubectl diff` is then empty and a re-apply starts no rollout.

## 4. Heartbeat CronJob

```
$ kubectl get jobs
NAME                 STATUS     COMPLETIONS   DURATION   AGE
heartbeat-29949880   Complete   1/1           4s         5m22s
heartbeat-29949882   Complete   1/1           3s         3m22s
heartbeat-29949884   Complete   1/1           3s         82s

$ kubectl logs job/heartbeat-29949882
Fri Dec 11 12:42:00 UTC 2026
voting-app heartbeat
```

The number in a Job name is the scheduled time in minutes since the Unix epoch, so the names go up by 2.

## 5. Stretch: downtime during a rollout

Method: a busybox Pod (`stretch/probe-pod.yaml`) sends one `wget -T 1` to each vote Pod IP every 0.2 s. `stretch/measure-rollout.sh` sets the strategy with `kubectl patch`, refreshes the probe's target list every second with the IPs of the **Ready, not terminating** vote Pods (what a Service would do), triggers a rollout, and counts failed requests from 5 s before to 5 s after it. Each setting ran twice (before → after, then after → before).

| Setting | Run | Requests | Failed | Lowest number of ready Pods |
|---|---|---|---|---|
| maxSurge 1, maxUnavailable 0 | 1 | 99 | 10 | 3 |
| maxSurge 1, maxUnavailable 0 | 2 | 78 | 7 | 3 |
| maxSurge 0, maxUnavailable 2 | 1 | 84 | 4 | 1 |
| maxSurge 0, maxUnavailable 2 | 2 | 77 | 4 | 1 |

**Explanation.** The knobs control **capacity**, not errors. With maxSurge 1 / maxUnavailable 0 there were always 3 ready Pods and the rollout went one Pod at a time; with maxSurge 0 / maxUnavailable 2 two old Pods were killed at once and only 1 Pod served all traffic for a few seconds (under real load that one Pod would be overloaded). But both settings dropped some requests, and the errors were the same two kinds: `Connection refused` / `Connection reset` on the **last** request to an old Pod (it shut down on SIGTERM before clients stopped sending to it), and `download timed out` on the **first** request to a new Pod (Kubernetes marked it Ready as soon as the process started, before gunicorn was listening, because there is no readiness probe). The safer setting had a few more failures only because it does more small steps, so there are more Pod hand-overs. Zero-downtime rollouts need a readiness probe (Chapter 11) and a short `preStop` sleep so a Pod keeps serving until it is removed from the endpoints, on top of maxUnavailable 0.

The experiment added extra revisions (`kubectl rollout history` now starts at 8), and the Deployment was put back to match `vote-deployment.yaml` afterwards.

## 6. Stretch: DaemonSet on every node

With the control-plane toleration:
```
$ kubectl get pods -o wide -l app=node-hello
NAME               READY   STATUS    RESTARTS   AGE   IP            NODE
node-hello-8pzdv   1/1     Running   0          7s    10.244.2.27   k8s-course-worker
node-hello-gd9j2   1/1     Running   0          7s    10.244.1.20   k8s-course-worker2
node-hello-rzg75   1/1     Running   0          7s    10.244.0.5    k8s-course-control-plane

$ kubectl logs -l app=node-hello --prefix
[pod/node-hello-8pzdv/hello] running on k8s-course-worker
[pod/node-hello-gd9j2/hello] running on k8s-course-worker2
[pod/node-hello-rzg75/hello] running on k8s-course-control-plane
```

Without it (`yq 'del(.spec.template.spec.tolerations)' node-hello-daemonset.yaml | kubectl apply -f -`):
```
$ kubectl get ds node-hello
NAME         DESIRED   CURRENT   READY   UP-TO-DATE   AVAILABLE
node-hello   2         2         2       2            2

$ kubectl get pods -o wide -l app=node-hello
NAME               READY   STATUS    RESTARTS   AGE   IP            NODE
node-hello-rhl89   1/1     Running   0          68s   10.244.2.28   k8s-course-worker
node-hello-rllng   1/1     Running   0          37s   10.244.1.21   k8s-course-worker2
```

kind taints the control-plane node with `node-role.kubernetes.io/control-plane:NoSchedule`. Without the toleration the DaemonSet controller no longer counts that node (DESIRED 3 → 2) and removes its Pod. The DaemonSet was deleted afterwards.
