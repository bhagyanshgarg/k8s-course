# Lab 2 submission: Build the course cluster

Date: 2026-12-11. Laptop: Ubuntu 22.04, Docker 29.1.3, 16 GB RAM, 4 cores.

## 1. Toolchain

```
$ kubectl version --client
Client Version: v1.37.4
Kustomize Version: v5.8.1

$ kind version
kind v0.33.0 go1.26.7 linux/amd64
```

Both installed as single binaries in `~/.local/bin` (checksums verified).

## 2. Cluster

```
$ kind create cluster --config labs/ch02-architecture/kind-config.yaml --image kindest/node:v1.37.0
$ kubectl get nodes -o wide
NAME                       STATUS   ROLES           AGE   VERSION   INTERNAL-IP   EXTERNAL-IP   OS-IMAGE                       KERNEL-VERSION              CONTAINER-RUNTIME
k8s-course-control-plane   Ready    control-plane   47s   v1.37.0   172.22.0.3    <none>        Debian GNU/Linux 13 (trixie)   6.8.0-138-generic (amd64)   containerd://2.3.4
k8s-course-worker          Ready    <none>          29s   v1.37.0   172.22.0.4    <none>        Debian GNU/Linux 13 (trixie)   6.8.0-138-generic (amd64)   containerd://2.3.4
k8s-course-worker2         Ready    <none>          29s   v1.37.0   172.22.0.2    <none>        Debian GNU/Linux 13 (trixie)   6.8.0-138-generic (amd64)   containerd://2.3.4
```

Ports 30080 and 30081 are mapped on the control-plane container:
`0.0.0.0:30080-30081->30080-30081/tcp, 127.0.0.1:38991->6443/tcp`.

## 3. Control plane map

See [ARCHITECTURE.md](ARCHITECTURE.md).

## 4. Trace a Pod

```
$ kubectl run trace --image=nginx:1.27-alpine
$ kubectl get events --sort-by=.lastTimestamp | tail -n 6
```

| Event | Message | Produced by |
|---|---|---|
| Scheduled | Successfully assigned default/trace to k8s-course-worker2 | **kube-scheduler** (`default-scheduler`) |
| Pulling | Pulling image "nginx:1.27-alpine" | **kubelet** on worker2, asking containerd |
| Pulled | Successfully pulled image "nginx:1.27-alpine" in 7.699s ... Image size: 20984244 bytes. | **kubelet** + containerd (runtime) |
| Created | Container created | **kubelet** + containerd |
| Started | Container started | **kubelet** + containerd |

Steps with no event of their own: kubectl -> **API server** (authn, authz, admission,
validation) -> stored in **etcd**; Pod IP 10.244.1.2 assigned by the **CNI (kindnet)**;
kubelet reports status back to the API server, so `kubectl get pod` shows `Running`.

The SOURCE column was confirmed with
`kubectl get events -o custom-columns=REASON:.reason,SOURCE:.source.component,MESSAGE:.message`.

## 5. Stretch: node report

```
$ kubectl get nodes -o custom-columns='NAME:.metadata.name,KUBELET:.status.nodeInfo.kubeletVersion,CPU:.status.capacity.cpu,MEMORY:.status.capacity.memory'
NAME                       KUBELET   CPU   MEMORY
k8s-course-control-plane   v1.37.0   4     16252480Ki
k8s-course-worker          v1.37.0   4     16252480Ki
k8s-course-worker2         v1.37.0   4     16252480Ki
```

JSONPath version:

```
$ kubectl get nodes -o jsonpath='{range .items[*]}{.metadata.name}{"\t"}{.status.nodeInfo.kubeletVersion}{"\t"}{.status.capacity.cpu}{"\t"}{.status.capacity.memory}{"\n"}{end}'
k8s-course-control-plane	v1.37.0	4	16252480Ki
k8s-course-worker	v1.37.0	4	16252480Ki
k8s-course-worker2	v1.37.0	4	16252480Ki
```

All three nodes report the laptop's full CPU and memory, because kind nodes are
containers sharing one host.

## 6. Stretch: crictl inside the node

The trace Pod was scheduled to `k8s-course-worker2` (not `k8s-course-worker`), so crictl
runs there:

```
$ docker exec k8s-course-worker2 crictl ps
CONTAINER           IMAGE               CREATED             STATE               NAME                ATTEMPT             POD ID              POD                 NAMESPACE
e379ac6e632d6       6769dc3a703c7       5 seconds ago       Running             trace               0                   b89c33d2dadfb       trace               default
eccb953ddd68b       4626fe10df5b9       34 seconds ago      Running             kindnet-cni         0                   fb3d0bacc0301       kindnet-8jqd9       kube-system
acae2a1d1f335       d6a28daf3e6b0       35 seconds ago      Running             kube-proxy          0                   9ee5283280701       kube-proxy-4m4t4    kube-system

$ docker exec k8s-course-worker2 crictl logs $(docker exec k8s-course-worker2 crictl ps --name trace -q) | head -n 2
/docker-entrypoint.sh: /docker-entrypoint.d/ is not empty, will attempt to perform configuration
/docker-entrypoint.sh: Looking for shell scripts in /docker-entrypoint.d/
```
