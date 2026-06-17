# Pins deno + GNU time + curl so the repro runs with only Docker on the host.
FROM denoland/deno:debian-2.8.2

# repro.sh shells out to GNU `time` (for "Maximum resident set size") and curl.
USER root
RUN apt-get update \
  && apt-get install -y --no-install-recommends time curl ca-certificates \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /repro
COPY deno.json main.ts repro.sh ./

# Default: run all three cases. Override with e.g. `docker run ... 1` for one case.
ENTRYPOINT ["bash", "repro.sh"]
