# Project 1 submission: the voting app on Kubernetes

All outputs below are real, captured on 2026-12-14/15 on a kind cluster
(`k8s-course`, kind v0.33.0, Kubernetes v1.37.0, 1 control plane + 2 workers)
that was deleted and recreated from `projects/kind-config.yaml` just before
step 2. Only the commands in [README.md](README.md) were used.

Done: all 6 core steps and both stretch steps.

## Step 1: Assemble the manifests

Layout follows lesson 8.3: `00-namespace.yaml`, `config/`, `data/`, `apps/`,
`jobs/`, one file per component (Deployment and Service together).
`config/db-secret.example.yaml` is **comments only**, so `apply -R` can never
overwrite the real Secret with placeholders.

On the fresh cluster, after the namespace (a server dry run cannot create the
namespace, so namespaced objects would fail with "namespaces not found"):

```
$ kubectl apply -f projects/p1-voting-app/00-namespace.yaml
namespace/vote-app created
$ kubectl apply -f projects/p1-voting-app -R --dry-run=server
namespace/vote-app unchanged (server dry run)
deployment.apps/result created (server dry run)
service/result created (server dry run)
deployment.apps/vote created (server dry run)
service/vote created (server dry run)
deployment.apps/worker created (server dry run)
configmap/vote-config created (server dry run)
deployment.apps/db created (server dry run)
service/db created (server dry run)
deployment.apps/redis created (server dry run)
service/redis created (server dry run)
cronjob.batch/db-backup created (server dry run)
cronjob.batch/heartbeat created (server dry run)
```

Schema and lint (`make validate`):

```
yamllint -c ../../.yamllint .
kubeconform -strict -summary -ignore-missing-schemas $(grep -rlE '^kind:' . --include='*.yaml')
Summary: 13 resources found in 9 files - Valid: 13, Invalid: 0, Errors: 0, Skipped: 0
```

The PR workflow (`.github/workflows/validate.yaml`) now also checks `projects/`.

## Step 2: Bring it up on a fresh cluster

```
$ kind delete cluster --name k8s-course
Deleted nodes: ["k8s-course-control-plane" "k8s-course-worker2" "k8s-course-worker"]
$ kind create cluster --config projects/kind-config.yaml
$ kubectl create secret generic db-credentials -n vote-app --from-literal=POSTGRES_USER=postgres --from-literal=POSTGRES_PASSWORD=postgres
secret/db-credentials created
$ kubectl label secret db-credentials -n vote-app app.kubernetes.io/name=db app.kubernetes.io/part-of=voting-app
secret/db-credentials labeled
$ kubectl apply -f projects/p1-voting-app -R
(13 objects created)
$ for d in redis db worker vote result; do kubectl -n vote-app rollout status deploy/$d --timeout=180s; done
deployment "redis" successfully rolled out
deployment "db" successfully rolled out
deployment "worker" successfully rolled out
deployment "vote" successfully rolled out
deployment "result" successfully rolled out
```

About 3.5 minutes on a fresh cluster, mostly image pulls. No manual fixes:
worker and result waited in their init containers until Postgres answered:

```
$ kubectl -n vote-app logs deploy/worker -c wait-for-db
db:5432 - no response
waiting for db
db:5432 - accepting connections
$ kubectl -n vote-app logs deploy/worker --tail=3
Connected to db
Found redis at 10.96.125.171
Connecting to redis
```

```
$ kubectl get all -n vote-app
NAME                           READY   STATUS      RESTARTS   AGE
pod/db-5b5df5884c-2htq9        1/1     Running     0          3m28s
pod/heartbeat-29954192-4jd4g   0/1     Completed   0          88s
pod/redis-84497dfd44-ntjmw     1/1     Running     0          3m28s
pod/result-658479f499-pkvvj    1/1     Running     0          3m29s
pod/vote-77ff44797-fgd7h       1/1     Running     0          3m29s
pod/vote-77ff44797-ld69c       1/1     Running     0          3m29s
pod/vote-77ff44797-rnwwn       1/1     Running     0          3m29s
pod/worker-68f576bdc4-v22sz    1/1     Running     0          3m28s

NAME             TYPE        CLUSTER-IP      EXTERNAL-IP   PORT(S)        AGE
service/db       ClusterIP   10.96.96.192    <none>        5432/TCP       3m28s
service/redis    ClusterIP   10.96.125.171   <none>        6379/TCP       3m28s
service/result   NodePort    10.96.252.142   <none>        80:30081/TCP   3m29s
service/vote     NodePort    10.96.195.111   <none>        80:30080/TCP   3m29s

NAME                     READY   UP-TO-DATE   AVAILABLE   AGE
deployment.apps/db       1/1     1            1           3m28s
deployment.apps/redis    1/1     1            1           3m28s
deployment.apps/result   1/1     1            1           3m29s
deployment.apps/vote     3/3     3            3           3m29s
deployment.apps/worker   1/1     1            1           3m28s

NAME                                DESIRED   CURRENT   READY   AGE
replicaset.apps/db-5b5df5884c       1         1         1       3m28s
replicaset.apps/redis-84497dfd44    1         1         1       3m28s
replicaset.apps/result-658479f499   1         1         1       3m29s
replicaset.apps/vote-77ff44797      3         3         3       3m29s
replicaset.apps/worker-68f576bdc4   1         1         1       3m28s

NAME                      SCHEDULE       TIMEZONE   SUSPEND   ACTIVE   LAST SCHEDULE   AGE
cronjob.batch/db-backup   */10 * * * *   <none>     False     0        <none>          3m28s
cronjob.batch/heartbeat   */2 * * * *    <none>     False     0        88s             3m28s

NAME                           STATUS     COMPLETIONS   DURATION   AGE
job.batch/heartbeat-29954192   Complete   1/1           41s        88s
```

