# Lab 6 — Connect the voting app

Cluster: kind `k8s-course` (1 control plane + 2 workers, Kubernetes v1.37.0), namespace `vote-app`.
Starts from the Lab 5 Deployments (`labs/ch05-workloads/` on branch `lab-05`). Run on 2026-12-14. All output below is real.

| File | What it is |
|---|---|
| `redis-service.yaml` | ClusterIP, port 6379, selector `app: redis` |
| `db-service.yaml` | ClusterIP, port 5432, selector `app: db` |
| `vote-service.yaml` | NodePort 30080 -> port 80 -> targetPort 80 |
| `result-service.yaml` | NodePort 30081 -> port 80 -> targetPort 80 |
| `toolbox-pod.yaml` | long-running busybox Pod for in-cluster DNS and curl tests |
| `stretch/result-lb-service.yaml` | stretch 6: `result-lb`, type LoadBalancer (EXTERNAL-IP via cloud-provider-kind) |
| `img/result-6-votes.jpg` | screenshot of the result page |

## 1. ClusterIP Services for redis and db

```
$ kubectl get endpointslices -n vote-app
NAME          ADDRESSTYPE   PORTS   ENDPOINTS    AGE
db-qw5s4      IPv4          5432    10.244.2.5   9s
redis-jl2kh   IPv4          6379    10.244.1.3   9s

$ kubectl logs deploy/worker --tail=4 --timestamps
2026-12-14T07:02:19.010040400Z Waiting for db
2026-12-14T07:02:20.571924455Z Connected to db
2026-12-14T07:02:20.608631404Z Connecting to redis
2026-12-14T07:02:20.608954465Z Found redis at 10.96.124.24
```

The worker found `db` about 20 s after the Service was created and stopped printing "Waiting for db".
`Found redis at 10.96.124.24` is the Service's ClusterIP, not the Pod IP (10.244.1.3).

## 2. vote and result on NodePort

```
$ kubectl get svc -n vote-app
NAME     TYPE        CLUSTER-IP      EXTERNAL-IP   PORT(S)        AGE
db       ClusterIP   10.96.159.20    <none>        5432/TCP       34s
redis    ClusterIP   10.96.124.24    <none>        6379/TCP       34s
result   NodePort    10.96.100.107   <none>        80:30081/TCP   5s
vote     NodePort    10.96.148.68    <none>        80:30080/TCP   5s

$ curl -s -o /dev/null -w '%{http_code}\n' localhost:30080   -> 200  (<title>Cats vs Dogs!</title>)
$ curl -s -o /dev/null -w '%{http_code}\n' localhost:30081   -> 200  (<title>Cats vs Dogs -- Result</title>)
```

**Gotcha found:** the result page first showed a flat 50/50 with no vote count. Its log ended with
`Waiting for db` ... `Giving up`: the result app retried while `db` had no Service, then stopped
trying but kept running (so no restart, still `1/1 Running`). `kubectl rollout restart deploy/result`
fixed it: the new Pod logged `Connected to db`. Lesson: some apps only resolve their dependencies at
startup, so create Services before (or together with) the Deployments that use them.

## 3. Votes flowing end to end

Five curl votes (each curl has no cookie, so each counts as a new voter) plus one browser vote for Cats:

```
$ for v in a a a b b; do curl -s -X POST -d vote=$v localhost:30080 -o /dev/null -w "vote=$v -> %{http_code}\n"; done
vote=a -> 200   (x3)
vote=b -> 200   (x2)

$ kubectl logs -f deploy/worker
Processing vote for 'a' by 'f73c19a10e00feb'
Processing vote for 'a' by '4d459dc12ac7ba3'
Processing vote for 'a' by '31fae60c66805'
Processing vote for 'b' by 'cc8bbd3de9ac447'
Processing vote for 'b' by '5d5b6593c07592c'
Processing vote for 'a' by '4e31a1fdbe0e64d'      <- the browser vote

$ kubectl exec deploy/db -- psql -U postgres -tc 'select vote, count(*) from votes group by vote;'
 a    |     4
 b    |     2
```

![Result page: Cats 67%, Dogs 33%, 6 votes](img/result-6-votes.jpg)

Every hop is proven: vote -> redis (`redis` Service), worker -> redis and db, result -> db (`db` Service), browser -> NodePorts.

## 4. Broken selector, debugged with the lesson 6.6 table

Changed the redis selector to `app: redis-cache` and applied it.

