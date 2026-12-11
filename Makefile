# Validate every manifest in labs/ (same rules as the pre-commit hook and the PR check).
.PHONY: validate lint schema hooks

validate: lint schema

lint:
	yamllint -s labs/

schema:
	@files=$$(grep -rlE '^kind:' labs --include='*.yaml' --include='*.yml' \
	  | grep -v -e '/broken/' -e '/templates/' | xargs -r grep -L 'kind.x-k8s.io'); \
	kubeconform -strict -summary -ignore-missing-schemas $$files

hooks:
	git config core.hooksPath .githooks
