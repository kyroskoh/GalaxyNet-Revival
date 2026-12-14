/* The services commands, as in the README's command reference. */

export interface Command {
  syntax: string;
  what: string;
  /** Q: the access level a channel needs; staff: network admins only */
  level?: number;
  staff?: boolean;
}

export interface Service {
  nick: string;
  name: string;
  intro: string;
  commands: Command[];
}

export const services: Service[] = [
  {
    nick: "NS",
    name: "Nickname services",
    intro: "Registers your nick and logs you in.",
    commands: [
      { syntax: "REGISTER <email>", what: "Registers the nick you are using. Services make up the password and mail it to you. Free mail addresses are refused." },
      { syntax: "AUTH <nick> <password>", what: "Logs you in. Send it to NS@{services} so it only reaches the real services." },
      { syntax: "INFO <nick>", what: "Shows a nick’s registration. WHOIS does the same." },
      { syntax: "WHOAMI", what: "Shows your own record." },
      { syntax: "PASS <old> <new>", what: "Changes your password." },
      { syntax: "REMOVE <nick> <password>", what: "Takes your nick back from whoever is using it." },
      { syntax: "UNREGISTER", what: "Drops your registration." },
      { syntax: "LOSTPASS <nick> [code]", what: "Lost your password? A code goes to the nick's registered address; send it back for a new password." },
      { syntax: "EMAIL <address>", what: "Moves your nick to a new address. A code goes there; confirm with EMAIL CONFIRM <code>. Free mail is refused." },
      { syntax: "CHANGENICK", what: "From a new nick, while logged in: your registration and channel access move to it." },
      { syntax: "BOTFLAG APPLY <bot> <what it does>", what: "Asks Cservice for a bot flag. Register the bot with your own address first; one bot per person." },
      { syntax: "BOTFLAG LIST", what: "Bot flag applications, and flagged bots. APPROVE, REJECT and DEL decide.", staff: true },
      { syntax: "PERM APPLY <reason>", what: "Asks for your nick never to expire. The network admins decide case by case." },
      { syntax: "PERM STATUS", what: "Shows your application, or when each of your nicks expires." },
      { syntax: "PERM CANCEL", what: "Withdraws your application." },
      { syntax: "PERM LIST", what: "Applications, and nicks that never expire.", staff: true },
      { syntax: "PERM APPROVE <nick> [note]", what: "Accepts an application. The user gets a memo.", staff: true },
      { syntax: "PERM REJECT <nick> <reason>", what: "Turns an application down, with the reason.", staff: true },
      { syntax: "PERM ADD <nick> [reason]", what: "Keeps any nick forever.", staff: true },
      { syntax: "PERM DEL <nick> [reason]", what: "Lets a nick expire normally again.", staff: true },
    ],
  },
  {
    nick: "Q",
    name: "Channel services",
    intro: "Looks after registered channels. Each command needs at least the level shown on that channel.",
    commands: [
      { syntax: "CHANINFO <#chan>", what: "Who owns a channel and what it is about.", level: 0 },
      { syntax: "ACCESS <#chan>", what: "Your access on a channel.", level: 0 },
      { syntax: "GACCESS", what: "Your access on every channel.", level: 0 },
      { syntax: "CHANSUP ON|OFF", what: "Whether people may name you as a supporter of a channel application.", level: 0 },
      { syntax: "REMOVEME <#chan>", what: "Takes you off a channel’s access list.", level: 0 },
      { syntax: "VOICEME <#chan>", what: "Gives you voice.", level: 50 },
      { syntax: "INVITE <#chan>", what: "Invites you in.", level: 50 },
      { syntax: "KEY <#chan>", what: "Tells you the channel key.", level: 50 },
      { syntax: "OPME [#chan]", what: "Gives you ops; with no channel, on every channel you have access on.", level: 100 },
      { syntax: "VOICE <#chan> <nick>", what: "Gives someone voice.", level: 100 },
      { syntax: "CHTOPIC <#chan> <topic>", what: "Sets the topic.", level: 100 },
      { syntax: "OP <#chan> <nick>", what: "Gives someone ops. DEOP takes them.", level: 150 },
      { syntax: "KICK <#chan> <nick> [reason]", what: "Kicks someone out.", level: 200 },
      { syntax: "BAN <#chan> <nick|mask>", what: "Bans someone. BANS lists bans; UNBAN lifts one.", level: 200 },
      { syntax: "KICKBAN <#chan> <nick> [reason]", what: "Bans and kicks in one go.", level: 200 },
      { syntax: "PBAN <#chan> <mask> [reason]", what: "A permanent ban Q puts back. PBANS lists them; UNPBAN lifts one.", level: 300 },
      { syntax: "CLEAR <#chan>", what: "Clears modes, bans, ops and voices. CLEARBANS, CLEARMODES, CLEAROPS and CLEARVOICE clear one kind.", level: 350 },
      { syntax: "AOP <#chan> <nick> ON|OFF", what: "Auto-op on join. AVOICE does the same for voice.", level: 400 },
      { syntax: "DEOPNU <#chan>", what: "Deops everyone who is not on the access list.", level: 400 },
      { syntax: "STATUS <#chan>", what: "Shows every channel setting.", level: 400 },
      { syntax: "ADD <#chan> <nick> <level>", what: "Gives someone access. CHLV changes it; REMOVE takes it away.", level: 450 },
      { syntax: "LIST <#chan>", what: "The access list. CHECK shows one person.", level: 450 },
      { syntax: "SET <#chan> <setting> [value]", what: "CHANINFO, DEFMODE, DEFTOPIC, NOOP, STRICTMODE, STRICTOPS, STRICTTOPIC, CHANNOTELVL, NOCHANNOTES.", level: 450 },
      { syntax: "CYCLE <#chan>", what: "Q leaves and rejoins.", level: 499 },
      { syntax: "CHANNOTELVL <#chan> <level>", what: "Who may send channel notes (100 or more).", level: 499 },
      { syntax: "FORGET <#chan>", what: "Drops the registration. CLEARLIST, CLEARPBANS and RESET are owner-only too.", level: 500 },
      { syntax: "TRANSFER <#chan> <nick>", what: "Hands the channel on, once it is 60 days old, to someone at 499. They ACCEPT, staff approve; you keep 499. STATUS and CANCEL for both.", level: 500 },
      { syntax: "TRANSFER LIST", what: "Pending transfers. TRANSFER <#chan> APPROVE or REJECT <reason> decides.", staff: true },
      { syntax: "SPAM <#chan> WARN|NOOP|SUSPEND <reason>", what: "Spam-Com: warn the owner, stop ops (the owner can’t undo it), or suspend. LIFT undoes; SPAM <#chan> shows the record.", staff: true },
    ],
  },
  {
    nick: "MS",
    name: "Memo services",
    intro: "Leaves notes for people who are not online.",
    commands: [
      { syntax: "NOTE <nick|#chan> <text>", what: "Sends a memo. A channel note reaches everyone with access (level 100 by default)." },
      { syntax: "LIST", what: "Your memos." },
      { syntax: "READ <n>", what: "Reads one." },
      { syntax: "ERASE <n>", what: "Deletes one." },
      { syntax: "EMAIL <address>", what: "Changes your address, as NS EMAIL does: confirmed by mail." },
      { syntax: "SET EMAILFWD ON|OFF", what: "Forwards new memos by mail." },
      { syntax: "SET SHOWEMAIL ON|OFF", what: "Shows or hides your mail address in NS INFO." },
    ],
  },
  {
    nick: "NOVA",
    name: "Channel registration",
    intro: "Takes applications for new channels.",
    commands: [
      { syntax: "REGISTER <#chan> <6 supporters>", what: "Applies for a channel. Name six people with registered nicks; each gets a memo." },
      { syntax: "STATUS", what: "Where your application is." },
      { syntax: "CANCEL", what: "Withdraws it." },
      { syntax: "LIST", what: "Pending applications.", staff: true },
      { syntax: "APPROVE <#chan>", what: "Registers the channel to the applicant.", staff: true },
      { syntax: "REJECT <#chan> [reason]", what: "Turns it down.", staff: true },
      { syntax: "FORCEREGISTER <#chan> [#chan ...] <rnick>", what: "Network admins: registers channels to a registered nick at once, with no application or supporters. A pending application for one is closed, and its applicant told.", staff: true },
    ],
  },
];
