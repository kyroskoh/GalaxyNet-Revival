/* The second-level menus: one per section of the site. */
export interface Item { to: string; label: string }

export const about: Item[] = [
  { to: "/history/", label: "History" },
  { to: "/servers/", label: "Servers" },
  { to: "/policy/", label: "Policy" },
  { to: "/committees/", label: "Committees" },
  { to: "/operators/", label: "Operators" },
  { to: "/support/", label: "Support" },
  { to: "/guides/", label: "Guides" },
];

export const cservice: Item[] = [
  { to: "/cservice/", label: "Cservice" },
  { to: "/channels/", label: "Your channel" },
  { to: "/cservice/helpers/", label: "Helpers" },
  { to: "/botflag/", label: "Bot flags" },
  { to: "/guidelines/", label: "Guidelines" },
];

/* Cservice's six services, numbered as on the old cservice site. */
export const cserviceTiles: (Item & { line: string })[] = [
  { to: "/cservice/rejected/", label: "Rejected channels", line: "Why NOVA said no, and when to try again." },
  { to: "/cservice/lostpass/", label: "Lost password", line: "A new one, sent to your registered address." },
  { to: "/cservice/transfer/", label: "Channel transfer", line: "Hand a channel to a new owner." },
  { to: "/cservice/email/", label: "Email changes", line: "Move your nick to a new address." },
  { to: "/cservice/nick/", label: "Nick changes", line: "Keep your access under a new nick." },
  { to: "/botflag/", label: "Bot flags", line: "Run a bot with Cservice’s approval." },
];
