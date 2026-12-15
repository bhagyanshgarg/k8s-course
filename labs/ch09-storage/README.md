# Lab 9: Keep the votes (labs/ch09-storage)

This lab moves the voting app's Postgres from an `emptyDir` to a StatefulSet
with a PVC, and then to a 3-instance CloudNativePG cluster. It needs the
Project 1 app running in the namespace `vote-app` (`make up` in
`projects/p1-voting-app`). Results and screenshots are in `SUBMISSION.md`.

| File | What it is |
|---|---|
| `db-statefulset.yaml` | step 2: headless Service `db` + StatefulSet `db` with `volumeClaimTemplates` |
| `cnpg-cluster.yaml` | step 4: CloudNativePG `Cluster votes-db` (3 instances) + ExternalName Service `db` |
| `db-backup-cronjob.yaml` | Project 1 pg_dump CronJob moved to `postgres:17-alpine` for the Postgres 17 cluster |
| `failover-test.sh` | step 5: votes once a second, deletes the primary, reports lost votes (`FORCE=1` = crash) |
| `stretch/minio.yaml` | stretch 6: MinIO + PVC + bucket Job |
| `stretch/backup-patch.yaml` | stretch 6: adds `backup.barmanObjectStore` to votes-db |
| `stretch/backup.yaml` | stretch 6: on-demand `Backup` |
| `stretch/cnpg-restore.yaml` | stretch 6: new Cluster `votes-db-restore` restored from the backup |
| `stretch/expandable-storageclass.yaml` | stretch 7: StorageClass with `allowVolumeExpansion: true` + test PVC/Pod |

## Run it

```bash
# step 2: StatefulSet (note deploy/db svc/db, with slashes)
kubectl -n vote-app delete deploy/db svc/db
kubectl apply -f db-statefulset.yaml
kubectl -n vote-app rollout restart deploy/worker deploy/result

# step 4: CloudNativePG
kubectl apply --server-side -f \
  https://raw.githubusercontent.com/cloudnative-pg/cloudnative-pg/release-1.30/releases/cnpg-1.30.3.yaml
kubectl -n cnpg-system rollout status deploy/cnpg-controller-manager
kubectl create secret generic db-superuser -n vote-app \
  --type=kubernetes.io/basic-auth \
  --from-literal=username=postgres --from-literal=password=postgres
kubectl -n vote-app delete sts/db svc/db
kubectl apply -f cnpg-cluster.yaml -f db-backup-cronjob.yaml
kubectl -n vote-app wait cluster/votes-db --for=condition=Ready --timeout=600s
kubectl -n vote-app rollout restart deploy/worker deploy/result

# step 5
FORCE=1 ./failover-test.sh

# stretch 6 (lab-only password; Secrets are created here, not stored in git)
kubectl create namespace minio
kubectl -n minio create secret generic minio-root \
  --from-literal=MINIO_ROOT_USER=minioadmin --from-literal=MINIO_ROOT_PASSWORD=minio-lab-pass
kubectl -n vote-app create secret generic minio-creds \
  --from-literal=ACCESS_KEY_ID=minioadmin --from-literal=ACCESS_SECRET_KEY=minio-lab-pass
kubectl apply -f stretch/minio.yaml
kubectl -n vote-app patch cluster votes-db --type merge --patch-file stretch/backup-patch.yaml
kubectl apply -f stretch/backup.yaml
P=$(kubectl -n vote-app get pod -l cnpg.io/instanceRole=primary -o name)
kubectl -n vote-app exec $P -c postgres -- psql -U postgres -c "checkpoint" -c "select pg_switch_wal()"
kubectl apply -f stretch/cnpg-restore.yaml
```

The ExternalName trick only exists because the sample app hardcodes the host
`db` and the user `postgres`. A real app would connect to `votes-db-rw` with
the `votes-db-app` Secret the operator generates.
