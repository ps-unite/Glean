# syntax=docker/dockerfile:1
# (A current frontend, for COPY --exclude and --parents: they keep test data out of the Haskell stages' cache keys.)
# Glean built and tested on linux/amd64, following .github/workflows/ci.yml (job "ci", ghc 9.4.7, gcc).
# Stages: deps -> thrift -> gen -> hsdeps -> core -> schema -> build -> test (runs `make test`) -> runtime (deployable image).
# `indexers` (SCIP indexers and scip-to-glean) builds independently from the pinned ubuntu:24.04; `test` and `runtime` copy from it,
# so changing an indexer pin doesn't invalidate the Haskell stages.
# Departures from ci.yml: hack, rust, clang and flow tests are off (their indexers aren't installed); glass, glean-clang,
# hie and lsp aren't built as targets.
# Incremental (ownership) databases need x86_64: other architectures compile a stub in glean/rts/ownership.

# Pinned by digest so a new ubuntu:24.04 push doesn't invalidate every cached layer. Update the pin by hand.
ARG UBUNTU=ubuntu:24.04@sha256:168a88cc61bdd95c8f871e3903d4e0a525e340c2b28a70dadd6d1503ecc7c391

FROM ${UBUNTU} AS deps
ENV DEBIAN_FRONTEND=noninteractive LANG=en_US.UTF-8
RUN apt-get update && apt-get install -y curl locales \
 && locale-gen en_US.UTF-8 && update-locale LANG=en_US.UTF-8
ARG GHC=9.4.7
RUN curl --proto '=https' --tlsv1.2 -sSf https://downloads.haskell.org/~ghcup/x86_64-linux-ghcup -o /usr/local/bin/ghcup \
 && chmod +x /usr/local/bin/ghcup \
 && apt-get install -y build-essential libgmp-dev libnuma-dev \
 && ghcup install cabal 3.10 --set && ghcup install ghc ${GHC} --set
ENV PATH=/root/.ghcup/bin:/root/.hsthrift/bin:$PATH
RUN apt-get install -y cmake libboost-all-dev
RUN apt-get install -y git ninja-build \
    libaio-dev libbz2-dev libdouble-conversion-dev libdwarf-dev libgoogle-glog-dev libiberty-dev libjemalloc-dev \
    liblzma-dev liblz4-dev libsnappy-dev libsodium-dev libssl-dev libunwind-dev libzstd-dev libfast-float-dev librocksdb-dev
RUN apt-get install -y m4 wget pkg-config rsync libgmock-dev libpcre3-dev libtinfo-dev libxxhash-dev squashfs-tools
WORKDIR /glean-code
# install_deps.sh clones hsthrift (unpinned, as upstream CI does) and generates glean.cabal.
COPY install_deps.sh Makefile glean.cabal.in cabal.project LICENSE /glean-code/
COPY mk /glean-code/mk
ARG THREADS=8
RUN ./install_deps.sh --threads ${THREADS} --use-system-libs && rm -rf /tmp/fbcode_builder_getdeps-*
ENV LD_LIBRARY_PATH=/root/.hsthrift/lib PKG_CONFIG_PATH=/root/.hsthrift/lib/pkgconfig
# Fetch the Hackage index outside /glean-code: cabal.project lists packages that aren't copied in yet.
RUN cd /tmp && cabal update

# The long build is split into stages so CI can build (and cache) one per job.
FROM deps AS thrift
# Test-case data is only read by `make test`, so it's copied in the test stage: changing it doesn't rebuild the Haskell stages.
COPY --exclude=glean/lang/*/tests/cases --exclude=glean/lang/codemarkup/tests/*/cases --exclude=glean/tools/derive/test/cases \
     . /glean-code
RUN make -C hsthrift setup-folly && make -C hsthrift setup-folly-version
# One value for every stage, `make test` included. The test flags only toggle `buildable` on test suites, but they're part
# of cabal's configuration, so changing them between stages would reconfigure (and risk rebuilding) the glean package.
# python, typescript and dotnet tests default on; go-tests defaults off and is turned on here.
ENV CABAL_CONFIG_FLAGS="-f-bundled-folly -f-hack-tests -f-rust-tests -f-clang-tests -f-flow-tests -fgo-tests --index-state=2025-04-14T00:00:00Z"
# Parallel C++ builds (upstream uses -j$(nproc)).
ENV MAKEFLAGS=-j8
ARG EXTRA_GHC_OPTS="-j4 +RTS -A128m -n2m -RTS"
ENV EXTRA_GHC_OPTS=${EXTRA_GHC_OPTS}
RUN make thrift

FROM thrift AS gen
RUN make gen-bytecode gen-schema thrift-schema-hs

# Checkpoints inside the Haskell build. Each stage is one layer that CI exports to the
# registry cache as soon as it finishes, so a dead runner only loses the stage in progress.
# `cabal-make` runs cabal exactly as the Makefile's $(CABAL) does, so build hashes match.
COPY docker/x86_64/cabal-make.sh /usr/local/bin/cabal-make

FROM gen AS hsdeps
RUN make cxx-libraries
RUN cabal-make build --only-dependencies glean glean-server glean-hyperlink

FROM hsdeps AS core
RUN cabal-make build glean:lib:core

FROM core AS schema
RUN cabal-make build glean:lib:schema

