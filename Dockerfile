FROM rust:1.100.1-slim@sha256:391b75c3f92c9be38199a8c5b93a4e05394f1b33e288aac99f327706f918a578 AS builder

ARG TARGETARCH

# musl-tools: static C toolchain (aws-lc-rs, the TLS crypto backend, is C).
# ca-certificates: copied into the final image so TLS to googleapis.com works.
RUN apt-get update && apt-get install -y --no-install-recommends musl-tools ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# Set Rust target based on Docker target architecture
RUN if [ "$TARGETARCH" = "arm64" ]; then \
      echo "aarch64-unknown-linux-musl" > /rust-target; \
    else \
      echo "x86_64-unknown-linux-musl" > /rust-target; \
    fi && \
    rustup target add $(cat /rust-target)

# cargo-auditable embeds the dependency tree (crate names and versions) in the
# binary, so vulnerability scanners and SBOM tools can see what was compiled
# into it even though the final image has no package database. It is built
# from the versions locked in tools/Cargo.lock.
COPY tools tools
RUN cargo build --release --locked --manifest-path tools/Cargo.toml -p cargo-auditable --bin cargo-auditable && \
    cp tools/target/release/cargo-auditable /usr/local/cargo/bin/

WORKDIR /app

# Cache dependency build
COPY Cargo.toml Cargo.lock ./
RUN mkdir src && echo "fn main() {}" > src/main.rs && touch src/lib.rs
RUN cargo auditable build --release --locked --target $(cat /rust-target)
RUN rm -rf src

# Build the actual application
COPY src ./src
RUN touch src/main.rs src/lib.rs && cargo auditable build --release --locked --target $(cat /rust-target) && \
    cp target/$(cat /rust-target)/release/gcp-fetch-secret /gcp-fetch-secret-bin

FROM scratch
COPY --from=builder /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=builder /gcp-fetch-secret-bin /gcp-fetch-secret
ENTRYPOINT ["/gcp-fetch-secret"]
