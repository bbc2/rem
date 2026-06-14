FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y binutils bash && rm -rf /var/lib/apt/lists/*
WORKDIR /build
