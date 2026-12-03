#!/bin/sh
# protect.sh: apply the branch rules to main and dev on GitHub: changes arrive by pull request with the all-builds check green, for the owner too; no force push, no deletion.
#
#   tools/github/protect.sh [owner/repo]     # default: nuved/openssh-pq
#
# GitHub allows this on a public repository, or a private one on a paid plan.
set -eu

REPO=${1:-nuved/openssh-pq}
for branch in main dev; do
    gh api -X PUT "repos/$REPO/branches/$branch/protection" --input - > /dev/null <<'JSON'
{
  "required_status_checks": { "strict": false, "contexts": ["all-builds"] },
  "enforce_admins": true,
  "required_pull_request_reviews": { "required_approving_review_count": 0 },
  "restrictions": null,
  "allow_force_pushes": false,
  "allow_deletions": false
}
JSON
    gh api "repos/$REPO/branches/$branch/protection" --jq \
        '"'"$branch"': pull request required, checks: \(.required_status_checks.contexts | join(",")), admins included: \(.enforce_admins.enabled), force push: \(.allow_force_pushes.enabled), deletion: \(.allow_deletions.enabled)"'
done
