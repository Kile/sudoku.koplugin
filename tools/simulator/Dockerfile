FROM debian:trixie-slim
RUN apt-get update && apt-get install -y --no-install-recommends \
    xvfb x11vnc novnc websockify libsdl3-0 ca-certificates && rm -rf /var/lib/apt/lists/*
