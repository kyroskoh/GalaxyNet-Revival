import { getCollection, type CollectionEntry } from "astro:content";

export type Issue = CollectionEntry<"gazette">;

export async function issues(): Promise<Issue[]> {
  return (await getCollection("gazette")).sort((a, b) => b.data.issue - a.data.issue);
}

export const monthYear = (d: Date) =>
  new Intl.DateTimeFormat("en-SG", { month: "long", year: "numeric", timeZone: "Asia/Singapore" }).format(d);
export const month = (d: Date) =>
  new Intl.DateTimeFormat("en-SG", { month: "long", timeZone: "Asia/Singapore" }).format(d);
