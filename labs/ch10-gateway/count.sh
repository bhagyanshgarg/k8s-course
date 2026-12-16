#!/usr/bin/env bash
# Usage: ./count.sh [N]  - send N requests through the Gateway, count stable vs canary.
N=${1:-50}
for i in $(seq 1 "$N"); do
  curl -s -H "Host: vote.localtest.me" localhost:8888 | grep -o "container ID [a-z0-9-]*" | sed -E 's/container ID (vote-canary).*/canary/; s/container ID vote-[a-z0-9]+-[a-z0-9]+$/stable/'
done | sort | uniq -c
