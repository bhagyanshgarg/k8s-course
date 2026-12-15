# Project 1: the voting app on Kubernetes

One folder that brings the five-service voting app up on any fresh kind
cluster with one `kubectl create secret` and one `kubectl apply`.

## Overview

```
              your browser
           |               |
   localhost:30080   localhost:30081          (kind maps these host ports
           |               |                   to the control-plane node)
  +--------v-------+ +-----v----------+
  | Service vote   | | Service result |        NodePort
  | NodePort 30080 | | NodePort 30081 |
  +--------+-------+ +-----^----------+
           |               |
  +--------v-------+ +-----+----------+
  | Deployment     | | Deployment     |
  | vote  x3       | | result x1      |<--- init: wait-for-db
  | env from       | +-----^----------+
  | ConfigMap      |       | SELECT
  | vote-config    |       |
  +--------+-------+ +-----+----------+      +--------------------+
           | LPUSH   | Service db     |<-----| Secret             |
  +--------v-------+ | ClusterIP 5432 |      | db-credentials     |
  | Service redis  | +-----^----------+      | (made by command)  |
  | ClusterIP 6379 |       |                 +--------------------+
  +--------+-------+ +-----+----------+
           |         | Deployment db  |  emptyDir: data lost on restart
  +--------v-------+ | postgres:15    |
  | Deployment     | +-----^----------+
  | redis x1       |       | INSERT
  +--------+-------+       |
           | BLPOP   +-----+----------+
           +-------->| Deployment     |<--- init: wait-for-db (pg_isready)
                     | worker x1      |
                     +----------------+
  CronJobs: heartbeat (every 2 min), db-backup (pg_dump every 10 min)
```

Everything lives in the namespace `vote-app`, and every object carries the
labels `app.kubernetes.io/name` and `app.kubernetes.io/part-of: voting-app`.

| File | Objects |
|---|---|
| `00-namespace.yaml` | Namespace `vote-app` (the `00-` makes `apply -R` create it first) |
| `config/vote-config.yaml` | ConfigMap `vote-config`: `OPTION_A`, `OPTION_B` |
| `config/db-secret.example.yaml` | Comments only: the shape of the Secret. The real one is made by command |
| `data/redis.yaml` | Deployment + ClusterIP Service `redis` |
| `data/db.yaml` | Deployment (Recreate, emptyDir) + ClusterIP Service `db`; credentials from the Secret |
| `apps/vote.yaml` | Deployment (3 replicas, maxSurge 1, maxUnavailable 0) + NodePort 30080 |
| `apps/result.yaml` | Deployment (init container waits for db) + NodePort 30081 |
| `apps/worker.yaml` | Deployment, init container waits until Postgres accepts connections |
| `jobs/heartbeat-cronjob.yaml` | CronJob from Lab 5 |
| `jobs/db-backup-cronjob.yaml` | CronJob: `pg_dump` to an emptyDir and print the vote count |
| `smoke-test.sh`, `Makefile` | one-command checks: `make up`, `make test`, `make down` |
| `../kind-config.yaml` | the course kind cluster (1 control plane + 2 workers, ports 30080/30081) |

Every container has CPU and memory requests and limits.

## Prerequisites

- Docker, `kind` (v0.33+) and `kubectl` (v1.37+) on your PATH.
- Free host ports 30080 and 30081.
- A kind cluster made from `projects/kind-config.yaml`. From the repo root:

```bash
kind create cluster --config projects/kind-config.yaml
kubectl config current-context    # kind-k8s-course
```

## Run

From the repo root (`k8s-course/`):

