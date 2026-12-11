# Lab 2: Architecture map of the k8s-course cluster

Cluster: kind `k8s-course`, Kubernetes v1.37.0, created from `kind-config.yaml`.
Each "node" is a Docker container running the `kindest/node:v1.37.0` image,
with containerd as the container runtime inside it.

| Node | Role | Internal IP |
|---|---|---|
| k8s-course-control-plane | control plane | 172.22.0.3 |
| k8s-course-worker | worker | 172.22.0.4 |
| k8s-course-worker2 | worker | 172.22.0.2 |

## Pods in kube-system

Command: `kubectl get pods -n kube-system -o wide`

| Pod | Node | Component (lessons 2.2 / 2.3) | Managed by |
|---|---|---|---|
| kube-apiserver-k8s-course-control-plane | control-plane | **API server**: the front door. Authenticates, authorizes, validates and stores every object. The only component that talks to etcd. | static Pod (kubelet, `/etc/kubernetes/manifests`) |
| etcd-k8s-course-control-plane | control-plane | **etcd**: the key-value store holding all cluster state. | static Pod |
| kube-scheduler-k8s-course-control-plane | control-plane | **Scheduler**: picks a node for each Pod that has none. | static Pod |
| kube-controller-manager-k8s-course-control-plane | control-plane | **Controller manager**: runs the control loops (ReplicaSet, Deployment, Node, ...) that move actual state toward desired state. | static Pod |
| coredns-559f6c778d-7svr2, coredns-559f6c778d-ls445 | control-plane (both) | **CoreDNS**: cluster DNS add-on, turns Service names into IPs. | Deployment `coredns` (2 replicas) |
| kube-proxy-4g9rh / -schl5 / -4m4t4 | one per node | **kube-proxy**: node agent that programs iptables rules so Service IPs reach Pods. | DaemonSet `kube-proxy` |
| kindnet-wgqzl / -fphm5 / -8jqd9 | one per node | **kindnet**: kind's **CNI plug-in**. Gives each Pod an IP and routes Pod traffic between nodes. | DaemonSet `kindnet` |

Also in the cluster: `local-path-provisioner` (namespace `local-path-storage`),
kind's default StorageClass provisioner, used for PersistentVolumes in Chapter 9.

## What is NOT a Pod

- **kubelet**: runs as a systemd service directly on each node container
  (`docker exec k8s-course-worker systemctl status kubelet`). It starts every Pod,
  including the four control-plane static Pods.
- **containerd** (the container runtime, CRI): also a systemd service on each node.

## Observations

- The four control-plane Pods use the node's IP (172.22.0.3) because they run with
  `hostNetwork: true`. kube-proxy and kindnet do too. CoreDNS gets a Pod IP (10.244.0.x)
  from the CNI.
- The control-plane Pods' names end in the node name and their owner is the `Node`:
  that is the sign of a static Pod. The API server shows a read-only "mirror" of them.
- DaemonSets put exactly one kube-proxy and one kindnet Pod on every node.
