#!/bin/sh
# Writes Configs/Server.xcconfig, which git ignores, from the BIATHLON_SERVER_URL environment
# variable: the Cloudflare Worker's address, which this public repository does not name. Xcode
# Cloud runs this script once it has cloned the repository, with the variable from its workflow's
# Environment section; the GitHub CI runs it before the app's tests.
#
#   BIATHLON_SERVER_URL=https://<worker>.<subdomain>.workers.dev ci_scripts/ci_post_clone.sh
set -eu

: "${BIATHLON_SERVER_URL:?set it in the environment, as in the Xcode Cloud workflow}"

# xcconfig files read // as the start of a comment: the double slash is escaped.
escaped=$(printf '%s' "$BIATHLON_SERVER_URL" | sed 's|//|/$()/|')
printf 'BIATHLON_SERVER_URL = %s\n' "$escaped" > "$(dirname "$0")/../Configs/Server.xcconfig"
