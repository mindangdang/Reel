FROM node:24-bookworm-slim AS runtime
WORKDIR /app
ENV NODE_ENV=production PORT=8080
USER node
EXPOSE 8080
HEALTHCHECK --interval=15s --timeout=4s --start-period=60s --retries=3 CMD ["node","-e","fetch('http://127.0.0.1:'+process.env.PORT+'/healthz').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"]

FROM runtime AS worker
COPY lifecycle-worker-run.mjs worker-transport.mjs worker-delivery.mjs worker-heartbeat.mjs ./
COPY reservation-worker.ts payment-refund-worker.ts local-fake-provider.mjs payment-provider.ts ./
CMD ["node","lifecycle-worker-run.mjs","--loop"]

FROM runtime AS console
COPY operations.ts ./
COPY console/ ./console/
CMD ["node","console/server.mjs"]
