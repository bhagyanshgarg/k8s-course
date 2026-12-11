# Lab 4 — Run and debug Pods

Cluster: kind `k8s-course` (1 control plane + 2 workers, Kubernetes v1.37.0), kubectl v1.37.4.
Namespace: `vote-app` (set as the context's default namespace). Run on 2026-12-11.

| File | Step |
|---|---|
| `vote-pod.yaml` | 1, 2, 5 |
| `worker-pod.yaml` | 3 (init container) |
| `podinfo-sidecar.yaml` | 4, 7 (native sidecar) |
| `crasher-pod.yaml` | 6 (CrashLoopBackOff), same Pod as `kubectl run crasher ...` from lesson 4.3 |

## 1. The vote Pod

```console
$ kubectl create namespace vote-app
$ kubectl config set-context --current --namespace=vote-app
$ kubectl apply -f labs/ch04-pods/vote-pod.yaml
$ kubectl get pod vote -o wide
NAME   READY   STATUS    RESTARTS   AGE   IP           NODE                NOMINATED NODE   READINESS GATES
vote   1/1     Running   0          63s   10.244.2.3   k8s-course-worker   <none>           <none>
```

Port-forward: on this laptop port 8080 is already used by the Chapter 1 Docker Compose
vote container (`ch01-why-kubernetes-vote-1`, `0.0.0.0:8080->80`), so `kubectl port-forward
pod/vote 8080:80` fails with `bind: address already in use`. I used local port 8090 instead:

```console
$ kubectl port-forward pod/vote 8090:80
Forwarding from 127.0.0.1:8090 -> 80
$ curl -s localhost:8090 | grep -E '<title>|Processed'
    <title>Cats vs Dogs!</title>
          Processed by container ID vote
```

## 2. The error when you vote

Voting returns HTTP 500. `kubectl logs vote` ends with:

```text
[2026-12-11 10:05:38 +0000] [16] [INFO] Received vote for a
...
socket.gaierror: [Errno -3] Temporary failure in name resolution
...
redis.exceptions.ConnectionError: Error -3 connecting to redis:6379. Temporary failure in name resolution.
```

**Why:** the app connects to the host name `redis`, but nothing in the cluster DNS has that
name: there is no Redis Pod and, more importantly, no Service called `redis`. Pods are not
registered in DNS by their name, so only a Service (Chapter 6) can give Redis a stable name
that cluster DNS (CoreDNS) resolves.

## 3. Init container blocking the worker

```console
$ kubectl apply -f labs/ch04-pods/worker-pod.yaml
$ kubectl get pod worker
NAME     READY   STATUS     RESTARTS   AGE
worker   0/1     Init:0/1   0          38s
$ kubectl logs worker -c wait-for-db | tail
** server can't find db.cluster.local: NXDOMAIN
** server can't find db.lan: NXDOMAIN
** server can't find db.svc.cluster.local: NXDOMAIN
** server can't find db.cluster.local: NXDOMAIN
** server can't find db.vote-app.svc.cluster.local: NXDOMAIN
waiting for db
```

The loop prints `waiting for db` every 3 s (13 times after about 40 s). Left running on
purpose: it unblocks when the `db` Service is created in Chapter 6.

## 4. podinfo with a native sidecar

```console
$ kubectl apply -f labs/ch04-pods/podinfo-sidecar.yaml
$ kubectl get pod podinfo
NAME      READY   STATUS    RESTARTS   AGE
podinfo   2/2     Running   0          37s
$ kubectl logs podinfo -c traffic --timestamps | tail -5
2026-12-11T10:06:14.506484139Z }
2026-12-11T10:06:18.931347167Z {
2026-12-11T10:06:18.931422115Z   "commit": "cdd09cdd3daacc3082d5a78062ac493806f7abd0",
2026-12-11T10:06:18.931445900Z   "version": "6.9.1"
2026-12-11T10:06:18.932044924Z }
```

The version JSON arrives every ~5 s. The sidecar is listed under `initContainerStatuses`
but is `started=true ready=true` at the same time as the app container.

## 5. Ephemeral debug container on the vote Pod

```console
$ kubectl debug -it vote --image=busybox:1.36 --target=vote -- sh
Targeting container "vote". ...
Defaulting debug container name to debugger-72xjf.
/ # wget -qO- localhost:80 | head
<!DOCTYPE html>
<html>
  <head>
    <meta charset="utf-8">
    <title>Cats vs Dogs!</title>
    <base href="/index.html">
    <meta name = "viewport" content = "width=device-width, initial-scale = 1.0">
    <meta name="keywords" content="docker-compose, docker, stack">
    <meta name="author" content="Tutum dev team">
    <link rel='stylesheet' href="/static/stylesheets/style.css" />
/ # nslookup redis
Server:		10.96.0.10
Address:	10.96.0.10:53

** server can't find redis.svc.cluster.local: NXDOMAIN
** server can't find redis.vote-app.svc.cluster.local: NXDOMAIN
** server can't find redis.cluster.local: NXDOMAIN
** server can't find redis.lan: NXDOMAIN
/ # ps
PID   USER     TIME  COMMAND
    1 root      0:00 {gunicorn} /usr/local/bin/python3.11 /usr/local/bin/gunicorn app:app -b 0.0.0.0:80 ...
   13 root      0:00 {gunicorn} ... (workers 14, 15, 16 the same)
   32 root      0:00 sh
   48 root      0:00 ps
$ kubectl get pod vote -o jsonpath='{.spec.ephemeralContainers[*].name}'
debugger-72xjf
```

`localhost:80` works because the debug container joins the Pod's network namespace;
`--target=vote` also shares the vote container's process namespace, which is why `ps`
shows gunicorn. `nslookup redis` confirms the step 2 diagnosis from inside the Pod.
The ephemeral container stays in the Pod spec after it exits; it cannot be removed.

## 6. Stretch: CrashLoopBackOff timing

The crasher was created at 10:04:07 UTC and watched for 11.5 minutes. Each run lives 3 s
(`sleep 3; exit 1`), so "exit" = start + 3 s. Start times come from the node's containerd
log (each attempt is logged with its number); the kubelet's own back-off decision is from
its log on `k8s-course-worker2`. Events alone are not enough: Kubernetes merges repeated
events into one line with a `COUNT`, keeping only the first and last timestamp:

```console
$ kubectl get events --field-selector involvedObject.name=crasher --sort-by=.lastTimestamp \
    -o custom-columns=FIRST:.firstTimestamp,LAST:.lastTimestamp,COUNT:.count,REASON:.reason
FIRST                  LAST                   COUNT   REASON
2026-12-11T10:04:07Z   2026-12-11T10:04:07Z   1       Scheduled
2026-12-11T10:04:08Z   2026-12-11T10:04:08Z   1       Pulling
2026-12-11T10:04:14Z   2026-12-11T10:04:14Z   1       Pulled
2026-12-11T10:04:14Z   2026-12-11T10:15:42Z   8       Created
2026-12-11T10:04:14Z   2026-12-11T10:15:42Z   8       Started
2026-12-11T10:04:28Z   2026-12-11T10:15:42Z   7       Pulled
2026-12-11T10:05:13Z   2026-12-11T10:15:45Z   13      BackOff
```

| Run (RESTARTS) | Started  | Exited   | Wait after previous exit | kubelet back-off |
|---|---|---|---|---|
| 0 | 10:04:14 | 10:04:17 | (first start) | |
| 1 | 10:04:28 | 10:04:31 | 11 s  | 10 s |
| 2 | 10:05:09 | 10:05:12 | 38 s  | 20 s |
| 3 | 10:05:35 | 10:05:38 | 23 s  | 20 s |
| 4 | 10:06:29 | 10:06:32 | 51 s  | 40 s |
| 5 | 10:07:54 | 10:07:57 | 82 s  | 1m20s |
| 6 | 10:10:38 | 10:10:41 | 161 s | 2m40s |
| 7 | 10:15:42 | 10:15:45 | 301 s | 5m0s (cap) |

**Pattern:** the wait doubles after each crash (10 s, 20 s, 40 s, 80 s, 160 s) until it hits the
5-minute cap, where it stays; the real gap is the back-off plus up to a few seconds until
the kubelet's next sync of the Pod (run 2's 38 s is the one outlier where that sync came late).
So after about 6 crashes, waiting will not help: the Pod will only retry every 5 minutes,
and you must fix the cause (`kubectl logs crasher --previous` shows `starting`, exit code 1).

