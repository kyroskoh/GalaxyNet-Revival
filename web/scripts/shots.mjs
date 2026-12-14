// shots.mjs - one screenshot per services command, as a 2000s IRC client shows it.
//
//   npm run shots        (needs Chrome or Chromium: set CHROME_PATH if it is not found)
//
// Reads src/data/replies.json (written by test/commands_test.sh) and writes
// ../docs/screenshots/<command>.png and ../docs/SCREENSHOTS.md.
import { readFileSync, writeFileSync, mkdirSync, existsSync, rmSync } from "node:fs";
import { resolve, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import puppeteer from "puppeteer-core";

const here = dirname(fileURLToPath(import.meta.url));
const web = resolve(here, "..");
const outDir = resolve(web, "../docs/screenshots");
const { services, commands } = JSON.parse(readFileSync(resolve(web, "src/data/replies.json"), "utf8"));

const chrome = [process.env.CHROME_PATH, "/usr/bin/chromium", "/usr/bin/chromium-browser", "/usr/bin/google-chrome",
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"].find((p) => p && existsSync(p));
if (!chrome) {
  console.error("No Chrome found: set CHROME_PATH to a Chrome or Chromium binary.");
  process.exit(1);
}

const esc = (s) => s.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
const slug = (k) => k.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "");

/* one picture per recorded key: the first time it was recorded */
const seen = new Set();
const shots = commands.filter((c) => !seen.has(c.key) && seen.add(c.key));

const windowHtml = (c) => {
  const lines = [`<div class="l you">&lt;${esc(c.who)}&gt; <span class="cmd">/msg ${esc(c.to)} ${esc(c.send)}</span></div>`];
  for (const r of c.replies) {
    if (r.kind === "mode") lines.push(`<div class="l mode">* ${esc(r.text)}</div>`);
    else lines.push(`<div class="l notice">-${esc(r.from)}- ${esc(r.text)}</div>`);
  }
  if (!c.replies.length) lines.push(`<div class="l quiet">(no reply)</div>`);
  return `<section class="win" id="${slug(c.key)}">
  <div class="title"><span class="dot"></span>Status: ${esc(c.who)} on ${esc(services.replace(/^services\./, "irc."))}</div>
  <div class="body">${lines.join("")}</div>
</section>`;
};

const page = `<!doctype html><meta charset="utf-8"><style>
  body { margin: 0; padding: 16px; background: #c0c0c0; font: 14px/1.5 "Geist Mono", "DejaVu Sans Mono", ui-monospace, monospace; }
  .win { width: 860px; margin: 0 0 16px; background: #fff; border: 2px solid; border-color: #fff #404040 #404040 #fff; box-shadow: 1px 1px 0 #000; }
  .title { display: flex; align-items: center; gap: 8px; padding: 4px 8px; background: linear-gradient(90deg, #000080, #1084d0); color: #fff; font: 600 13px/1.4 system-ui, sans-serif; }
  .dot { width: 10px; height: 10px; border-radius: 50%; background: #e8862a; }
  .body { padding: 8px 10px 10px; white-space: pre-wrap; overflow-wrap: anywhere; }
  .you { color: #000; } .cmd { color: #00007f; }
  .notice { color: #7f0000; } .mode { color: #009300; } .quiet { color: #7f7f7f; }
</style><body>${shots.map(windowHtml).join("\n")}</body>`;

rmSync(outDir, { recursive: true, force: true });
mkdirSync(outDir, { recursive: true });
const browser = await puppeteer.launch({ executablePath: chrome, args: ["--no-sandbox"] });
const tab = await browser.newPage();
await tab.setViewport({ width: 900, height: 800, deviceScaleFactor: 1 });
await tab.setContent(page, { waitUntil: "load" });
for (const c of shots) {
  const el = await tab.$(`#${slug(c.key)}`);
  await el.screenshot({ path: resolve(outDir, `${slug(c.key)}.png`) });
}
await browser.close();

/* the index page */
const groups = { NS: "NS, nickname services", Q: "Q, channel services", MS: "MS, memo services", NOVA: "NOVA, channel registration" };
let md = `# Services screenshots

What every Q, NS, MS and NOVA command looks like, recorded on a running network by
[test/commands_test.sh](../test/commands_test.sh) and drawn by [web/scripts/shots.mjs](../web/scripts/shots.mjs).
The nicks (Mei, Wei, Ling ...) and channels are samples; the replies are services' own. See the
[command reference](../README.md#command-reference) for what each command does.

| Service | Screenshots |
|---|---|
${Object.entries(groups).map(([k, v]) => `| [${v}](#${slug(v)}) | ${shots.filter((c) => c.key.split(" ")[0].replace(/\d+$/, "") === k).length} |`).join("\n")}
`;
for (const [k, v] of Object.entries(groups)) {
  md += `\n## ${v}\n`;
  for (const c of shots.filter((s) => s.key.split(" ")[0].replace(/\d+$/, "") === k)) {
    md += `\n**${c.key}:** \`/msg ${c.to} ${c.send}\`\n\n![${c.key}](screenshots/${slug(c.key)}.png)\n`;
  }
}
writeFileSync(resolve(web, "../docs/SCREENSHOTS.md"), md);
console.log(`${shots.length} screenshots in docs/screenshots/, index in docs/SCREENSHOTS.md`);
