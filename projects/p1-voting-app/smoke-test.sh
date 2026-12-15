#!/usr/bin/env sh
# projects/p1-voting-app/smoke-test.sh : end-to-end check of the voting app
# (lesson 8.4). Waits for every Deployment, checks both pages answer, casts a
# vote through the vote page and reads it back from Postgres.
set -eu
NS=vote-app
VOTE_URL=${VOTE_URL:-http://localhost:30080}
RESULT_URL=${RESULT_URL:-http://localhost:30081}

for d in vote result worker redis db; do
  kubectl -n "$NS" rollout status "deploy/$d" --timeout=180s
done

code=$(curl -s -o /dev/null -w "%{http_code}" "$VOTE_URL")
echo "vote page: $code"
[ "$code" = 200 ] || { echo "FAIL: vote page"; exit 1; }
code=$(curl -s -o /dev/null -w "%{http_code}" "$RESULT_URL")
echo "result page: $code"
[ "$code" = 200 ] || { echo "FAIL: result page"; exit 1; }

count() {
  kubectl -n "$NS" exec deploy/db -- psql -U postgres -tAc \
    "select count(*) from votes;" 2>/dev/null || echo 0
}
before=$(count)
# no cookie is sent, so the vote app gives this request a new voter_id
curl -s -o /dev/null -X POST -d "vote=a" "$VOTE_URL"
i=0
while [ "$(count)" -le "$before" ]; do
  i=$((i + 1))
  [ "$i" -gt 15 ] && { echo "FAIL: vote did not reach Postgres"; exit 1; }
  sleep 1
done
echo "votes in Postgres: $before -> $(count)"
kubectl -n "$NS" exec deploy/db -- psql -U postgres -tAc \
  "select vote, count(*) from votes group by vote order by vote;"
echo "smoke test passed"
