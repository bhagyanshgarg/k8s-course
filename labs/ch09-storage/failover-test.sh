#!/usr/bin/env bash
# labs/ch09-storage/failover-test.sh (step 5)
# Casts one vote per second, each with its own voter id (probe-<run>-<n>), deletes the
# CloudNativePG primary after DELETE_AT seconds, keeps voting, then checks
# which probe votes reached Postgres. The gap in the timeline is about how
# long voting failed.
set -euo pipefail
NS=vote-app
VOTE_URL=${VOTE_URL:-http://localhost:30080}
TOTAL=${TOTAL:-90}        # votes to cast (one per second)
DELETE_AT=${DELETE_AT:-10}
# FORCE=1 kills the primary like a crash (--grace-period=0 --force). Without it,
# a normal delete lets Postgres do a "smart" shutdown that waits up to
# smartShutdownTimeout (180s) for clients such as the worker to disconnect.
FORCE=${FORCE:-0}
RUN=$(date +%H%M%S)

primary() {  # waits until a Pod carries the primary label (none does mid-failover)
  local p=""
  until p=$(kubectl -n "$NS" get pod -l cnpg.io/instanceRole=primary -o jsonpath='{.items[0].metadata.name}' 2>/dev/null) && [ -n "$p" ]; do
    sleep 2
  done
  echo "$p"
}
sql() { kubectl -n "$NS" exec "$(primary)" -c postgres -- psql -U postgres -tAc "$1"; }

old=$(primary)
echo "primary before: $old   votes before: $(sql 'select count(*) from votes')"
declare -A sent
for i in $(seq 1 "$TOTAL"); do
  id="probe-$RUN-$i"
  sent[$i]=$(date +%T)
  curl -s -o /dev/null -m 2 -b "voter_id=$id" -X POST -d vote=b "$VOTE_URL" || echo "$(date +%T) vote page error"
  if [ "$i" = "$DELETE_AT" ]; then
    echo "$(date +%T) deleting primary $old"
    if [ "$FORCE" = 1 ]; then
      kubectl -n "$NS" delete pod "$old" --grace-period=0 --force 2>&1 | grep -v Warning
    else
      kubectl -n "$NS" delete pod "$old" --wait=false
    fi
  fi
  sleep 1
done
echo "waiting 20s for the worker to drain Redis..."; sleep 20
kubectl -n "$NS" wait cluster/votes-db --for=condition=Ready --timeout=300s >/dev/null
new=$(primary)
echo "primary after: $new"
landed=$(sql "select id from votes where id like 'probe-$RUN-%'")
missing=()
for i in $(seq 1 "$TOTAL"); do
  grep -qx "probe-$RUN-$i" <<<"$landed" || missing+=("$i@${sent[$i]}")
done
echo "run id: probe-$RUN"
echo "probe votes sent: $TOTAL, landed: $(grep -c . <<<"$landed" || true), lost: ${#missing[@]}"
[ "${#missing[@]}" -gt 0 ] && echo "lost (n@time): ${missing[*]}"
echo "votes after: $(sql 'select count(*) from votes')"
