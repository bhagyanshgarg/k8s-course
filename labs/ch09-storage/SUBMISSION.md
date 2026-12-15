# Lab 9: Keep the votes (submission notes)

Done on the kind cluster `k8s-course` (1 control plane + 2 workers, Kubernetes
v1.37.0) on 2026-12-15. Times are IST. Starting point: the Project 1 app from
`projects/p1-voting-app` (Cats vs Dogs), password `postgres`.

| Step | Result |
|---|---|
| 1 Prove the data loss | 5 votes, delete the db Pod, "No votes yet" |
| 2 StatefulSet + PVC | `data-db-0` Bound; 6 votes survived `kubectl delete pod db-0` |
| 3 Storage objects | explained below |
| 4 CloudNativePG | `votes-db`: 3 instances, "Cluster in healthy state", voting works |
| 5 Primary failure | new primary `votes-db-1`; writes down about 20 s; 1 of 90 test votes lost; earlier votes kept |
| 6 Stretch: backup | MinIO + `barmanObjectStore`; restored cluster `votes-db-restore` has all 187 votes |
| 7 Stretch: grow a volume | `standard` refuses; an expandable local-path class accepts the request but never resizes |

## 1. Prove the data loss

Project 1 runs Postgres as a Deployment with an `emptyDir`, so the data lives
and dies with the Pod.

Before: 5 votes (3 Cats, 2 Dogs).

![before](img/01-before-delete-5-votes.jpg)

```text
$ kubectl -n vote-app delete pod -l app.kubernetes.io/name=db
pod "db-5b5df5884c-cxlck" deleted from vote-app namespace
$ kubectl -n vote-app exec deploy/db -- psql -U postgres -tAc "select count(*) from votes"
0
$ kubectl -n vote-app logs deploy/result --tail=2
Error performing query: error: relation "votes" does not exist
```

After: the new Pod started with an empty data directory. The worker crashed
on the lost connection, restarted, and created an empty `votes` table.

![after](img/02-after-delete-no-votes.jpg)

## 2. Postgres as a StatefulSet with a PVC

`db-statefulset.yaml` is the lesson 9.4 file with the Project 1 labels
(`app.kubernetes.io/name: db`), resources and a `pg_isready` readiness probe.

Gotcha: the lesson's `kubectl delete deploy db svc db` deletes only the
Deployment. kubectl reads it as "Deployments named db, svc and db". The
Service stays a ClusterIP Service, and `apply` then fails with
`spec.clusterIPs[0]: Invalid value: ["None"]: may not change once set`.
Use `kubectl delete deploy/db svc/db`.

```text
$ kubectl -n vote-app get sts,pods,pvc -l app.kubernetes.io/name=db
NAME                  READY   AGE
statefulset.apps/db   1/1     22s
NAME       READY   STATUS    RESTARTS   AGE
pod/db-0   1/1     Running   0          22s
NAME                              STATUS   VOLUME                                     CAPACITY   ACCESS MODES   STORAGECLASS
persistentvolumeclaim/data-db-0   Bound    pvc-c58263d5-7062-4354-b540-88b4ab1574fd   1Gi        RWO            standard

before:            after kubectl delete pod db-0:
a|2                a|2
b|4                b|4
```

The new db-0 had a new IP (10.244.2.37 to 10.244.2.40) on the same node,
because the volume is tied to that node. The worker and result Pods restarted
once on the lost connection and then carried on. One more vote made it 7.

![survive](img/03-statefulset-votes-survive.jpg)

## 3. The storage objects

```text
$ kubectl get storageclass
NAME                 PROVISIONER             RECLAIMPOLICY   VOLUMEBINDINGMODE      ALLOWVOLUMEEXPANSION
standard (default)   rancher.io/local-path   Delete          WaitForFirstConsumer   false

$ kubectl describe pv pvc-c58263d5-...
Annotations:     local.path.provisioner/selected-node: k8s-course-worker2
                 pv.kubernetes.io/provisioned-by: rancher.io/local-path
Claim:           vote-app/data-db-0
Reclaim Policy:  Delete
Node Affinity:   kubernetes.io/hostname in [k8s-course-worker2]
Source:          HostPath  /var/local-path-provisioner/pvc-c58263d5-..._vote-app_data-db-0

$ docker exec k8s-course-worker2 ls /var/local-path-provisioner/pvc-c58263d5-..._vote-app_data-db-0/pgdata
PG_VERSION  base  global  pg_commit_ts  ...
```

Which object created which:

