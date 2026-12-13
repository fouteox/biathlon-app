# Node.js for the Cloudflare Worker's checks, for scripts/server.sh: the same in CI and on any
# machine with Docker, with nothing taken from the host.
FROM node:26.15.0-bookworm-slim@sha256:4a5807762790d6e489c993634938788d597859e636be4c5219f4f3690119ba2f

# The system's root certificates, which the slim image leaves out: workerd, the runtime the tests
# run in, does not start without them.
RUN apt-get update \
    && apt-get install --yes --no-install-recommends ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# npm's downloads, kept in a volume between runs. The container runs as the host's user, who has
# no home directory here: npm and the tools it runs are given one.
ENV HOME=/npm/home \
    npm_config_cache=/npm/cache \
    npm_config_update_notifier=false
RUN mkdir /npm && chmod 1777 /npm

# The dependencies, in a volume of their own: the host's node_modules, if any, holds the binaries
# of another system.
RUN mkdir --parents /work/server/node_modules && chmod 1777 /work/server/node_modules

WORKDIR /work/server
