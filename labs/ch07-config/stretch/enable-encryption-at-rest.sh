#!/usr/bin/env bash
# labs/ch07-config/stretch/enable-encryption-at-rest.sh
# Stretch 7: switch on aescbc encryption at rest for Secrets on the kind
# cluster k8s-course, then re-write every Secret so it is stored encrypted.
# Follows https://kubernetes.io/docs/tasks/administer-cluster/encrypt-data/
#
# Safe to re-run: it does nothing to the API server if the flag is already set.
# Undo: docker exec k8s-course-control-plane cp /root/backup/kube-apiserver.yaml.orig \
#         /etc/kubernetes/manifests/kube-apiserver.yaml
#       (decrypt first: set identity {} as the first provider and re-write the Secrets).
set -euo pipefail
node="${NODE:-k8s-course-control-plane}"
manifest=/etc/kubernetes/manifests/kube-apiserver.yaml
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT

if docker exec "$node" grep -q -- '--encryption-provider-config' "$manifest"; then
  echo "API server already has --encryption-provider-config; skipping setup"
else
  # 1. the EncryptionConfiguration with a fresh random 32-byte key
  key="$(head -c 32 /dev/urandom | base64)"
  sed "s|REPLACE_ME .*|$key|" "$(dirname "$0")/encryption-config.example.yaml" > "$tmp/enc.yaml"
  docker exec "$node" mkdir -p /etc/kubernetes/enc /root/backup
  docker cp "$tmp/enc.yaml" "$node:/etc/kubernetes/enc/enc.yaml"
  docker exec "$node" chmod 600 /etc/kubernetes/enc/enc.yaml

  # 2. back up the static Pod manifest OUTSIDE manifests/ (the kubelet runs
  #    every file in that folder), then add the flag, volumeMount and volume
  docker exec "$node" cp "$manifest" /root/backup/kube-apiserver.yaml.orig
  docker cp "$node:$manifest" "$tmp/kube-apiserver.yaml"
  python3 - "$tmp/kube-apiserver.yaml" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
s = s.replace("    - kube-apiserver\n",
              "    - kube-apiserver\n    - --encryption-provider-config=/etc/kubernetes/enc/enc.yaml\n", 1)
s = s.replace("    volumeMounts:\n",
              "    volumeMounts:\n    - mountPath: /etc/kubernetes/enc\n      name: enc\n      readOnly: true\n", 1)
s = s.replace("  volumes:\n",
              "  volumes:\n  - hostPath:\n      path: /etc/kubernetes/enc\n      type: DirectoryOrCreate\n    name: enc\n", 1)
open(p, "w").write(s)
PY
  docker cp "$tmp/kube-apiserver.yaml" "$node:$manifest"

  # 3. the kubelet restarts the API server; wait until the new one is ready
  echo "waiting for the API server to restart with encryption..."
  until kubectl -n kube-system get pod "kube-apiserver-$node" -o jsonpath='{.spec.containers[0].command}' 2>/dev/null \
          | grep -q encryption-provider-config && kubectl get --raw /readyz >/dev/null 2>&1; do sleep 3; done
fi

# 4. re-write all Secrets so the API server stores them with the first provider
kubectl get secrets -A -o json | kubectl replace -f -
echo "done; check with: $(dirname "$0")/etcd-get-secret.sh vote-app db-credentials"
