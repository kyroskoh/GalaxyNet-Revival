/*
 * The network's settings, read at build time from the same files the IRC
 * servers use: .env (or GALAXYNET_ENV) in the project root, with the defaults
 * of scripts/network-defaults.sh and the server list of scripts/topology.sh.
 * Only public settings are read: secrets/ is never opened.
 */
import { readFileSync, existsSync } from "node:fs";
import { resolve } from "node:path";

const root = resolve(process.cwd(), "..");

function parseEnv(file: string): Record<string, string> {
  const out: Record<string, string> = {};
  if (!existsSync(file)) return out;
  for (const raw of readFileSync(file, "utf8").split(/\r?\n/)) {
    const line = raw.trim();
    if (!line || line.startsWith("#")) continue;
    const m = line.match(/^([A-Z0-9_]+)=(.*)$/);
    if (!m) continue;
    let v = m[2].trim();
    if ((v.startsWith('"') && v.endsWith('"')) || (v.startsWith("'") && v.endsWith("'"))) v = v.slice(1, -1);
    out[m[1]] = v;
  }
  return out;
}

const fileEnv = parseEnv(resolve(root, process.env.GALAXYNET_ENV || ".env"));
/* a value set in the build's own environment wins, as in docker compose */
const env = (k: string): string => (process.env[k] ?? fileEnv[k] ?? "").trim();
const or = (k: string, d: string): string => env(k) || d;

const NETWORK_NAME = or("NETWORK_NAME", "GalaxyNet");
const NETWORK_DOMAIN = or("NETWORK_DOMAIN", "galaxynet.org");
const WEBSITE_URL = or("WEBSITE_URL", `www.${NETWORK_DOMAIN}`);

const ids = (k: string, d: string) =>
  or(k, d).split(",").map((s) => s.trim()).filter(Boolean);
const upper = (id: string) => id.toUpperCase().replace(/[-.]/g, "_");

export interface Server {
  id: string;
  name: string;
  region: string;
  role: "hub" | "leaf";
}

const server = (id: string, role: Server["role"]): Server => {
  const n = id.match(/^sg(\d+)$/)?.[1];
  const legacy = role === "hub" ? env("HUB_NAME") : n ? env(`LEAF${n}_NAME`) : "";
  return {
    id,
    role,
    name: env(`SERVER_${upper(id)}_NAME`) || legacy || `${id}.${NETWORK_DOMAIN}`,
    region: env(`SERVER_${upper(id)}_REGION`),
  };
};

const days = (spec: string): number | null => {
  const m = spec.match(/^(\d+)\s*([smhdwy]?)$/);
  if (!m) return null;
  const n = Number(m[1]);
  const per: Record<string, number> = { s: 1 / 86400, m: 1 / 1440, h: 1 / 24, d: 1, w: 7, y: 365, "": 1 / 86400 };
  return n === 0 ? 0 : Math.round(n * per[m[2]]);
};

export const net = {
  name: NETWORK_NAME,
  domain: NETWORK_DOMAIN,
  location: or("NETWORK_LOCATION", "Singapore"),
  irc: or("IRC_HOSTNAME", `irc.${NETWORK_DOMAIN}`),
  services: or("SERVICES_NAME", `services.${NETWORK_DOMAIN}`),
  helpChannel: or("HELP_CHANNEL", "#Cservice"),
  abuseChannel: or("ABUSE_CHANNEL", "#Outerlimits"),
  spamChannel: or("SPAM_CHANNEL", "#Spam"),
  schoolChannel: or("SCHOOL_CHANNEL", "#GalaxySchool"),
  helpersRecruiting: /^(yes|true|on|1)$/i.test(env("HELPERS_RECRUITING")),
  adminEmail: or("ADMIN_EMAIL", `admin@${NETWORK_DOMAIN}`),
  cserviceEmail: or("CSERVICE_EMAIL", `cservice@${NETWORK_DOMAIN}`),
  website: WEBSITE_URL,
  nickExpireDays: days(or("NICK_EXPIRE", "90d")),
  supporters: 6,
  plainPort: 6667,
  tlsPort: 6697,
  leaves: ids("LEAVES", "sg1,sg2").map((id) => server(id, "leaf")),
  hubs: ids("HUBS", "hub").map((id) => server(id, "hub")),
};

export type Net = typeof net;