FROM schema AS build
RUN make
RUN mkdir -p /out/bin /out/lib \
 && cp "$(cabal -v0 list-bin $CABAL_CONFIG_FLAGS exe:glean)" "$(cabal -v0 list-bin $CABAL_CONFIG_FLAGS exe:glean-server)" /out/bin/ \
 && ldd /out/bin/glean /out/bin/glean-server | awk '/=> \//{print $3}' | sort -u \
    | grep -v -E '/(libc|libm|libpthread|libdl|librt|ld-linux[^/]*)\.so' | xargs -I{} cp -L {} /out/lib/ \
 && cp -r glean/schema /out/schema

# SCIP indexers at upstream ci.yml's versions, plus scip-to-glean. Upstream leaves scip-python and scip-go unpinned;
# they're pinned here to the latest releases on 2026-12-11.
FROM ${UBUNTU} AS indexers
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y curl ca-certificates xz-utils git build-essential libicu74
ARG NODE_VERSION=20.20.2
RUN mkdir -p /opt/node /opt/indexers/bin \
 && curl -fsSL https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-x64.tar.xz | tar -xJ -C /opt/node --strip-components=1
ENV PATH=/opt/indexers/bin:/opt/node/bin:/opt/dotnet:/usr/local/go/bin:$PATH
ARG SCIP_PYTHON_VERSION=0.6.8
ARG SCIP_TYPESCRIPT_VERSION=0.3.15
RUN npm install -g @sourcegraph/scip-python@${SCIP_PYTHON_VERSION} @sourcegraph/scip-typescript@${SCIP_TYPESCRIPT_VERSION}
# scip-dotnet 0.2.16 and later need .NET 8; upstream pins 0.2.14 on .NET 7.
ARG DOTNET_SDK_VERSION=7.0.410
ARG SCIP_DOTNET_VERSION=0.2.14
ENV DOTNET_ROOT=/opt/dotnet DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1
RUN curl -fsSL https://dot.net/v1/dotnet-install.sh -o /tmp/dotnet-install.sh \
 && bash /tmp/dotnet-install.sh --version ${DOTNET_SDK_VERSION} --install-dir /opt/dotnet && rm /tmp/dotnet-install.sh \
 && dotnet tool install --tool-path /opt/indexers/bin scip-dotnet --version ${SCIP_DOTNET_VERSION}
ARG GO_VERSION=1.27.5
ARG SCIP_GO_VERSION=v0.2.10
RUN curl -fsSL https://go.dev/dl/go${GO_VERSION}.linux-amd64.tar.gz | tar -xz -C /usr/local \
 && GOBIN=/opt/indexers/bin go install github.com/scip-code/scip-go/cmd/scip-go@${SCIP_GO_VERSION} \
 && rm -rf /root/go /root/.cache/go-build
COPY glean/lang/scip/indexer/scip_to_glean /src/scip_to_glean
RUN curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal --default-toolchain stable \
 && . /root/.cargo/env && cd /src/scip_to_glean && cargo build --release \
 && cp target/release/scip-to-glean /opt/indexers/bin/

# Seccomp: upstream runs its CI container with seccomp=unconfined, which `docker build` can't do. If tests fail on
# blocked syscalls, the fallback is to build this stage without the RUN below and run the tests in a container:
#   docker run --security-opt seccomp=unconfined <test image> make test
FROM build AS test
# Runtime needs of the indexers: python for scip-python, libicu for .NET.
RUN apt-get update && apt-get install -y python3 python3-pip libicu74
COPY --from=indexers /opt/node /opt/node
COPY --from=indexers /opt/dotnet /opt/dotnet
COPY --from=indexers /usr/local/go /usr/local/go
COPY --from=indexers /opt/indexers /opt/indexers
# The SCIP snapshot tests call scip-to-glean by its in-tree cargo path, which the dockerignore leaves out.
COPY --from=indexers /opt/indexers/bin/scip-to-glean /glean-code/glean/lang/scip/indexer/scip_to_glean/target/release/scip-to-glean
ENV PATH=/opt/indexers/bin:/opt/node/bin:/opt/dotnet:/usr/local/go/bin:$PATH \
    DOTNET_ROOT=/opt/dotnet DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1
RUN node --version && dotnet --list-sdks && go version \
 && which scip-python scip-typescript scip-dotnet scip-go scip-to-glean
COPY --parents glean/lang/*/tests/cases glean/lang/codemarkup/tests/*/cases glean/tools/derive/test/cases /glean-code/
RUN make test

FROM ${UBUNTU} AS runtime
LABEL org.opencontainers.image.source="https://github.com/ps-unite/Glean"
LABEL org.opencontainers.image.licenses="BSD-3-Clause"
COPY --from=build /out/lib /opt/glean/lib
COPY --from=build /out/bin /opt/glean/bin
COPY --from=indexers /opt/indexers/bin/scip-to-glean /opt/glean/bin/scip-to-glean
# Glean's default schema location is $datadir/glean/schema/source, and Cabal reads $datadir from glean_datadir.
COPY --from=build /out/schema /opt/glean/glean/schema
COPY LICENSE /opt/glean/LICENSE
ENV PATH=/opt/glean/bin:$PATH LD_LIBRARY_PATH=/opt/glean/lib glean_datadir=/opt/glean
# Smoke test. glean-server has no --help: given any arguments it starts serving. So start it and require that it's
# still running after 15 seconds (timeout exits 124); a missing library or schema makes it exit sooner.
RUN glean --help >/dev/null && mkdir -p /tmp/smoke-db \
 && { timeout 15 glean-server --db-root=/tmp/smoke-db --port=12345; test $? -eq 124; } \
 && rm -rf /tmp/smoke-db
WORKDIR /data
ENTRYPOINT ["glean"]
