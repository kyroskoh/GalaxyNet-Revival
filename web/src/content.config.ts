import { defineCollection } from "astro:content";
import { glob } from "astro/loaders";
import { z } from "astro/zod";
import { guides as guideFiles } from "./lib/guide-list.mjs";

/* The Gazette: one Markdown file per issue. */
const gazette = defineCollection({
  loader: glob({ pattern: "*.md", base: "./src/content/gazette" }),
  schema: z.object({
    issue: z.number().int().positive(),
    title: z.string(),
    date: z.coerce.date(),
    summary: z.string(),
    editors: z.string().default("The Gazette team"),
  }),
});

/* GalaxySchool lessons, read at your own pace between live classes. */
const lessons = defineCollection({
  loader: glob({ pattern: "*.md", base: "./src/content/lessons" }),
  schema: z.object({
    order: z.number().int(),
    title: z.string(),
    summary: z.string(),
  }),
});

/* The project's guides and runbooks, read from the repository (src/lib/guide-list.mjs). */
const guides = defineCollection({
  loader: glob({ pattern: guideFiles.map((g) => g.file), base: "..", generateId: ({ entry }) => guideFiles.find((g) => g.file === entry)?.slug ?? entry }),
});

export const collections = { gazette, lessons, guides };
