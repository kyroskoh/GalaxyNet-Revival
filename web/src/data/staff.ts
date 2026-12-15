/*
 * The revival's teams. Add people as { nick: "name" }, with an optional role,
 * and for operators the server they run. Open seats are shown after the
 * members (three in all), and in place of an empty list.
 * Only list people who agreed to be named.
 */
export interface Member { nick: string; role?: string; server?: string }
export interface Team { id: string; name: string; does: string; members: Member[] }

export const teams: Team[] = [
  { id: "netcom", name: "Net-Com", does: "Runs the network: links servers, sets policy and settles disputes.", members: [{ nick: "Kyros", role: "Founder" }] },
  { id: "cservice", name: "Cservice", does: "Approves channels, helps with nicks and passwords, decides transfers.", members: [{ nick: "Kyros", role: "Founder" }] },
  { id: "helpers", name: "Cservice helpers", does: "Answer questions in the help channel, trained by a mentor.", members: [{ nick: "Kyros", role: "Founder" }] },
  { id: "spamcom", name: "Spam-Com", does: "Takes spam reports, warns, and can stop Q in a channel.", members: [{ nick: "Kyros", role: "Founder" }] },
  { id: "school", name: "GalaxySchool", does: "Teaches services and IRC basics in weekly classes.", members: [{ nick: "Kyros", role: "Founder" }] },
  { id: "gazette", name: "Gazette", does: "Writes the monthly newsletter.", members: [{ nick: "Kyros", role: "Founder" }] },
  { id: "webcom", name: "Web-Com", does: "Keeps this website running.", members: [{ nick: "Kyros", role: "Founder" }] },
];

/** Network-wide opers (network admins, helpers): shown under "Network-wide". */
export const operators: Member[] = [{ nick: "Kyros", role: "Network admin" }];

/**
 * Each server's opers, by server id: the ids in HUBS and LEAVES (.env), and
 * "services" and "services2" for the two services servers. A server without
 * any shows an open seat.
 */
export const serverOpers: Record<string, Member[]> = {
  "hub-na": [{ nick: "Kyros", role: "Server admin" }],
  "hub-na2": [{ nick: "Kyros", role: "Server admin" }],
  toronto: [{ nick: "Kyros", role: "Server admin" }],
  utah: [{ nick: "Kyros", role: "Server admin" }],
  services: [{ nick: "kyroskoh", role: "Server admin" }],
  services2: [{ nick: "kyroskoh", role: "Server admin" }],
};

export const team = (id: string): Team => {
  const t = teams.find((x) => x.id === id);
  if (!t) throw new Error(`no team ${id}`);
  return t;
};
