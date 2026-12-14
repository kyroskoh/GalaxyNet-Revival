/*
 * What services really answered, recorded by test/commands_test.sh on a running
 * network (sample nicks: Mei, Wei, Ling ...). Run the test again to refresh.
 */
import data from "../data/replies.json";

export interface Reply { from: string; kind: "notice" | "privmsg" | "mode"; text: string; chan?: string }
export interface Exchange { key: string; who: string; to: string; send: string; replies: Reply[] }

const all = data.commands as Exchange[];

/** The words of a command before its first parameter: "PERM APPLY <reason>" -> "PERM APPLY" */
export const commandWords = (syntax: string) => {
  const words = syntax.split(" ");
  const n = words.findIndex((x) => !/^[A-Z]+$/.test(x));
  return words.slice(0, n < 0 ? words.length : n).join(" ");
};

/** The recorded exchanges for one command: the plain one first, then its variants (refused, wrong ...). */
export function exchangesFor(svc: string, syntax: string): Exchange[] {
  const key = `${svc} ${commandWords(syntax)}`;
  const seen = new Set<string>();
  const out: Exchange[] = [];
  for (const e of all) {
    if (e.key !== key && !e.key.startsWith(key + " ")) continue;
    if (seen.has(e.key)) continue;
    seen.add(e.key);
    out.push(e);
  }
  return out.sort((a, b) => (a.key === key ? -1 : b.key === key ? 1 : 0));
}

const labels: Record<string, string> = {
  all: "With no channel",
  denied: "Without enough access",
  "user denied": "Not staff",
  wrong: "With a wrong password",
  "free mail": "With a free mail address",
  "too few": "With too few supporters",
  "too high": "Giving more than your own access",
  higher: "On someone with more access",
  pending: "While it waits",
  approved: "Once approved",
  rejected: "Once rejected",
  on: "Turned back on",
  off: "Turned off",
  channel: "To a channel",
  "memo waiting": "With a memo waiting",
};

/** "Q PBAN denied" -> "Without enough access"; the plain exchange has no label */
export const variant = (svc: string, syntax: string, e: Exchange) => {
  const v = e.key.slice(`${svc} ${commandWords(syntax)}`.length).trim();
  if (!v) return "";
  if (labels[v]) return labels[v];
  return /^[A-Z]+$/.test(v) ? `/msg ${svc} ${commandWords(syntax)} ${v}` : v[0].toUpperCase() + v.slice(1);
};

export const recorded = all.length;
