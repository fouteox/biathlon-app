#!/bin/bash
# Runs swift in a container, from the repository's root: the toolchain is the swift image's, and
# the host only needs Docker. The CI's BiathlonKit and format jobs run this script too. The app
# itself needs macOS and Xcode.
#
#   scripts/swift.sh                                        BiathlonKit's tests, as in CI
#   scripts/swift.sh format lint --strict --recursive App   any other swift arguments
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"

[ $# -gt 0 ] || set -- test --package-path Packages/BiathlonKit

# As the host's user, so that what the build writes (.build) belongs to them. They have no home
# directory in the container: SwiftPM is given one for its caches.
exec docker run --rm \
  --user "$(id -u):$(id -g)" \
  --env HOME=/tmp \
  --volume "$root:/work" \
  --workdir /work \
  swift:6.4 swift "$@"