## 7. Stretch: the shared network namespace

```console
$ kubectl exec podinfo -c traffic -- wget -qO- localhost:9898/version
{
  "commit": "cdd09cdd3daacc3082d5a78062ac493806f7abd0",
  "version": "6.9.1"
}
$ kubectl exec podinfo -c traffic -- hostname -i
10.244.1.5
$ kubectl exec podinfo -c podinfo -- hostname -i
10.244.1.5
$ kubectl get pod podinfo -o jsonpath='{.status.podIP}'
10.244.1.5
$ kubectl exec podinfo -c traffic -- ip -4 addr show eth0
2: eth0@if6: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue qlen 1000
    inet 10.244.1.5/24 brd 10.244.1.255 scope global eth0
$ kubectl exec podinfo -c podinfo -- ip -4 addr show eth0
2: eth0@if6: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UP qlen 1000
    inet 10.244.1.5/24 brd 10.244.1.255 scope global eth0

# What is NOT shared:
$ kubectl exec podinfo -c traffic -- ps
PID   USER     TIME  COMMAND
    1 root      0:00 sh -c while true; do wget -qO- localhost:9898/version; echo; sleep 5; done
$ kubectl exec podinfo -c podinfo -- ps
PID   USER     TIME  COMMAND
    1 app       0:00 ./podinfo
$ kubectl exec podinfo -c traffic -- cat /etc/os-release
cat: can't open '/etc/os-release': No such file or directory     # busybox image
$ kubectl exec podinfo -c podinfo -- head -2 /etc/os-release
NAME="Alpine Linux"                                               # podinfo image
```

Both containers sit in one network namespace: same `eth0` (same interface index `@if6`),
same IP, same hostname, so the sidecar reaches podinfo on `localhost:9898`. What they do
not share by default is the filesystem (each has its own image root; only explicitly
mounted volumes are shared) and the process namespace (each sees only its own PID 1,
unless `shareProcessNamespace: true` is set), and each has its own user, resources and
restart state.
