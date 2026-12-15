/* The guides collection with its titles and leads, in the order of src/lib/guide-list.mjs. */
import { getCollection } from "astro:content";
import { guides as list } from "./guide-list.mjs";
import { opsPassword } from "./protect";
import { rewriteLinks } from "./guide-links";

export interface Guide { slug: string; file: string; group: string; protected?: boolean; title: string; lead: string; html: string }

const plain = (md: string) => md.replace(/!?\[([^\]]*)\]\([^)]*\)/g, "$1").replace(/[`*_]/g, "").trim();

export async function allGuides(): Promise<Guide[]> {
  const entries = await getCollection("guides");
  const base = import.meta.env.BASE_URL.replace(/\/$/, "");
  const shown = list.filter((g) => !(g.protected && !opsPassword())); // no password: runbooks are not published
  // each document's title (its first heading), to name it instead of its file
  const titles: Record<string, string> = {};
  for (const g of list) {
    const body = entries.find((x) => x.id === g.slug)?.body ?? "";
    titles[g.file] = (body.match(/^#\s+(.+)$/m)?.[1] ?? g.slug).trim();
  }
  // "OPERS.md", "docs/MAINTENANCE.md" in the text: the page's name
  const named = (text: string) => list.reduce((t, g) => t.replace(new RegExp(`(?:\\.\\./|docs/)?\\b${g.file.split("/").pop()!.replace(".", "\\.")}\\b`, "g"), titles[g.file]), text);
  const out: Guide[] = [];
  for (const g of shown) {
    const e = entries.find((x) => x.id === g.slug);
    if (!e) continue;
    const body = e.body ?? "";
    // the lead: the first paragraph after the title, shown under the heading instead of in the text
    const para = body.replace(/^#\s+.+$/m, "").split(/\n\s*\n/).map((p) => p.trim()).find((p) => p && !/^[#|`>*\-<!]/.test(p)) ?? "";
    let html = (e.rendered?.html ?? "").replace(/<h1[^>]*>[\s\S]*?<\/h1>/, "");
    if (para) html = html.replace(/^\s*<p>[\s\S]*?<\/p>/, "");
    html = named(rewriteLinks(html, g.file, base));
    out.push({ ...g, title: titles[g.file], lead: named(plain(para)), html });
  }
  return out;
}
