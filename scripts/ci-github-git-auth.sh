#!/bin/bash
# Lets git read GitHub repos with a GitHub App token, also through git@github.com: URLs (dbt deps, uv, DVC).
#
# Usage: ci-github-git-auth.sh <ssm prefix>
#   e.g. ci-github-git-auth.sh /alloy/devops/github-repo-reader
# The token can read (contents) every repo that the app is installed on in this build's org, for 1 hour.
# Run the script again for a new token. A Docker build can mount the token file as a secret:
#   docker buildx build --secret id=github_token,src="$GITHUB_APP_TOKEN_FILE" ...

set -euo pipefail

prefix=$1
dir=$(dirname "$0")
token_file=${GITHUB_APP_TOKEN_FILE:-$HOME/.github-app-token}

token=$("$dir"/ci-github-app-token.sh "$prefix" '{"contents":"read"}' --all-repos)
(umask 077 && printf '%s' "$token" >"$token_file")

# SSH URLs become HTTPS; a credential helper gives the token, so it is not in any URL, log or git config
git config --global --unset-all url.https://github.com/.insteadOf || true
git config --global --add url.https://github.com/.insteadOf git@github.com:
git config --global --add url.https://github.com/.insteadOf ssh://git@github.com/
git config --global --unset-all credential.https://github.com.helper || true
git config --global --add credential.https://github.com.helper ''
git config --global --add credential.https://github.com.helper \
  "!f() { test \"\$1\" = get && printf 'username=x-access-token\\npassword=%s\\n' \"\$(cat '${token_file}')\"; }; f"

echo "git reads github.com over HTTPS with the token of ${prefix} (contents read, 1 hour, file ${token_file})"
