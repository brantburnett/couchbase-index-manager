FROM node:26 AS build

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

FROM node:26
LABEL maintainer=bburnett@centeredgesoftware.com
WORKDIR /app
COPY --from=build /app ./

RUN ["ln", "-s", "/app/packages/couchbase-index-manager-cli/bin/couchbase-index-manager", "/bin/couchbase-index-manager"]
USER node
ENTRYPOINT ["/bin/couchbase-index-manager"]
