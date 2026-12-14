/*
 * The revival's teams. Add people as { nick: "name" }, with an optional role,
 * and for operators the server they run. An empty list shows open seats.
 * Only list people who agreed to be named.
 */
export interface Member { nick: string; role?: string; server?: string }
export interface Team { id: string; name: string; does: string; members: Member[] }

export const teams: Team[] = [
  { id: "netcom", name: "Net-Com", does: "Runs the network: links servers, sets policy and settles disputes.", members: [] },
  { id: "cservice", name: "Cservice", does: "Approves channels, helps with nicks and passwords, decides transfers.", members: [] },
  { id: "helpers", name: "Cservice helpers", does: "Answer questions in the help channel, trained by a mentor.", members: [] },
  { id: "spamcom", name: "Spam-Com", does: "Takes spam reports, warns, and can stop Q in a channel.", members: [] },
  { id: "school", name: "GalaxySchool", does: "Teaches services and IRC basics in weekly classes.", members: [] },
  { id: "gazette", name: "Gazette", does: "Writes the monthly newsletter.", members: [] },
  { id: "webcom", name: "Web-Com", does: "Keeps this website running.", members: [] },
];

/** Opers, by server name. Roles: netadmin, hubadmin, serveradmin, helper. */
export const operators: Member[] = [];

export const team = (id: string): Team => {
  const t = teams.find((x) => x.id === id);
  if (!t) throw new Error(`no team ${id}`);
  return t;
};
