# Voting app: Compose compared with Kubernetes

## How each service would run on Kubernetes

| Service | Kubernetes object(s) | Why |
|---|---|---|
| **vote** (Python web UI) | Deployment, plus a Service (NodePort or LoadBalancer, later a Gateway HTTPRoute) | It's stateless, so any number of identical replicas can run behind one Service. The Service replaces `ports: ["8080:80"]` and load-balances across the Pods. A Deployment also gives rolling updates from `:before` to `:after`. |
| **result** (Node.js web UI) | Deployment, plus a Service (NodePort or LoadBalancer, or a Gateway route) | Same reasoning as vote: stateless and exposed to users, replacing `ports: ["8081:80"]`. |
| **worker** (.NET background job) | Deployment with **no Service** | It only makes outbound connections to `redis` and `db`, and nothing connects to it. The Deployment keeps it running and restarts it if it crashes. |
| **redis** (vote queue) | Deployment (1 replica), plus a ClusterIP Service named `redis` | vote and worker find it by the DNS name `redis`, just as Compose service names work. ClusterIP keeps it internal. Its data is a short-lived queue, so it needs no persistent volume in this app. |
| **db** (PostgreSQL) | StatefulSet (1 replica) with a PersistentVolumeClaim, a Secret for `POSTGRES_PASSWORD`, and a ClusterIP Service named `db` | It holds state. A StatefulSet gives it a stable identity and storage, and the PVC replaces the `db-data` named volume. The password moves out of plain `environment:` into a Secret, and other settings can go in a ConfigMap. |

`depends_on` has no Kubernetes equivalent. Instead, worker and result retry their connections, and readiness probes (or init containers) stop traffic from reaching a Pod before it's ready.

## Three things Kubernetes would do that Compose didn't in step 8

1. **Self-healing.** When the worker stopped, Compose left it stopped until I ran `docker compose start worker`. A Deployment's controller sees 0 of 1 replicas running and starts a new worker Pod on its own.
2. **Reconciling desired state.** I declare `replicas: N` once, and Kubernetes keeps working to make the actual state match. If a node fails, it reschedules the Pods on another node. Compose runs on one host and only acts when I type a command.
3. **Health checks that control traffic and restarts.** Liveness probes restart a container that's hung but hasn't exited, and readiness probes take an unready Pod out of the Service until it recovers. Compose has neither built in for this app. Kubernetes can also roll out a new image version gradually with zero downtime and roll it back if needed.
