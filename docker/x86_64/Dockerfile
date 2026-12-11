# Glean built and tested on linux/amd64, following .github/workflows/ci.yml (job "ci", ghc 9.4.7, gcc).
# Stages: deps -> thrift -> gen -> hsdeps -> core -> schema -> build -> test (runs `make test`) -> runtime (deployable image).
# Departures from ci.yml: tests needing external indexers are off; glass, glean-clang, hie and lsp aren't built.
# Incremental (ownership) databases need x86_64: other architectures compile a stub in glean/rts/ownership.

FROM ubuntu:24.04 AS deps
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
ARG THREADS=4
RUN ./install_deps.sh --threads ${THREADS} --use-system-libs && rm -rf /tmp/fbcode_builder_getdeps-*
ENV LD_LIBRARY_PATH=/root/.hsthrift/lib PKG_CONFIG_PATH=/root/.hsthrift/lib/pkgconfig
RUN cabal update

# The long build is split into stages so CI can build (and cache) one per job.
FROM deps AS thrift
COPY . /glean-code
RUN make -C hsthrift setup-folly && make -C hsthrift setup-folly-version
ENV CABAL_CONFIG_FLAGS="-f-bundled-folly -f-hack-tests -f-python-tests -f-typescript-tests -f-dotnet-tests -f-rust-tests -f-clang-tests -f-flow-tests --index-state=2025-04-14T00:00:00Z"
ARG EXTRA_GHC_OPTS="-j2 +RTS -A128m -n2m -RTS"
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

FROM build AS test
RUN make test

FROM ubuntu:24.04 AS runtime
LABEL org.opencontainers.image.source="https://github.com/ps-unite/Glean"
LABEL org.opencontainers.image.licenses="BSD-3-Clause"
COPY --from=build /out/lib /opt/glean/lib
COPY --from=build /out/bin /opt/glean/bin
COPY --from=build /out/schema /opt/glean/schema
COPY LICENSE /opt/glean/LICENSE
ENV PATH=/opt/glean/bin:$PATH LD_LIBRARY_PATH=/opt/glean/lib GLEAN_SCHEMA=/opt/glean/schema/source
RUN glean --help >/dev/null && glean-server --help >/dev/null
WORKDIR /data
ENTRYPOINT ["glean"]
