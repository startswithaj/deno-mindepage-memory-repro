import { sql } from "drizzle-orm";

const mb = () => Math.round(Deno.memoryUsage().rss / 1024 / 1024);
console.log(`rss_after_import_mb=${mb()} (sql=${typeof sql})`);

// RSS keeps climbing for a few seconds after import, so stay alive and log it,
// then exit. GNU time's "Maximum resident set size" captures the real peak.
let n = 0;
const timer = setInterval(() => {
  console.log(`rss_mb=${mb()}`);
  if (++n >= 6) clearInterval(timer);
}, 1000);