Both pages load: `curl` gave `vote 200` and `result 200`.

## Step 3: Verify end to end

One vote for Cats from the browser, then four more with `curl -X POST -d vote=...`
(each request without a cookie is a new voter):

![vote page](img/01-vote-cats-dogs.jpg)

```
$ kubectl -n vote-app exec deploy/db -- psql -U postgres -c 'select vote, count(*) from votes group by vote;'
 vote | count
------+-------
 a    |     2
 b    |     3
(2 rows)
```

The result page shows the same split, 2 of 5 = 40% Cats, 3 of 5 = 60% Dogs:

![result page](img/02-result-after-votes.jpg)

## Step 4: Change, roll out, roll back

Poll change: edit `config/vote-config.yaml`, apply it, restart vote (env is
read only at container start):

```
$ kubectl apply -f projects/p1-voting-app/config/vote-config.yaml
configmap/vote-config configured
$ kubectl -n vote-app rollout restart deploy/vote
deployment.apps/vote restarted
$ kubectl -n vote-app rollout status deploy/vote
Waiting for deployment "vote" rollout to finish: 1 out of 3 new replicas have been updated...
Waiting for deployment "vote" rollout to finish: 2 out of 3 new replicas have been updated...
Waiting for deployment "vote" rollout to finish: 1 old replicas are pending termination...
deployment "vote" successfully rolled out
$ kubectl -n vote-app exec deploy/vote -- printenv OPTION_A OPTION_B
Kubernetes
Nomad
```

| Before | After the poll change |
|---|---|
| ![before](img/01-vote-cats-dogs.jpg) | ![after](img/03-vote-poll-changed.jpg) |

Release `vote:after`, then roll it back:

```
$ kubectl -n vote-app set image deploy/vote vote=dockersamples/examplevotingapp_vote:after
deployment.apps/vote image updated
$ kubectl -n vote-app rollout status deploy/vote
deployment "vote" successfully rolled out
$ kubectl -n vote-app rollout history deploy/vote
deployment.apps/vote
REVISION  CHANGE-CAUSE
1         initial apply: vote:before, Cats vs Dogs
2         poll changed to Kubernetes vs Nomad (ConfigMap + rollout restart)
3         release vote:after

$ kubectl -n vote-app rollout undo deploy/vote
deployment.apps/vote rolled back
$ kubectl -n vote-app rollout history deploy/vote
deployment.apps/vote
REVISION  CHANGE-CAUSE
1         initial apply: vote:before, Cats vs Dogs
3         release vote:after
4         poll changed to Kubernetes vs Nomad (ConfigMap + rollout restart)

$ kubectl -n vote-app get deploy vote -o jsonpath='{.spec.template.spec.containers[0].image}'
dockersamples/examplevotingapp_vote:before
$ kubectl -n vote-app get rs -l app.kubernetes.io/name=vote -o wide
NAME             DESIRED   CURRENT   READY   IMAGES
vote-77ff44797   0         0         0       dockersamples/examplevotingapp_vote:before
vote-7b68754cd   3         3         3       dockersamples/examplevotingapp_vote:before
vote-f68cd7497   0         0         0       dockersamples/examplevotingapp_vote:after
```

The undo re-used revision 2's ReplicaSet (`7b68754cd`) and renumbered it to 4.
The change-cause notes were added with `kubectl annotate ... kubernetes.io/change-cause=...`.

| `vote:after` live (Pod from ReplicaSet `f68cd7497`) | Rolled back (Pod from ReplicaSet `7b68754cd` again) |
|---|---|
| ![after](img/04-vote-after-image.jpg) | ![rolled back](img/05-vote-rolled-back.jpg) |

The two images render almost the same page; the "Processed by container ID"
line shows which ReplicaSet served the request.

## Step 5: README

[README.md](README.md): Overview with an ASCII diagram, Prerequisites, Run,
Verify, Change the poll, Roll back, Tear down, Known limitations. Step 2 above
was done by following it from a recreated cluster.

## Step 6: Tear down cleanly

The Secret lives in the namespace, so deleting the namespace removes it too.

```
$ kubectl delete namespace vote-app
namespace "vote-app" deleted
$ kubectl get all -A | grep vote
(no output, grep exit code 1)
$ kubectl get ns vote-app
Error from server (NotFound): namespaces "vote-app" not found
```

## Stretch 7: smoke test and Makefile

