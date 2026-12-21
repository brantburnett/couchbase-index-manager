# The build and dependency stages run on the native build platform, so multi-platform builds
# never run Node.js under QEMU emulation (which can crash with SIGILL on arm64).
FROM --platform=$BUILDPLATFORM node:26 AS build

WORKDIR /app
COPY ["package*.json", "lerna.json", "./"]
COPY ["packages/couchbase-index-manager/package*.json", "./packages/couchbase-index-manager/"]
COPY ["packages/couchbase-index-manager-cli/package*.json", "./packages/couchbase-index-manager-cli/"]
# An extra CA bundle may optionally be supplied for builds behind a TLS-intercepting proxy:
#   docker build --secret id=ca_bundle,src=/path/to/ca-bundle.crt .
RUN --mount=type=secret,id=ca_bundle,required=false \
    if [ -f /run/secrets/ca_bundle ]; then export NODE_EXTRA_CA_CERTS=/run/secrets/ca_bundle; fi && \
    npm ci
COPY ./ ./
RUN npm run build

# Install dependencies for the target platform. Install scripts are skipped because they would run
# for the build platform; the Couchbase SDK resolves its native binary package at runtime.
FROM --platform=$BUILDPLATFORM node:26 AS deps
ARG TARGETARCH

WORKDIR /app
COPY ./ ./
RUN --mount=type=secret,id=ca_bundle,required=false \
    if [ -f /run/secrets/ca_bundle ]; then export NODE_EXTRA_CA_CERTS=/run/secrets/ca_bundle; fi && \
    case "$TARGETARCH" in amd64) NPM_CPU=x64 ;; *) NPM_CPU="$TARGETARCH" ;; esac && \
    npm ci --ignore-scripts --os=linux --libc=glibc --cpu="$NPM_CPU"
COPY --from=build /app/packages/couchbase-index-manager/dist ./packages/couchbase-index-manager/dist
COPY --from=build /app/packages/couchbase-index-manager-cli/dist ./packages/couchbase-index-manager-cli/dist

FROM node:26
LABEL maintainer=bburnett@centeredgesoftware.com
WORKDIR /app
COPY --from=deps /app ./

RUN ["ln", "-s", "/app/packages/couchbase-index-manager-cli/bin/couchbase-index-manager", "/bin/couchbase-index-manager"]
USER node
ENTRYPOINT ["/bin/couchbase-index-manager"]