1. I created the **StatefulSet**. Its `volumeClaimTemplates` made the
   StatefulSet controller create the **PVC** `data-db-0` (template name
   `data` + Pod name `db-0`).
2. The PVC has no `storageClassName`, so it got the default class,
   **`standard`**. That class uses `WaitForFirstConsumer`, so the PVC stayed
   Pending until the scheduler put db-0 on a node (worker2).
3. The class's provisioner, **local-path-provisioner**, then created the
   **PV** `pvc-c58263d5-...`: a directory on worker2 (a hostPath under
   `/var/local-path-provisioner/`), with node affinity to worker2. Because of
   that affinity, db-0 can only run on worker2.
4. The kubelet mounted that directory into db-0 at
   `/var/lib/postgresql/data`, and Postgres writes to its `pgdata` subfolder.

What happens if you delete the PVC: deleting the StatefulSet (or db-0) does
not delete the PVC; that is on purpose. If you delete the PVC, the reclaim
policy `Delete` makes the provisioner delete the PV and the directory on the
node, so the data is gone. While a Pod still uses the PVC, the
`kubernetes.io/pvc-protection` finalizer holds the delete until the Pod is
gone. With `Retain`, the PV and the files would stay (status Released) for an
admin to recover. `data-db-0` is still there now, Bound, although nothing uses
it since step 4.

## 4. CloudNativePG

Operator **1.30.3** (the newest 1.30 patch; the lesson names 1.30.0; 1.31.0
came out on 2026-12-10). Then the `db-superuser` Secret, `cnpg-cluster.yaml`,
and a restart of worker and result.

```text
$ kubectl -n vote-app get cluster votes-db
NAME       AGE     INSTANCES   READY   STATUS                     PRIMARY
votes-db   4m22s   3           3       Cluster in healthy state   votes-db-1

$ kubectl -n vote-app get pods -l cnpg.io/cluster=votes-db -L cnpg.io/instanceRole
votes-db-1   1/1   Running   k8s-course-worker2   primary
votes-db-2   1/1   Running   k8s-course-worker    replica
votes-db-3   1/1   Running   k8s-course-worker2   replica

$ kubectl -n vote-app get svc | grep -E 'votes-db|^db'
db            ExternalName   <none>          votes-db-rw.vote-app.svc.cluster.local
votes-db-r    ClusterIP      10.96.222.65    5432/TCP
votes-db-ro   ClusterIP      10.96.181.249   5432/TCP
votes-db-rw   ClusterIP      10.96.198.148   5432/TCP
```

Only 2 worker nodes, so two instances share worker2. Before deleting the
StatefulSet I ran `pg_dump --data-only -t votes` from db-0 and loaded the dump
into the new primary, so the 7 votes moved over. One new vote made it 8, and
replica votes-db-2 had the same 8 rows (`pg_is_in_recovery() = t`).

![cnpg](img/04-cnpg-votes-carried-over.jpg)

The Project 1 `db-backup` CronJob broke on the move: pg_dump 15 refuses a
newer server (`aborting because of server version mismatch`, server 17.11).
`db-backup-cronjob.yaml` here is the same CronJob on `postgres:17-alpine`. It
now prints `rows in votes: 187`.

## 5. Survive a primary failure

`failover-test.sh` sends one vote a second for 90 seconds, each with its own
voter id (`probe-<run>-<n>`), deletes the primary after 10 seconds, then
checks which probe votes reached Postgres.

**Run 1: normal `kubectl delete pod votes-db-1`.** The cluster showed
"Failing over" for about **3 minutes** (12:36:36 to 12:39:47); the new primary
was **votes-db-2**. The delay is Postgres' *smart* shutdown: it waits up to
`smartShutdownTimeout` (180 s) for clients to disconnect, and the worker never
disconnects. During those 3 minutes the old primary still served the worker's
open connection, so **all 90 votes landed**. Only new connections failed.

**Run 2: crash, `FORCE=1` (`--grace-period=0 --force`).**

```text
primary before: votes-db-2   votes before: 98
12:40:31 deleting primary votes-db-2
primary after: votes-db-1
probe votes sent: 90, landed: 89, lost: 1
lost (n@time): 12@12:40:34
votes after: 187
```

```text
12:40:31   3 3 Cluster in healthy state votes-db-2  | worker Running 1
12:40:33   3 2 Failing over votes-db-2              | worker Running 1
12:40:35   3 2 Failing over votes-db-2              | worker Error 1
12:40:48   3 2 Failing over votes-db-2              | worker CrashLoopBackOff 1
12:40:53   3 2 Failing over votes-db-1              | worker Running 2
12:40:56   3 2 Waiting for the instances to become active votes-db-1
12:41:17   3 3 Cluster in healthy state votes-db-1
```