`smoke-test.sh` (from lesson 8.4, plus a check that the result page answers
and a wait until the new vote is really in Postgres) and a `Makefile` with
`cluster`, `up`, `test`, `status`, `down`, `cluster-down` and `validate`.

`make up && make test && make down` on the cluster right after step 6:

```
$ make up
kubectl apply -f 00-namespace.yaml
namespace/vote-app created
make secret
kubectl -n vote-app create secret generic db-credentials ... --dry-run=client -o yaml \
| kubectl label --local -f - -o yaml app.kubernetes.io/name=db app.kubernetes.io/part-of=voting-app \
| kubectl apply -f -
secret/db-credentials created
kubectl apply -f . -R
(13 objects created)
deployment "redis" successfully rolled out
deployment "db" successfully rolled out
deployment "worker" successfully rolled out
deployment "vote" successfully rolled out
deployment "result" successfully rolled out
$ make test
./smoke-test.sh
deployment "vote" successfully rolled out
deployment "result" successfully rolled out
deployment "worker" successfully rolled out
deployment "redis" successfully rolled out
deployment "db" successfully rolled out
vote page: 200
result page: 200
votes in Postgres: 0 -> 1
a|1
smoke test passed
$ make down
kubectl delete namespace vote-app --ignore-not-found --wait=true
namespace "vote-app" deleted
$ kubectl get all -A | grep vote
  nothing
```

## Stretch 8: requests, limits and a CronJob backup

Every container, init containers and CronJob containers included, has CPU and
memory requests and limits. The scheduler placed the Pods by their requests:

```
$ kubectl describe node k8s-course-worker
Non-terminated Pods:          (7 in total)
  Namespace    Name                       CPU Requests  CPU Limits  Memory Requests  Memory Limits
  kube-system  kindnet-vxmrs              100m (2%)     0 (0%)      50Mi (0%)        0 (0%)
  kube-system  kube-proxy-5fw69           0 (0%)        0 (0%)      0 (0%)           0 (0%)
  vote-app     redis-84497dfd44-ntjmw     50m (1%)      200m (5%)   32Mi (0%)        128Mi (0%)
  vote-app     result-658479f499-pkvvj    50m (1%)      250m (6%)   64Mi (0%)        192Mi (1%)
  vote-app     vote-7b68754cd-lp66l       50m (1%)      250m (6%)   64Mi (0%)        128Mi (0%)
  vote-app     vote-7b68754cd-zq7cq       50m (1%)      250m (6%)   64Mi (0%)        128Mi (0%)
  vote-app     worker-68f576bdc4-v22sz    50m (1%)      500m (12%)  64Mi (0%)        256Mi (1%)
Allocated resources:
  Resource           Requests    Limits
  cpu                350m (8%)   1450m (36%)
  memory             338Mi (2%)  832Mi (5%)

$ kubectl describe node k8s-course-worker2
Non-terminated Pods:          (4 in total)
  Namespace    Name                    CPU Requests  CPU Limits  Memory Requests  Memory Limits
  kube-system  kindnet-kkjf9           100m (2%)     0 (0%)      50Mi (0%)        0 (0%)
  kube-system  kube-proxy-b4zxl        0 (0%)        0 (0%)      0 (0%)           0 (0%)
  vote-app     db-5b5df5884c-2htq9     100m (2%)     500m (12%)  128Mi (0%)       256Mi (1%)
  vote-app     vote-7b68754cd-zb2vp    50m (1%)      250m (6%)   64Mi (0%)        128Mi (0%)
Allocated resources:
  Resource           Requests    Limits
  cpu                250m (6%)   750m (18%)
  memory             242Mi (1%)  384Mi (2%)
```

`jobs/db-backup-cronjob.yaml` runs `pg_dump` every 10 minutes into an
emptyDir and prints the row count. A manual run, then a scheduled one:

```
$ kubectl -n vote-app create job backup-manual --from=cronjob/db-backup
job.batch/backup-manual created
$ kubectl -n vote-app logs job/backup-manual
dump written: /backup/votes-20261214-123508.sql (1322 bytes)
rows in votes: 5

$ kubectl -n vote-app get jobs
NAME                 STATUS     COMPLETIONS   DURATION
backup-manual        Complete   1/1           4s
db-backup-29955190   Complete   1/1           5s
$ kubectl -n vote-app logs job.batch/db-backup-29955190
dump written: /backup/votes-20261215-051618.sql (1340 bytes)
rows in votes: 6
```

(6 rows: the 5 votes from step 3 plus the smoke test's vote.)

## Choices worth explaining

- **Selectors use `app.kubernetes.io/name`** instead of the old `app:` label,
  so every object carries the two required labels and the Services select on them.
- **Init containers use `pg_isready`** (from the postgres image) instead of
  `nslookup db`. DNS for `db` works as soon as the Service exists, before
  Postgres is accepting connections; `pg_isready` waits for the real thing.
- **result has the same init container.** The result image tries the database
  only once at start-up and then shows an empty page forever, which on a fresh
  install needed a manual `rollout restart` in Lab 6.
- **The Secret is never in a file.** `kubectl create secret` (or `make secret`,
  which pipes through `--dry-run=client` so nothing touches the disk).
