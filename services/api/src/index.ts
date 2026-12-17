import { assertBootConfig, config, googleConfigured } from "./config.ts";
import { buildApp } from "./http.ts";
import { createServices } from "./services.ts";

assertBootConfig();

const services = createServices();
const app = buildApp(services);

if (!config.disableWorkers) {
  services.jobs.start(config.jobTickMs);
  if (googleConfigured()) {
    // Push notifications do most of the work; this sweep is what makes a
    // missed ping, an expired channel or a server restart harmless.
    setInterval(() => services.google.pollAll(), config.calendarPollMs);
    services.google.pollAll();
  }
}

const server = Bun.serve({
  port: config.port,
  maxRequestBodySize: 30 * 1024 * 1024,
  fetch: app.fetch,
});

console.log(`Spindle API on ${server.url} (public ${config.publicUrl}); Google ${googleConfigured() ? "on" : "off"}`);

for (const signal of ["SIGINT", "SIGTERM"] as const) {
  process.on(signal, () => {
    services.jobs.stop();
    server.stop();
    services.db.close();
    process.exit(0);
  });
}
