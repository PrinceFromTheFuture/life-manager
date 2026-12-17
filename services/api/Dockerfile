# Build context is the repository root, so the shared contracts come along.
FROM oven/bun:1.3.14-slim

# DejaVu covers Hebrew, for the generated records sent to the accountant.
RUN apt-get update \
    && apt-get install -y --no-install-recommends fonts-dejavu-core ca-certificates \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY packages/contracts ./packages/contracts
COPY services/api/package.json services/api/bun.lock ./services/api/
WORKDIR /app/services/api
RUN bun install --frozen-lockfile --production
COPY services/api/src ./src

ENV PORT=8080 SPINDLE_DATA_DIR=/data NODE_ENV=production
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --retries=3 CMD bun -e "fetch('http://127.0.0.1:8080/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"
CMD ["bun", "src/index.ts"]