| Check | Command | What it showed |
|---|---|---|
| Symptom | `curl -X POST -d vote=b localhost:30080` | `500`; vote log: `redis.exceptions.ConnectionError: Error 111 connecting to redis:6379. Connection refused.` |
| Service exists? | `kubectl get svc redis` | yes, `ClusterIP 10.96.124.24 6379/TCP` |
| DNS resolves? | `kubectl exec toolbox -- nslookup redis` | yes, `redis.vote-app.svc.cluster.local -> 10.96.124.24` (so not DNS) |
| Endpoints? | `kubectl get endpointslices -l kubernetes.io/service-name=redis` | `PORTS <unset>  ENDPOINTS <unset>`: **no endpoints** |
| Selector vs labels | `kubectl describe svc redis` / `kubectl get pods -l app=redis --show-labels` | `Selector: app=redis-cache`, `Endpoints:` empty; the Pod has `app=redis`; `kubectl get pods -l app=redis-cache` -> `No resources found` |
| Pod answers directly? | `printf 'PING\r\n' \| nc -w 2 10.244.1.3 6379` from a busybox Pod | `+PONG` (the app is fine); same via `redis:6379` -> nothing, rc=1 |

Fix: re-applied `redis-service.yaml` (selector `app: redis`). EndpointSlice showed `6379  10.244.1.3` again
and the next vote returned `200` and appeared in the worker log.

"Connection refused" (not a timeout) is the tell-tale: kube-proxy rejects traffic to a ClusterIP with no endpoints.

## 5. DNS from inside the cluster

From `toolbox` (busybox 1.36). Its `/etc/resolv.conf`:

```
search vote-app.svc.cluster.local svc.cluster.local cluster.local lan
nameserver 10.96.0.10
options ndots:5
```

```
$ kubectl exec toolbox -- nslookup redis
Server:		10.96.0.10
Name:	redis.vote-app.svc.cluster.local
Address: 10.96.124.24

$ kubectl exec toolbox -- nslookup db.vote-app.svc.cluster.local
Name:	db.vote-app.svc.cluster.local
Address: 10.96.159.20

$ kubectl exec toolbox -- nslookup kubernetes.default.svc.cluster.local
Name:	kubernetes.default.svc.cluster.local
Address: 10.96.0.1

$ kubectl exec toolbox -- ping -c1 -W1 db.vote-app
PING db.vote-app (10.96.159.20): 56 data bytes
$ kubectl exec toolbox -- ping -c1 -W1 kubernetes.default
PING kubernetes.default (10.96.0.1): 56 data bytes
```

Note: busybox's own `nslookup` only applies the search list to names without a dot, so
`nslookup db.vote-app` and `nslookup kubernetes.default` print NXDOMAIN. Normal programs use the
system resolver, which does apply the search list (ndots:5), as `ping` shows. The NXDOMAIN lines for
`redis.svc.cluster.local`, `redis.cluster.local` and `redis.lan` are the other search domains being tried.

## 6. Stretch: LoadBalancer

```
$ kubectl apply -f stretch/result-lb-service.yaml
$ kubectl get svc result-lb
NAME        TYPE           CLUSTER-IP     EXTERNAL-IP   PORT(S)        AGE
result-lb   LoadBalancer   10.96.173.10   <pending>     80:31631/TCP   5s
```

`<pending>` because kind has no cloud controller. A LoadBalancer Service is a NodePort Service (31631, auto-picked)
plus an external IP, and it already works inside the cluster (`wget -qO- http://result-lb` returns the result page).

Then installed cloud-provider-kind v0.12.0 (checksum OK) to `~/.local/bin` and ran it on the host:

```
$ cloud-provider-kind
... controller.go:985] Patching status for service vote-app/result-lb
... "Event occurred" object="vote-app/result-lb" kind="Service" reason="EnsuredLoadBalancer" message="Ensured load balancer"

$ kubectl get svc result-lb -n vote-app
NAME        TYPE           CLUSTER-IP     EXTERNAL-IP   PORT(S)        AGE
result-lb   LoadBalancer   10.96.173.10   172.22.0.5    80:31631/TCP   3h13m

$ curl -s http://172.22.0.5 | grep -i '<title'
    <title>Cats vs Dogs -- Result</title>

$ docker ps --format '{{.Names}} {{.Image}}' | grep kindccm
kindccm-0470f82061f1 envoyproxy/envoy:v1.33.2
```

172.22.0.5 is an Envoy container on the `kind` Docker network; it forwards to nodePort 31631 on the nodes.
When cloud-provider-kind is stopped it removes the Envoy container, but the old IP stays in the Service status
(curl then fails) until it runs again.

## 7. Stretch: traffic spread across 4 vote Pods

```
$ kubectl scale deploy/vote --replicas=4
$ kubectl exec toolbox -- sh -c 'for i in $(seq 1 20); do wget -qO- http://vote | grep -o "vote-[a-z0-9]*-[a-z0-9]*"; done' | sort | uniq -c
      4 vote-cff85b879-2k4bn
      7 vote-cff85b879-d47ht
      3 vote-cff85b879-fgl2r
      6 vote-cff85b879-rx9kf
```

All 4 Pods served traffic. The split is random, not round robin: kube-proxy (iptables mode) picks an
endpoint at random for each new connection. Scaled back to 3 afterwards.
