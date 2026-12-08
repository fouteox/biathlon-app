#!/bin/bash
# Runs npm for the Cloudflare Worker in a container: Node.js comes from server/Dockerfile, and the
# host only needs Docker. The CI's server and deploy jobs run this script too.
#
#   scripts/server.sh              the checks, as in CI: npm run check
#   scripts/server.sh run deploy   any other npm arguments: the deploy reads CLOUDFLARE_API_TOKEN,
#                                  CLOUDFLARE_ACCOUNT_ID and WRANGLER_OUTPUT_FILE_PATH from the
#                                  host's environment
#
# The locked dependencies are installed first, in a volume of this checkout's own: the container
# never writes to the host's node_modules. npm's downloads stay in the
# biathlon-server-npm volume between runs, or in the directory that SERVER_NPM_HOME names, which
# the CI keeps in its cache.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
image=biathlon-server
# One volume of dependencies per checkout: two checkouts checked at once would each reinstall
# under the other.
modules="biathlon-server-modules-$(printf %s "$root" | cksum | cut -d ' ' -f 1)"
npm_home="${SERVER_NPM_HOME:-biathlon-server-npm}"

# A directory of the host's: created here, or Docker would create it as root's.
case "$npm_home" in /*) mkdir -p "$npm_home" ;; esac

docker build --tag "$image" - < "$root/server/Dockerfile"

[ $# -gt 0 ] || set -- run check

# The whole repository, as the tests read BiathlonKit's fixtures and the app's string catalog; as
# the host's user, so that what npm writes belongs to them. Wrangler's credentials and the path of
# its report pass by name, and only when the host has them.
exec docker run --rm \
  --user "$(id -u):$(id -g)" \
  --env CLOUDFLARE_API_TOKEN \
  --env CLOUDFLARE_ACCOUNT_ID \
  --env WRANGLER_OUTPUT_FILE_PATH \
  --volume "$root:/work" \
  --volume "$modules:/work/server/node_modules" \
  --volume "$npm_home:/npm" \
  "$image" sh -c 'npm ci && exec npm "$@"' npm "$@"
