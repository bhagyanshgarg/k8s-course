#!/usr/bin/env bash
# labs/ch07-config/stretch/update-config-checksum.sh
# Stretch 6: turn a ConfigMap change into a normal rolling update.
#
# Writes the sha256 of vote-config.yaml into the vote Pod template as the
# annotation checksum/config, then applies both files. If the ConfigMap file
# changed, the Pod template changed too, so the Deployment rolls out new Pods
# (which read the new env). If nothing changed, apply is a no-op.
#
# Usage (from anywhere):  labs/ch07-config/stretch/update-config-checksum.sh [--dry-run]
set -euo pipefail
dir="$(cd "$(dirname "$0")/.." && pwd)"
cfg="$dir/vote-config.yaml"
deploy="$dir/vote-deployment.yaml"

sum="$(sha256sum "$cfg" | cut -d' ' -f1)"
old="$(sed -n 's|^ *checksum/config: *"\{0,1\}\([0-9a-f]*\)"\{0,1\}$|\1|p' "$deploy")"

if [[ "$sum" == "$old" ]]; then
  echo "checksum/config unchanged ($sum)"
else
  echo "checksum/config: ${old:-<none>} -> $sum"
  # sed, not yq -i: yq would reflow the file's comments
  grep -q 'checksum/config:' "$deploy" || { echo "add a checksum/config annotation to $deploy first" >&2; exit 1; }
  sed -i "s|^\( *checksum/config:\).*|\1 \"$sum\"|" "$deploy"
fi

[[ "${1:-}" == "--dry-run" ]] && exit 0
kubectl apply -f "$cfg" -f "$deploy"
kubectl -n vote-app rollout status deploy/vote