```bash
# 1. the namespace first, so the Secret has somewhere to live
kubectl apply -f projects/p1-voting-app/00-namespace.yaml

# 2. the Secret, straight into the cluster (never into a file in Git)
kubectl create secret generic db-credentials -n vote-app \
  --from-literal=POSTGRES_USER=postgres \
  --from-literal=POSTGRES_PASSWORD=postgres
kubectl label secret db-credentials -n vote-app \
  app.kubernetes.io/name=db app.kubernetes.io/part-of=voting-app

# 3. everything else
kubectl apply -f projects/p1-voting-app -R

# 4. wait until all five Deployments are available
for d in redis db worker vote result; do kubectl -n vote-app rollout status deploy/$d --timeout=180s; done
```

The password must be `postgres` with these sample images (see Known
limitations). Or do all of it with `cd projects/p1-voting-app && make up`.

Open http://localhost:30080 (vote) and http://localhost:30081 (result).

## Verify

```bash
kubectl get all -n vote-app        # 5 Deployments available, 4 Services, 2 CronJobs
```

Vote in the browser, then check the vote reached Postgres:

```bash
kubectl -n vote-app exec deploy/db -- psql -U postgres -c 'select vote, count(*) from votes group by vote;'
```

`a` is the first option, `b` the second. The result page shows the same split.
Or run the whole check in one go: `./smoke-test.sh` (or `make test`), which
waits for every rollout, checks both pages return 200, posts a vote and reads
it back from Postgres.

## Change the poll

The vote app reads the options from environment variables, and env is only
read when a container starts. So: edit the ConfigMap, then restart vote.

```bash
# edit OPTION_A / OPTION_B in config/vote-config.yaml, then
kubectl apply -f projects/p1-voting-app/config/vote-config.yaml
kubectl -n vote-app rollout restart deploy/vote
kubectl -n vote-app rollout status deploy/vote
```

Refresh http://localhost:30080. The rollout replaces Pods one at a time and
never has fewer than 3 ready, so the page stays up. The result page labels
(Cats/Dogs) are baked into the result image and do not change.

## Roll back

Release a new image, then undo it:

```bash
kubectl -n vote-app set image deploy/vote vote=dockersamples/examplevotingapp_vote:after
kubectl -n vote-app annotate deploy/vote kubernetes.io/change-cause="vote:after" --overwrite
kubectl -n vote-app rollout status deploy/vote

kubectl -n vote-app rollout history deploy/vote
kubectl -n vote-app rollout undo deploy/vote          # back to the previous revision
kubectl -n vote-app rollout status deploy/vote
kubectl -n vote-app get deploy vote -o jsonpath='{.spec.template.spec.containers[0].image}'; echo
```

`rollout undo --to-revision=N` goes to a specific revision from the history.
Note that `set image` and `rollout undo` change the live object only: the
next `kubectl apply -f projects/p1-voting-app -R` resets the image to what the
file says. To release for real, change the image in `apps/vote.yaml` and apply.

## Tear down

```bash
kubectl delete namespace vote-app      # removes every object in it, the Secret too
kubectl get all -A | grep vote         # prints nothing when it is all gone
```

Or `make down`. To remove the cluster too: `kind delete cluster --name k8s-course`.

## Known limitations

- **Votes are lost when the db Pod is replaced.** Postgres keeps its data in
  an `emptyDir`, which lives and dies with the Pod. Any change to the db
  Deployment template, a node drain or a crash loses the votes. Chapter 9
  moves db to a StatefulSet with a PersistentVolumeClaim.
- **The backup CronJob's dump disappears with its Pod** (emptyDir). It proves
  the dump works; real backups go to a volume or object storage.
- **Database password is fixed.** The sample `worker` and `result` images
  hardcode user `postgres` / password `postgres`, so the Secret must hold that
  value. The point here is that no Deployment contains the password.
- **No probes yet.** A Pod is "ready" as soon as its process starts. Chapter 11
  adds readiness and liveness probes.
- **Single replica for redis, db, worker and result**, and `worker:latest` is a
  floating tag.
- **NodePorts and localhost only.** No hostnames or TLS; Chapter 10 adds a Gateway.
- **One environment.** Changing the poll for another environment means editing
  this folder; Chapter 12 (Kustomize overlays, Helm values) fixes that.
