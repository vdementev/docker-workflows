# Fixture for kit/tests/docker.sh. Build context is kit/:
#   docker buildx build -f kit/tests/fixture/Dockerfile --target <target> --build-arg UARCH=<uarch> kit
ARG WOLFI_BASE=cgr.dev/chainguard/wolfi-base:latest@sha256:dc17cfca41dcfd5aad6efab3e3c74708112ceef2f53f08fb09c9e5db8cb55127

FROM ${WOLFI_BASE} AS build
ARG UARCH=baseline
ENV GCC_SPEC_FILE=no-hardening.spec COMPILER=gcc
RUN apk add --no-cache build-base bash
COPY arch.sh cflags.sh isa-gate-x86-64-v3.c /kit/
COPY tests/fixture/hello.c /src/hello.c
RUN set -eux; \
    mkdir -p /out; \
    LD="$(/kit/cflags.sh "$UARCH" ld)"; \
    if [ "$(/kit/arch.sh)" = amd64 ] && [ "$UARCH" = v3 ]; then \
      gcc $(/kit/cflags.sh baseline c) -DISA_GATE_IMAGE='"kit-fixture"' -c /kit/isa-gate-x86-64-v3.c -o /tmp/gate.o; \
      gcc $(/kit/cflags.sh "$UARCH" c) /src/hello.c /tmp/gate.o $LD -o /out/hello; \
    else \
      gcc $(/kit/cflags.sh "$UARCH" c) /src/hello.c $LD -o /out/hello; \
    fi

FROM ${WOLFI_BASE} AS build-bad
ENV GCC_SPEC_FILE=no-hardening.spec
RUN apk add --no-cache build-base
COPY tests/fixture/hello.c /src/hello.c
RUN mkdir -p /out && gcc -O2 -fcf-protection=none -no-pie -Wl,-z,norelro /src/hello.c -o /out/hello

FROM ${WOLFI_BASE} AS good
COPY --from=build /out/hello /usr/local/bin/hello
COPY harden.sh /tmp/harden.sh
RUN sh /tmp/harden.sh

FROM ${WOLFI_BASE} AS bad
COPY --from=build-bad /out/hello /usr/local/bin/hello
COPY harden.sh /tmp/harden.sh
RUN sh /tmp/harden.sh

FROM ${WOLFI_BASE} AS pkg-only
RUN apk add --no-cache curl
COPY harden.sh /tmp/harden.sh
RUN sh /tmp/harden.sh

FROM good AS suid
RUN chmod u+s /usr/local/bin/hello

# Cross-built arm64 files for the landing-pad audit; also the aarch64 disassembler of docker.sh.
FROM ${WOLFI_BASE} AS a64-tools
RUN apk add --no-cache clang llvm llvm-lld
COPY tests/fixture/a64.c /src/a64.c
RUN set -eux; \
    mkdir -p /out/nopads /out/pads /out/data; \
    flags="--target=aarch64-linux-gnu -O2 -ffreestanding -nostdlib -fuse-ld=lld -s -Wl,-z,relro,-z,now,-z,noexecstack"; \
    clang $flags -fPIE -static-pie -mbranch-protection=none /src/a64.c -o /out/nopads/a64; \
    clang $flags -fPIE -static-pie -mbranch-protection=standard /src/a64.c -o /out/pads/a64; \
    clang $flags -shared -fPIC -DDATA /src/a64.c -o /out/data/a64.so

FROM ${WOLFI_BASE} AS a64
COPY --from=a64-tools /out/ /usr/local/a64/
