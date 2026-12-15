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
const NETWORK_DOMAIN = or("NETWORK_DOMAIN", "galaxynet.cc");
const WEBSITE_URL = or("WEBSITE_URL", `www.${NETWORK_DOMAIN}`);

const ids = (k: string, d: string) =>
  or(k, d).split(",").map((s) => s.trim()).filter(Boolean);
const upper = (id: string) => id.toUpperCase().replace(/[-.]/g, "_");

export interface Server {
  id: string;
  name: string;
  region: string;
  location: string;
  /** "lat,lon" from SERVER_<ID>_COORDS, for the server map; empty = by location (src/data/places.json) */
  coords: string;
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
    location: env(`SERVER_${upper(id)}_LOCATION`) || env("NETWORK_LOCATION") || "Singapore",
    coords: env(`SERVER_${upper(id)}_COORDS`),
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
  services2: or("SERVICES2_NAME", `services2.${NETWORK_DOMAIN}`),
  /** where the services servers run, for the server map (empty: not on it) */
  servicesLocation: env("SERVICES_LOCATION"),
  services2Location: env("SERVICES2_LOCATION"),
  helpChannel: or("HELP_CHANNEL", "#Cservice"),
  abuseChannel: or("ABUSE_CHANNEL", "#Outerlimits"),
  spamChannel: or("SPAM_CHANNEL", "#Spam"),
  schoolChannel: or("SCHOOL_CHANNEL", "#GalaxySchool"),
  helpersRecruiting: /^(yes|true|on|1)$/i.test(env("HELPERS_RECRUITING")),
  adminEmail: or("ADMIN_EMAIL", `admin@${NETWORK_DOMAIN}`),
  cserviceEmail: or("CSERVICE_EMAIL", `cservice@${NETWORK_DOMAIN}`),
  website: WEBSITE_URL,
  nickExpireDays: days(or("NICK_EXPIRE", "90d")),
  /** the twins (Q2, NS2 ...) that answer like their bots; empty when SERVICES_TWINS is empty */
  twins: (process.env.SERVICES_TWINS ?? fileEnv.SERVICES_TWINS ?? "NS Q MS NOVA").split(/\s+/).filter(Boolean)
    .map((b) => b + or("SERVICES_TWIN_SUFFIX", "2")),
  supporters: 6,
  plainPort: 6667,
  tlsPort: 6697,
  /** the web chat (webchat/), or "" when there is none */
  webchat: env("WEBCHAT_HOST") ? `https://${env("WEBCHAT_HOST")}/` : "",
  /** a certificate clients trust by themselves (Let's Encrypt or another public CA) */
  certTrusted: /^(acme|external)$/i.test(env("CERT_MODE")),
  leaves: ids("LEAVES", "sg1,sg2").map((id) => server(id, "leaf")),
  hubs: ids("HUBS", "hub").map((id) => server(id, "hub")),
};

export type Net = typeof net;

/*
 * Branding: how the website looks and what it calls itself, from the
 * "Website branding" section of .env. Every value is optional.
 */
const hex = (v: string) => (/^#?[0-9a-f]{6}$/i.test(v) ? (v.startsWith("#") ? v : `#${v}`) : "");
const channel = (c: number) => { const s = c / 255; return s <= 0.03928 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4; };
/** relative luminance of #rrggbb (WCAG) */
export const luminance = (h: string) => {
  const n = parseInt(h.slice(1), 16);
  return 0.2126 * channel((n >> 16) & 255) + 0.7152 * channel((n >> 8) & 255) + 0.0722 * channel(n & 255);
};
export const contrast = (a: string, b: string) => {
  const [x, y] = [luminance(a), luminance(b)].sort((p, q) => q - p);
  return (x + 0.05) / (y + 0.05);
};

const PAGE = "#0e0a08"; /* the page background (tokens.css --color-paper) */
const accent = hex(env("SITE_ACCENT"));
if (accent && contrast(accent, PAGE) < 4.5)
  console.warn(`[branding] SITE_ACCENT ${accent} has ${contrast(accent, PAGE).toFixed(2)}:1 contrast on the page; 4.5:1 or more reads better.`);

const font = env("SITE_HEADING_FONT");

export const brand = {
  /** the wordmark and page titles */
  name: or("SITE_NAME", NETWORK_NAME),
  /** an image to show instead of the wordmark: a path under web/public/ (e.g. /logo.svg) or a full URL */
  logo: env("SITE_LOGO"),
  favicon: or("SITE_FAVICON", "/favicon.svg"),
  tagline: or("SITE_TAGLINE", `${or("NETWORK_LOCATION", "Singapore")}’s IRC network, back online.`),
  lead: or("SITE_LEAD", "Open mIRC, type one line, and Q, NS and NOVA answer."),
  description: env("SITE_DESCRIPTION"),
  /** #rrggbb; the text on accent buttons is picked dark or light to stay readable */
  accent,
  accentInk: accent ? (contrast(accent, "#000000") >= contrast(accent, "#ffffff") ? "#140f0d" : "#ffffff") : "",
  /** a heading font family, and the stylesheet that loads it; "none" uses the system serif */
  headingFont: font === "none" ? "" : font || "Boska",
  headingFontCss: font === "none" ? "" : or("SITE_HEADING_FONT_CSS", font ? "" : "https://api.fontshare.com/v2/css?f[]=boska@500&display=swap"),
  footerNote: env("SITE_FOOTER_NOTE"),
  /** link to the source code in the footer; "none" hides it */
};
