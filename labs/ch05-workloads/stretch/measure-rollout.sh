#!/usr/bin/env bash
# Lab 5 stretch 5: roll the vote Deployment from one image to another under a
# given rolling-update strategy and count failed requests seen by the probe Pod.
# Usage: measure-rollout.sh MAX_SURGE MAX_UNAVAILABLE IMAGE_TAG
set -euo pipefail
SURGE=$1 UNAVAIL=$2 TAG=$3
NS=vote-app
READY_LOG=$(mktemp)

# 1. Set the strategy (no Pod template change, so no rollout yet).
kubectl -n $NS patch deploy/vote --type=merge -p \
  "{\"spec\":{\"strategy\":{\"rollingUpdate\":{\"maxSurge\":$SURGE,\"maxUnavailable\":$UNAVAIL}}}}" >/dev/null

# 2. Keep the probe's target list = IPs of Ready vote Pods, once a second,
#    and record the number of ready Pods each second.
: > "$READY_LOG"
(
  while true; do
    ips=$(kubectl -n $NS get pods -l app=vote -o jsonpath='{range .items[*]}{.metadata.deletionTimestamp}{"|"}{.status.podIP}{"|"}{.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}' \
          | awk -F'|' '$1=="" && $3=="True" {print $2}' | tr '\n' ' ')
    kubectl -n $NS exec probe -- sh -c "echo '$ips' > /tmp/targets"
    echo "$(date -u +%T) $(echo $ips | wc -w)" >> "$READY_LOG"
    sleep 1
  done
) &
REFRESH=$!
sleep 5
START=$(date -u +%T)

# 3. Trigger the rollout and wait for it.
kubectl -n $NS set image deploy/vote vote=dockersamples/examplevotingapp_vote:$TAG >/dev/null
kubectl -n $NS rollout status deploy/vote >/dev/null
sleep 5
kill $REFRESH
END=$(date -u +%T)

# 4. Count probe results inside the window.
kubectl -n $NS logs probe --since=5m | awk -v s="$START" -v e="$END" '$1>=s && $1<=e {c[$2]++} END {printf "requests=%d failed=%d\n", c["OK"]+c["FAIL"], c["FAIL"]}'
awk -v s="$START" -v e="$END" '$1>=s && $1<=e {print $2}' "$READY_LOG" | sort -n | head -1 | sed 's/^/min ready Pods=/'
