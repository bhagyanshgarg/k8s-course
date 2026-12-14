# Lab 7 — Configure the voting app

Cluster: kind `k8s-course` (1 control plane + 2 workers, Kubernetes v1.37.0), namespace `vote-app`.
Starts from the Lab 5 Deployments (`lab-05`) and the Lab 6 Services (`lab-06`), copied here so this folder is a full working snapshot.
Run on 2026-12-14. All output below is real.

| File | What it is |
|---|---|
| `vote-config.yaml` | ConfigMap `vote-config`: `OPTION_A`, `OPTION_B` |
| `vote-deployment.yaml` | `envFrom: configMapRef: vote-config`, plus the `checksum/config` annotation (stretch 6) |
| `db-deployment.yaml` | `POSTGRES_USER` / `POSTGRES_PASSWORD` from `secretKeyRef` on `db-credentials` |
| `db-secret.example.yaml` | Secret template with `REPLACE_ME` values (the only Secret file in Git) |
| `../../.gitignore` | ignores `*secret*.yaml` except `*secret*.example.yaml`, `.env*`, `encryption-config.yaml` |
| `config-file-demo.yaml` | ConfigMap `podinfo-ui` mounted as a file in a busybox Pod (lesson 7.3) |
| `redis-, worker-, result-deployment.yaml`, `*-service.yaml` | unchanged from Labs 5 and 6 |
| `Makefile`, `stretch/update-config-checksum.sh` | stretch 6: `make config-rollout` |
| `stretch/enable-encryption-at-rest.sh`, `stretch/encryption-config.example.yaml`, `stretch/etcd-get-secret.sh` | stretch 7 |
| `img/` | screenshots of the vote and result pages |

## 1. Poll options in a ConfigMap

Before: `kubectl exec deploy/vote -- env | grep OPTION` printed nothing (the image default, Cats vs Dogs).

```
$ kubectl apply -f labs/ch07-config/vote-config.yaml -f labs/ch07-config/vote-deployment.yaml
configmap/vote-config created
deployment.apps/vote configured
$ kubectl exec deploy/vote -- env | grep OPTION
OPTION_A=Tea
OPTION_B=Coffee
$ curl -s localhost:30080 | grep -E '<h3|<button'
        <h3>Tea vs Coffee!</h3>
          <button id="a" type="submit" name="vote" class="a" value="a">Tea</button>
          <button id="b" type="submit" name="vote" class="b" value="b">Coffee</button>
```

## 2. Change the options and roll out

ConfigMap changed to Mountains / Beach and applied. The running Pods keep the old env:

```
$ kubectl get cm vote-config -o jsonpath='{.data}'
{"OPTION_A":"Mountains","OPTION_B":"Beach"}
$ for p in $(kubectl get pods -l app=vote -o name); do echo "$p:"; kubectl exec $p -- env | grep OPTION; done
pod/vote-6774b54546-fx7w5:
OPTION_A=Tea
OPTION_B=Coffee
pod/vote-6774b54546-rfwpn:
OPTION_A=Tea
OPTION_B=Coffee
pod/vote-6774b54546-xvft9:
OPTION_A=Tea
OPTION_B=Coffee
$ curl -s localhost:30080 | grep '<h3'
        <h3>Tea vs Coffee!</h3>
```

After `kubectl rollout restart deploy/vote`:

```
$ kubectl get pods -l app=vote
vote-9fddd6f5-gq6l2     1/1     Running   0          3s
vote-9fddd6f5-jrqzf     1/1     Running   0          1s
vote-9fddd6f5-tnhrv     1/1     Running   0          2s
pod/vote-9fddd6f5-gq6l2:
OPTION_A=Mountains
OPTION_B=Beach
(same for the other two)
$ curl -s localhost:30080 | grep '<h3'
        <h3>Mountains vs Beach!</h3>
```

![vote page](img/vote-mountains-beach.jpg)

## 3. Database credentials in a Secret

```
$ kubectl create secret generic db-credentials --from-literal=POSTGRES_USER=postgres --from-literal=POSTGRES_PASSWORD="$DB_PASSWORD"   # value typed in the shell, see db-secret.example.yaml
secret/db-credentials created
$ kubectl describe secret db-credentials | tail -3
POSTGRES_PASSWORD:  8 bytes
POSTGRES_USER:      8 bytes
$ kubectl get secret db-credentials -o jsonpath='{.data}'
{"POSTGRES_PASSWORD":"<base64>","POSTGRES_USER":"<base64>"}     # base64, not encryption
$ kubectl apply -f labs/ch07-config/db-deployment.yaml   # Recreate: new db Pod, empty emptyDir
$ kubectl exec deploy/db -- sh -c 'echo user=$POSTGRES_USER; echo pw_len=${#POSTGRES_PASSWORD}'
user=postgres
pw_len=8
$ grep -ri password labs/ch07-config/*deployment*.yaml
labs/ch07-config/db-deployment.yaml:            - name: POSTGRES_PASSWORD
labs/ch07-config/db-deployment.yaml:                  key: POSTGRES_PASSWORD
```