- **New primary:** `votes-db-1` (the old primary came back as a replica).
- **Voting failed for about 20 seconds** (12:40:31 to about 12:40:53). The vote
  page never failed, because votes go to Redis first. The worker crashed and
  restarted, and the votes waited in Redis until it reconnected.
- **1 vote lost** (#12): the worker had already taken it off the Redis list
  when its database write failed. The sample worker has no retry.
- **Earlier votes are still there:** 98 before, 98 + 89 = 187 after.

![after failover](img/05-after-failover-votes-kept.jpg)

## 6. Stretch: back up to object storage and restore

- MinIO (`stretch/minio.yaml`) in namespace `minio` with a 2Gi PVC and a Job
  that creates the bucket `cnpg-backups`. The official `minio/minio` images are
  no longer on Docker Hub (`pull access denied`) or Quay (401), so this uses
  `cgr.dev/chainguard/minio` (MinIO RELEASE.2026-12-14 built from source). The
  `mc` image has no shell, so the Job passes the alias as `MC_HOST_local`.
- `stretch/backup-patch.yaml` adds `spec.backup.barmanObjectStore` to
  votes-db. The API warns that the built-in Barman support is deprecated and
  will be removed in 1.32.0 (use the Barman Cloud plug-in, which needs
  cert-manager). `ContinuousArchiving=True` after the patch.
- `stretch/backup.yaml` is an on-demand `Backup` (`target: primary`).
- `stretch/cnpg-restore.yaml` is a new 1-instance Cluster with
  `bootstrap.recovery` from the bucket.

Problem on the first try: the first backup ran from a standby 30 seconds after
archiving was turned on. It started in WAL segment `...07`, which was written
before archiving began, so it was never archived. The restore Job failed
repeatedly with `WAL file 000000030000000000000007 for server votes-db does
not exist`. Fix: `CHECKPOINT`, back up from the primary (`target: primary`),
then `select pg_switch_wal()` so the last segment is archived.

```text
NAME                  PHASE       BEGIN                      END                        POD
votes-db-ondemand-1   completed   000000030000000000000007   000000030000000000000008   votes-db-2
votes-db-ondemand-2   completed   000000030000000000000007   000000030000000000000009   votes-db-2
votes-db-ondemand-3   completed   00000003000000000000000A   00000003000000000000000A   votes-db-1

NAME               INSTANCES   READY   STATUS                     PRIMARY
votes-db           3           3       Cluster in healthy state   votes-db-1
votes-db-restore   1           1       Cluster in healthy state   votes-db-restore-1

restored:  a|4  b|183  total 187      original: total 187
```

## 7. Stretch: grow a volume

```text
$ kubectl get sc standard -o jsonpath='{.allowVolumeExpansion}'
(empty, so false)
$ kubectl -n vote-app patch pvc data-db-0 -p '{"spec":{"resources":{"requests":{"storage":"2Gi"}}}}'
Error from server (Forbidden): ... only dynamically provisioned pvc can be resized and
the storageclass that provisions the pvc must support resize
```

`stretch/expandable-storageclass.yaml` creates `local-path-expandable` (same
provisioner, `allowVolumeExpansion: true`) with a test PVC and Pod. Growing it
from 1Gi to 2Gi:

```text
NAME        REQUEST   CAPACITY
grow-test   2Gi       1Gi
PV pvc-c587a447-...   CAPACITY 1Gi
Events: ExternalExpanding  volume_expand  waiting for an external controller to expand this PVC
$ kubectl exec grow-test -- df -h /data
/dev/nvme0n1p3   93.3G   58.5G   30.0G  66% /data
```

Findings:

- `allowVolumeExpansion` only tells the API to **accept** a bigger request.
  The resize itself needs a driver that can do it (a CSI driver plus the
  external-resizer sidecar, then the kubelet grows the filesystem).
  local-path-provisioner has no resizer, so the request waits forever.
- The 1Gi was never a limit anyway: a local-path volume is a plain directory,
  and `df` shows the whole laptop disk (93 GB).
- With a driver that supports it (AWS EBS, GCE PD, Azure Disk, Longhorn,
  csi-driver-host-path), you raise `spec.resources.requests.storage` (in
  CloudNativePG, `spec.storage.size`; the operator patches each PVC) and the
  disk and filesystem grow online. You can grow a volume but never shrink it.
- I deleted the test PVC, Pod and class afterwards.
