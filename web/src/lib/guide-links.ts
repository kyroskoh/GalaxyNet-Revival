/*
 * Links in a published guide: a link to another document in src/lib/guide-list.mjs
 * becomes a link to its page (/guides/<slug>/, anchor kept); a link to any other
 * file of the project, or to the project's repository, becomes plain text, so
 * the site never points at the source. Other sites, mail and anchors stay.
 */
import { guides } from "./guide-list.mjs";

const REPO = /^https?:\/\/(www\.)?github\.com\/kyroskoh\/GalaxyNet-Revival(\/|$|#)/i;

/** a path like "../OPERS.md" seen from "docs/SERVER-OWNERS.md": "OPERS.md" */
function resolveFrom(file: string, rel: string) {
  const parts = file.split("/").slice(0, -1);
  for (const p of rel.split("/")) {
    if (p === "..") parts.pop();
    else if (p && p !== ".") parts.push(p);
  }
  return parts.join("/");
}

export function target(url: string, file: string, base: string): string | null {
  const u = url.replace(/&amp;/g, "&");
  if (REPO.test(u)) return null;
  if (/^[a-z][a-z0-9+.-]*:/i.test(u) || u.startsWith("#")) return url;
  if (u.startsWith("/")) return base + url;
  const [p, hash] = u.split("#");
  const g = guides.find((x) => x.file === resolveFrom(file, p));
  if (g) return `${base}/guides/${g.slug}/${hash ? `#${hash}` : ""}`;
  return null;
}

export function rewriteLinks(html: string, file: string, base: string) {
  return html.replace(/<a\b([^>]*?)\shref="([^"]*)"([^>]*)>([\s\S]*?)<\/a>/g, (all, pre, href, post, inner) => {
    const to = target(href, file, base);
    return to === null ? inner : `<a${pre} href="${to}"${post}>${inner}</a>`;
  });
}