Both hits are inside `secretKeyRef` blocks. End to end after the new db Pod:

```
$ kubectl logs deploy/worker --tail=4
Waiting for db
Connected to db
Connecting to redis
Found redis at 10.96.124.24
$ curl -b voter_id=lab7-a1 -d vote=a localhost:30080/   (x3 for a, x1 for b)
$ kubectl exec deploy/db -- psql -U postgres -c 'select vote, count(*) from votes group by vote;'
 vote | count
------+-------
 a    |     3
 b    |     1
```

The result app had connected before the worker created the `votes` table, logged `relation "votes" does not exist` and stopped polling (same gotcha as Lab 6), so it needed `kubectl rollout restart deploy/result`. After that it showed 4 votes, 75 % / 25 %.
The result page still says Cats / Dogs: those labels are hardcoded in the result image's `views/index.html`; it only reads the `a` / `b` counts.

![result page](img/result-after-secret.jpg)

## 4. Secrets out of Git

Only `db-secret.example.yaml` (values `REPLACE_ME`) is committed. Test of the ignore rule with a real dump of the Secret:

```
$ kubectl get secret db-credentials -o yaml > labs/ch07-config/db-secret.yaml
$ git check-ignore -v labs/ch07-config/db-secret.yaml labs/ch07-config/db-secret.example.yaml
.gitignore:3:*secret*.yaml	labs/ch07-config/db-secret.yaml
.gitignore:5:!*secret*.example.yaml	labs/ch07-config/db-secret.example.yaml
```

The only `postgres` password in the diff is the sample app's documented default, in a comment of the example file.

## 5. ConfigMap mounted as a file

`podinfo-ui` edited with `kubectl patch` at 11:23:49 UTC:

```
$ kubectl logs config-file-demo
11:23:37 Hello from a ConfigMap mounted as a file
...
11:24:57 Hello from a ConfigMap mounted as a file
11:25:07 Edited live: the file changed, the Pod did not restart
restarts=0
$ kubectl exec config-file-demo -- ls -la /etc/demo
..2026_12_14_11_25_05.1629533310
..data -> ..2026_12_14_11_25_05.1629533310
message.txt -> ..data/message.txt
```

The kubelet wrote a new timestamped directory at 11:25:05 (about 76 s after the edit) and swapped the `..data` symlink atomically. The Pod never restarted.

## 6. Stretch: checksum/config triggers the rollout

ConfigMap changed to Kubernetes / Nomad, then only `make config-rollout`:

```
checksum/config: d85314a3...0309a -> 82d31acc...e4f4
configmap/vote-config configured
deployment.apps/vote configured
deployment "vote" successfully rolled out
$ kubectl exec deploy/vote -- env | grep OPTION
OPTION_A=Kubernetes
OPTION_B=Nomad
$ curl -s localhost:30080 | grep '<h3'
        <h3>Kubernetes vs Nomad!</h3>
```

Second run with nothing changed: `checksum/config unchanged`, `configmap/vote-config unchanged`, `deployment.apps/vote unchanged`, no rollout.

## 7. Stretch: Secrets encrypted at rest

Before (etcd value, straight from etcdctl):

```
00000020  65 64 65 6e 74 69 61 6c  73 0a 6b 38 73 00 0a 0c  |edentials.k8s...|
00000120  4f 53 54 47 52 45 53 5f  50 41 53 53 57 4f 52 44  |OSTGRES_PASSWORD|
00000130  12 08 xx xx xx xx xx xx  xx xx 12 19 0a 0d 50 4f  |..<redacted>..PO|
```

EncryptionConfiguration (aescbc `key1`, then `identity`) installed at `/etc/kubernetes/enc/enc.yaml` on the control-plane node, `--encryption-provider-config` plus a hostPath volume added to the kube-apiserver static Pod, API server ready again after 46 s, then `kubectl get secrets -A -o json | kubectl replace -f -`. After:

```
00000020  65 64 65 6e 74 69 61 6c  73 0a 6b 38 73 3a 65 6e  |edentials.k8s:en|
00000030  63 3a 61 65 73 63 62 63  3a 76 31 3a 6b 65 79 31  |c:aescbc:v1:key1|
00000040  3a 79 ae a0 c3 61 b4 da  8f 4b bb 14 c0 c4 e3 cb  |:y...a...K......|
$ kubectl get secret db-credentials -o jsonpath='{.data.POSTGRES_PASSWORD}' | base64 -d
<the sample default, in clear text>
```

etcd only holds ciphertext; anyone with API read access to the Secret still sees the value (that is RBAC's job, Chapter 14).
