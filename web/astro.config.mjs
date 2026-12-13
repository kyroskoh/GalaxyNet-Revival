// @ts-check
import { defineConfig } from "astro/config";
import { readFileSync, existsSync } from "node:fs";
import { resolve } from "node:path";

/*
 * SITE_URL and SITE_BASE decide where the site lives:
 *   GitHub Pages (project site): SITE_URL=https://kyroskoh.github.io SITE_BASE=/GalaxyNet-Revival
 *   your own domain:             SITE_URL=https://www.galaxynet.org  SITE_BASE=/
 * Taken from the environment first (the GitHub Pages workflow sets both), then
 * from the project's .env (or GALAXYNET_ENV), then none and /.
 */
/** @param {string} key */
function fromEnvFile(key) {
  const file = resolve(process.cwd(), "..", process.env.GALAXYNET_ENV || ".env");
  if (!existsSync(file)) return "";
  const line = readFileSync(file, "utf8").split(/\r?\n/).find((l) => l.startsWith(`${key}=`));
  return line ? line.slice(key.length + 1).trim().replace(/^["']|["']$/g, "") : "";
}
const site = process.env.SITE_URL || fromEnvFile("SITE_URL") || undefined;
const base = process.env.SITE_BASE || fromEnvFile("SITE_BASE") || "/";

export default defineConfig({
  site,
  base,
  trailingSlash: "ignore",
  build: { format: "directory" },
});
