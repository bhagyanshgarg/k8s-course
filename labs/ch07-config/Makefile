# labs/ch07-config/Makefile
# make config-rollout   -> update checksum/config on the vote Pod template and apply
# make config-checksum  -> only rewrite the annotation in vote-deployment.yaml
.PHONY: config-rollout config-checksum
config-rollout:
	./stretch/update-config-checksum.sh
config-checksum:
	./stretch/update-config-checksum.sh --dry-run
