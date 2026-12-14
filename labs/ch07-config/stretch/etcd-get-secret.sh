#!/usr/bin/env bash
# labs/ch07-config/stretch/etcd-get-secret.sh [namespace] [name]
# Reads a Secret straight from etcd (bypassing the API server) and hexdumps it.
# Plain:     ...k8s\0...<password>...     Encrypted: ...k8s:enc:aescbc:v1:key1:<random bytes>
set -euo pipefail
ns="${1:-vote-app}"; name="${2:-db-credentials}"
kubectl -n kube-system exec etcd-k8s-course-control-plane -- etcdctl \
  --cacert /etc/kubernetes/pki/etcd/ca.crt \
  --cert /etc/kubernetes/pki/etcd/server.crt \
  --key /etc/kubernetes/pki/etcd/server.key \
  get "/registry/secrets/$ns/$name" | hexdump -C | head -"${LINES_SHOWN:-8}"
