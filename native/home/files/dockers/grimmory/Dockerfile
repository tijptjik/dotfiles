# Build only the application jar. Keep Si's v3.5.1 runtime and entrypoint.
FROM alpine:3.23 AS source
WORKDIR /src
ADD https://github.com/grimmory-tools/grimmory.git#dfbf7566a6b76243b12ea05ee05bd1db75e1da2a .
COPY shelf-ownership.patch /tmp/
RUN apk add --no-cache patch && patch -p1 < /tmp/shelf-ownership.patch

FROM --platform=$BUILDPLATFORM node:24-alpine AS frontend
WORKDIR /src
RUN npm install --ignore-scripts -g pnpm@11.19.0
COPY --from=source /src/package.json /src/pnpm-lock.yaml /src/pnpm-workspace.yaml ./
COPY --from=source /src/tools/release/package.json tools/release/
COPY --from=source /src/frontend/package.json frontend/
RUN pnpm install --frozen-lockfile --ignore-scripts
COPY --from=source /src/frontend frontend/
ENV CI=1 NG_CLI_ANALYTICS=false
RUN pnpm -C frontend run test --include='**/shelf-assigner.component.spec.ts' && \
    pnpm -C frontend run build:prod

FROM --platform=$BUILDPLATFORM gradle:9.5.1-jdk25-alpine AS backend
ARG TARGETARCH
ENV APP_VERSION=v3.5.1
WORKDIR /src/backend
COPY --from=source /src/LICENSE /src/NOTICE /src/
COPY --from=source /src/backend ./
COPY --from=frontend /src/frontend/dist/grimmory/browser /tmp/frontend-dist
RUN ./gradlew --no-daemon -PfrontendDistDir=/tmp/frontend-dist test \
    --tests org.booklore.service.book.BookUpdateServiceTest bootJar && \
    cp build/libs/backend-3.5.1.jar /tmp/app.jar

FROM grimmory/grimmory@sha256:678d8e8af92f3587d4cfae28ffbe44854105ea56fed6b9590fc56b454f512585
COPY --from=backend /tmp/app.jar /app/app.jar
