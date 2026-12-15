/*
 * The project's documents published as website pages under /guides/<slug>/.
 * The site reads them from the repository, so each one has a single copy.
 *   file       the Markdown file, from the project root
 *   protected  operations runbooks: the page is encrypted at build time with
 *              OPS_DOCS_PASSWORD and opened in the browser with it; without
 *              that password set, these pages are not built
 * Links between these files become links between the pages; links to any
 * other file of the project become plain text (src/lib/guide-links.ts).
 */
export const guides = [
  { slug: "users", file: "docs/USERS.md", group: "Using the network" },
  { slug: "channel-owners", file: "docs/CHANNEL-OWNERS.md", group: "Using the network" },
  { slug: "server-owners", file: "docs/SERVER-OWNERS.md", group: "Using the network" },
  { slug: "opers", file: "OPERS.md", group: "Using the network" },
  { slug: "architecture", file: "ARCHITECTURE.md", group: "Operations", protected: true },
  { slug: "deployment", file: "docs/DEPLOYMENT.md", group: "Operations", protected: true },
  { slug: "maintenance", file: "docs/MAINTENANCE.md", group: "Operations", protected: true },
  { slug: "letsencrypt", file: "docs/LETSENCRYPT.md", group: "Operations", protected: true },
];
