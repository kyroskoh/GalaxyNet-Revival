/*
 * galaxynet_serverpolicy - which servers may be part of the network.
 *
 * Network admins keep a deny list and an allow list of server names (masks
 * may use * and ?, several masks may be given at once, comma separated):
 *
 *   OS SERVER DENY [+expiry] <mask[,mask...]> <category> [FORCE] [reason]
 *        category: malicious | lowsec | flood | other
 *   OS SERVER ALLOW [+expiry] <mask[,mask...]> [reason]
 *   OS SERVER REQUIREOPER <mask[,mask...]> ON|OFF
 *        the server may only stay linked while one of its own opers is on it
 *   OS SERVER DEL <mask[,mask...]> [ALLOW|DENY|REQUIREOPER]
 *   OS SERVER MODE [OPEN|ALLOWLIST]
 *        OPEN      every server may link, except denied ones (default)
 *        ALLOWLIST only allowed servers may link; switching to it allows the
 *                  servers that are linked at that moment
 *   OS SERVER LIST [ALLOW|DENY|REQUIREOPER]
 *   OS SERVER CHECK <server>
 *
 * Rules
 *   - a deny always wins over an allow;
 *   - services themselves and their uplink hub are never split off (DENY
 *     refuses masks that match them);
 *   - a server that is not allowed is split off (SQUIT) and its name is
 *     held by services (a jupe), so it cannot come back. A denied name
 *     without wildcards is held right away, even before it ever links;
 *   - DEL (or expiry) releases the names that are no longer denied;
 *   - a linked server with other servers behind it (a hub) is only denied
 *     with FORCE, because they all split off with it;
 *   - flood/bot detection: more than flood_connects client connections or
 *     flood_quits "Excess Flood" quits on one server in a minute warns the
 *     opers; with flood_action = "deny" the server is denied (category flood)
 *     for flood_deny_time.
 *
 * Config (galaxynet.conf):
 *   module { name = "galaxynet_serverpolicy"; flood_connects = 60; flood_quits = 20;
 *            flood_action = "warn"; flood_deny_time = 1h; requireoper_grace = 2m; }
 */

#include "module.h"

struct ServerRule;
static std::vector<ServerRule *> rules;

struct ServerRule : Serializable
{
	Anope::string mask;      /* lower case */
	Anope::string type;      /* allow | deny | requireoper | mode */
	Anope::string category;  /* deny: malicious | lowsec | flood | other; mode: open | allowlist */
	Anope::string reason;
	Anope::string creator;
	time_t created;
	time_t expires;

	ServerRule() : Serializable("GalaxyServerRule"), created(Anope::CurTime), expires(0) { }

	~ServerRule()
	{
		std::vector<ServerRule *>::iterator it = std::find(rules.begin(), rules.end(), this);
		if (it != rules.end())
			rules.erase(it);
	}

	void Serialize(Serialize::Data &data) const anope_override
	{
		data["mask"] << mask;
		data["type"] << type;
		data["category"] << category;
		data["reason"] << reason;
		data["creator"] << creator;
		data["created"] << created;
		data["expires"] << expires;
	}

	static Serializable *Unserialize(Serializable *obj, Serialize::Data &data)
	{
		ServerRule *r = obj ? anope_dynamic_static_cast<ServerRule *>(obj) : new ServerRule();
		data["mask"] >> r->mask;
		data["type"] >> r->type;
		data["category"] >> r->category;
		data["reason"] >> r->reason;
		data["creator"] >> r->creator;
		data["created"] >> r->created;
		data["expires"] >> r->expires;
		if (!obj)
			rules.push_back(r);
		return r;
	}
};

static const char *categories[] = { "malicious", "lowsec", "flood", "other", NULL };

static Anope::string CategoryText(const Anope::string &c)
{
	if (c == "malicious") return "malicious server";
	if (c == "lowsec") return "low security server";
	if (c == "flood") return "flooding/botting";
	return "server policy";
}

static bool Wild(const Anope::string &m)
{
	return m.find_first_of("*?") != Anope::string::npos;
}

static std::vector<Anope::string> SplitMasks(const Anope::string &s)
{
	std::vector<Anope::string> out;
	commasepstream sep(s);
	Anope::string m;
	while (sep.GetToken(m))
		if (!m.empty())
			out.push_back(m.lower());
	return out;
}

class ServerPolicy
{
 public:
	std::set<Anope::string> held;               /* names services hold because of a deny */
	std::map<Anope::string, time_t> seen;       /* server -> when it was first seen linked */
	struct Count { time_t start; unsigned connects, quits; time_t warned; Count() : start(0), connects(0), quits(0), warned(0) { } };
	std::map<Anope::string, Count> counts;

	static ServerRule *Find(const Anope::string &name, const Anope::string &type)
	{
		Anope::string n = name.lower();
		for (unsigned i = 0; i < rules.size(); ++i)
			if (rules[i]->type == type && Anope::Match(n, rules[i]->mask))
				return rules[i];
		return NULL;
	}

	static ServerRule *FindExact(const Anope::string &mask, const Anope::string &type)
	{
		for (unsigned i = 0; i < rules.size(); ++i)
			if (rules[i]->type == type && rules[i]->mask == mask.lower())
				return rules[i];
		return NULL;
	}

	static bool AllowListMode()
	{
		for (unsigned i = 0; i < rules.size(); ++i)
			if (rules[i]->type == "mode")
				return rules[i]->category == "allowlist";
		return false;
	}

	static void SetMode(const Anope::string &mode)
	{
		for (unsigned i = 0; i < rules.size(); ++i)
			if (rules[i]->type == "mode")
			{
				rules[i]->category = mode;
				rules[i]->QueueUpdate();
				return;
			}
		ServerRule *r = new ServerRule();
		r->mask = "*";
		r->type = "mode";
		r->category = mode;
		rules.push_back(r);
	}

	/* services, their uplink and the servers services introduce are never policed */
	static bool Exempt(Server *s)
	{
		return s == Me || s == Servers::GetUplink() || s->IsJuped() || s->GetUplink() == Me;
	}

	static bool ExemptName(const Anope::string &name)
	{
		if (name.equals_ci(Me->GetName()))
			return true;
		Server *up = Servers::GetUplink();
		return up && name.equals_ci(up->GetName());
	}

	/* why <name> may not be on the network, or "" if it may */
	static Anope::string Refused(const Anope::string &name)
	{
		if (ExemptName(name))
			return "";
		ServerRule *d = Find(name, "deny");
		if (d)
			return "Denied (" + CategoryText(d->category) + (d->reason.empty() ? "" : ": " + d->reason) + ")";
		if (AllowListMode() && !Find(name, "allow"))
			return "Not on the allow list of this network";
		return "";
	}

	static unsigned Behind(Server *s)
	{
		unsigned n = 0;
		for (unsigned i = 0; i < s->GetLinks().size(); ++i)
			n += 1 + Behind(s->GetLinks()[i]);
		return n;
	}

	void Notice(const Anope::string &msg)
	{
		Log(LOG_NORMAL, "serverpolicy/notice", Config->GetClient("OperServ")) << msg;
	}

	void Hold(const Anope::string name, const Anope::string why)  /* copies: the server (and its name) may be deleted here */
	{
		Server *s = Server::Find(name, true);
		Anope::string reason = "Server policy: " + why;
		if (s)
		{
			if (s->IsJuped())
			{
				held.insert(name.lower());
				return;
			}
			if (s == Me || s == Servers::GetUplink())
				return;
			Notice("Splitting " + s->GetName() + " off the network (" + why + ")");
			IRCD->SendSquit(s, reason);
			s->Delete(reason);
		}
		Anope::string sid = IRCD->SID_Retrieve();
		Server *j = new Server(Me, name.lower(), 1, reason, sid, true);
		IRCD->SendServer(j);
		held.insert(name.lower());
	}

	void Release(const Anope::string name)
	{
		held.erase(name.lower());
		Server *s = Server::Find(name, true);
		if (s && s->IsJuped())
		{
			IRCD->SendSquit(s, "Server policy lifted");
			s->Delete("Server policy lifted");
			Notice("Released the name " + name.lower() + ": it may link again");
		}
	}

	void Split(Server *s, const Anope::string why)
	{
		Notice("Splitting " + s->GetName() + " off the network (" + why + ")");
		IRCD->SendSquit(s, "Server policy: " + why);
		s->Delete("Server policy: " + why);
	}

	static void Collect(Server *s, std::vector<Server *> &out)
	{
		out.push_back(s);
		for (unsigned i = 0; i < s->GetLinks().size(); ++i)
			Collect(s->GetLinks()[i], out);
	}

	/* puts the whole network in line with the rules */
	void Enforce(time_t grace)
	{
		Server *up = Servers::GetUplink();
		if (!up || !Me->IsSynced())
			return;

		/* expiry */
		for (unsigned i = rules.size(); i > 0; --i)
		{
			ServerRule *r = rules[i - 1];
			if (r->expires && r->expires <= Anope::CurTime)
			{
				Notice("Expiring server " + r->type + " for " + r->mask);
				delete r;
			}
		}

		std::vector<Server *> all;
		Collect(Me, all);
		std::set<Anope::string> present;
		for (unsigned i = 0; i < all.size(); ++i)
			present.insert(all[i]->GetName().lower());

		/* names held but no longer refused */
		std::set<Anope::string> h = held;
		for (std::set<Anope::string>::iterator it = h.begin(); it != h.end(); ++it)
			if (Refused(*it).empty())
				Release(*it);

		/* denied names without wildcards: hold them even if they never linked */
		for (unsigned i = 0; i < rules.size(); ++i)
		{
			ServerRule *r = rules[i];
			if (r->type == "deny" && !Wild(r->mask) && r->mask.find('.') != Anope::string::npos && !held.count(r->mask) && !ExemptName(r->mask))
			{
				Server *s = Server::Find(r->mask, true);
				if (!s || !s->IsJuped())
					Hold(r->mask, CategoryText(r->category));
				else
					held.insert(r->mask);
			}
		}

		/* servers on the network */
		all.clear();
		Collect(Me, all);
		std::vector<Anope::string> names;
		for (unsigned i = 0; i < all.size(); ++i)
			names.push_back(all[i]->GetName());
		for (unsigned i = 0; i < names.size(); ++i)
		{
			Server *s = Server::Find(names[i], true);
			if (!s || Exempt(s) || s->IsQuitting())
				continue;
			Anope::string why = Refused(s->GetName());
			if (!why.empty())
			{
				Hold(s->GetName(), why);
				continue;
			}
			Anope::string n = s->GetName().lower();
			if (!seen.count(n))
				seen[n] = Anope::CurTime;
			if (Find(n, "requireoper") && seen[n] + grace <= Anope::CurTime && !HasLocalOper(s))
			{
				seen.erase(n);
				Split(s, "no admin of " + s->GetName() + " is online");
			}
		}

		/* forget servers that left */
		for (std::map<Anope::string, time_t>::iterator it = seen.begin(); it != seen.end();)
		{
			if (!present.count(it->first))
				seen.erase(it++);
			else
				++it;
		}
	}

	static bool HasLocalOper(Server *s)
	{
		for (user_map::const_iterator it = UserListByNick.begin(); it != UserListByNick.end(); ++it)
			if (it->second->server == s && it->second->HasMode("OPER"))
				return true;
		return false;
	}
};

static ServerPolicy *policy;

class CommandOSServer : public Command
{
	static Anope::string Expiry(time_t e)
	{
		return e ? Anope::strftime(e, NULL, true) : "never";
	}

	void List(CommandSource &source, const Anope::string &which)
	{
		source.Reply("Server policy mode: \002%s\002 (%s)", ServerPolicy::AllowListMode() ? "ALLOWLIST" : "OPEN",
			ServerPolicy::AllowListMode() ? "only allowed servers may link" : "every server may link except denied ones");
		unsigned shown = 0;
		const char *types[] = { "deny", "allow", "requireoper", NULL };
		for (int t = 0; types[t]; ++t)
		{
			if (!which.empty() && !which.equals_ci(types[t]))
				continue;
			for (unsigned i = 0; i < rules.size(); ++i)
			{
				ServerRule *r = rules[i];
				if (r->type != types[t])
					continue;
				Anope::string line = Anope::string(types[t]).upper() + " " + r->mask;
				if (r->type == "deny")
					line += " [" + r->category + "]";
				if (!r->reason.empty())
					line += " " + r->reason;
				line += " (by " + r->creator + ", expires " + Expiry(r->expires) + ")";
				source.Reply("  %s", line.c_str());
				++shown;
			}
		}
		if (!shown)
			source.Reply("  (no entries)");
		if (!policy->held.empty())
		{
			Anope::string h;
			for (std::set<Anope::string>::iterator it = policy->held.begin(); it != policy->held.end(); ++it)
				h += " " + *it;
			source.Reply("Names held by services:%s", h.c_str());
		}
		source.Reply("End of server policy.");
	}

	void Add(CommandSource &source, const Anope::string &kind, std::vector<Anope::string> params)
	{
		/* params: [+expiry] masks [category] [FORCE] [reason...] */
		time_t expires = 0;
		if (!params.empty() && params[0][0] == '+')
		{
			time_t t = Anope::DoTime(params[0].substr(1));
			if (t <= 0)
			{
				source.Reply("Invalid expiry time \002%s\002.", params[0].c_str());
				return;
			}
			expires = Anope::CurTime + t;
			params.erase(params.begin());
		}
		if (params.empty())
		{
			this->OnSyntaxError(source, kind.upper());
			return;
		}
		std::vector<Anope::string> masks = SplitMasks(params[0]);
		params.erase(params.begin());
		Anope::string category = "other";
		bool force = false;
		if (kind == "deny")
		{
			if (params.empty())
			{
				source.Reply("Give a category: \002malicious\002, \002lowsec\002, \002flood\002 or \002other\002.");
				return;
			}
			category = params[0].lower();
			bool ok = false;
			for (int i = 0; categories[i]; ++i)
				ok |= category == categories[i];
			if (!ok)
			{
				source.Reply("Unknown category \002%s\002: use malicious, lowsec, flood or other.", params[0].c_str());
				return;
			}
			params.erase(params.begin());
			if (!params.empty() && params[0].equals_ci("FORCE"))
			{
				force = true;
				params.erase(params.begin());
			}
		}
		Anope::string reason;
		for (unsigned i = 0; i < params.size(); ++i)
			reason += (i ? " " : "") + params[i];

		/* check everything before changing anything */
		for (unsigned i = 0; i < masks.size(); ++i)
		{
			const Anope::string &m = masks[i];
			if (m.find('.') == Anope::string::npos && !Wild(m))
			{
				source.Reply("\002%s\002 is not a server name or mask.", m.c_str());
				return;
			}
			if (m == "*" || m == "*.*")
			{
				if (kind == "deny")
				{
					source.Reply("Denying every server would split the whole network. Use MODE ALLOWLIST instead.");
					return;
				}
			}
			if (kind != "deny")
				continue;
			Server *up = Servers::GetUplink();
			if (Anope::Match(Me->GetName(), m) || (up && Anope::Match(up->GetName(), m)))
			{
				source.Reply("\002%s\002 matches services or their uplink hub (%s) and cannot be denied. Move services to another hub first (SERVICES_HUBS).", m.c_str(), up ? up->GetName().c_str() : "-");
				return;
			}
			std::vector<Server *> all;
			ServerPolicy::Collect(Me, all);
			for (unsigned j = 0; j < all.size(); ++j)
			{
				Server *s = all[j];
				if (ServerPolicy::Exempt(s) || !Anope::Match(s->GetName(), m))
					continue;
				unsigned behind = ServerPolicy::Behind(s);
				if (behind && !force)
				{
					source.Reply("\002%s\002 has %u server(s) behind it, which would split off with it. Add \002FORCE\002 after the category to do it anyway.", s->GetName().c_str(), behind);
					return;
				}
			}
		}

		for (unsigned i = 0; i < masks.size(); ++i)
		{
			ServerRule *r = ServerPolicy::FindExact(masks[i], kind);
			bool existed = r != NULL;
			if (!r)
			{
				r = new ServerRule();
				rules.push_back(r);
			}
			r->mask = masks[i];
			r->type = kind;
			r->category = category;
			r->reason = reason;
			r->creator = source.GetNick();
			r->created = Anope::CurTime;
			r->expires = expires;
			r->QueueUpdate();
			Log(LOG_ADMIN, source, this) << kind.upper() << " " << masks[i] << (kind == "deny" ? " [" + category + "]" : "") << (reason.empty() ? "" : " " + reason) << (expires ? " expires " + Expiry(expires) : "");
			source.Reply("%s \002%s\002 %s.", existed ? "Updated" : "Added", masks[i].c_str(),
				kind == "deny" ? ("to the deny list [" + category + "]").c_str() : kind == "allow" ? "to the allow list" : "to the servers that need one of their opers online");
			if (kind == "allow" && ServerPolicy::Find(masks[i], "deny"))
				source.Reply("Note: \002%s\002 also matches a deny entry, and a deny wins over an allow.", masks[i].c_str());
		}
		if (kind == "allow" && !ServerPolicy::AllowListMode())
			source.Reply("The network is in OPEN mode: the allow list only matters after \002MODE ALLOWLIST\002.");
		policy->Enforce(Config->GetModule(this->owner)->Get<time_t>("requireoper_grace", "2m"));
	}

	void Del(CommandSource &source, const Anope::string &maskarg, const Anope::string &which)
	{
		std::vector<Anope::string> masks = SplitMasks(maskarg);
		unsigned removed = 0;
		for (unsigned i = 0; i < masks.size(); ++i)
		{
			const char *types[] = { "deny", "allow", "requireoper", NULL };
			bool any = false;
			for (int t = 0; types[t]; ++t)
			{
				if (!which.empty() && !which.equals_ci(types[t]))
					continue;
				ServerRule *r = ServerPolicy::FindExact(masks[i], types[t]);
				if (!r)
					continue;
				Log(LOG_ADMIN, source, this) << "DEL " << types[t] << " " << masks[i];
				source.Reply("Removed \002%s\002 from the %s list.", masks[i].c_str(), types[t]);
				delete r;
				any = true;
				++removed;
			}
			if (!any)
				source.Reply("\002%s\002 is not on %s.", masks[i].c_str(), which.empty() ? "any list" : ("the " + which.lower() + " list").c_str());
		}
		if (removed)
			policy->Enforce(Config->GetModule(this->owner)->Get<time_t>("requireoper_grace", "2m"));
	}

	void Mode(CommandSource &source, const Anope::string &mode)
	{
		if (mode.empty())
		{
			source.Reply("Server policy mode is \002%s\002.", ServerPolicy::AllowListMode() ? "ALLOWLIST" : "OPEN");
			return;
		}
		if (mode.equals_ci("OPEN"))
		{
			ServerPolicy::SetMode("open");
			source.Reply("Server policy mode is now \002OPEN\002: every server may link except denied ones.");
		}
		else if (mode.equals_ci("ALLOWLIST"))
		{
			std::vector<Server *> all;
			ServerPolicy::Collect(Me, all);
			unsigned added = 0;
			for (unsigned i = 0; i < all.size(); ++i)
			{
				Server *s = all[i];
				if (ServerPolicy::Exempt(s) || ServerPolicy::Find(s->GetName(), "allow") || ServerPolicy::Find(s->GetName(), "deny"))
					continue;
				ServerRule *r = new ServerRule();
				r->mask = s->GetName().lower();
				r->type = "allow";
				r->reason = "linked when ALLOWLIST mode was turned on";
				r->creator = source.GetNick();
				rules.push_back(r);
				source.Reply("Allowed \002%s\002 (linked now).", r->mask.c_str());
				++added;
			}
			Server *up = Servers::GetUplink();
			if (up && !ServerPolicy::Find(up->GetName(), "allow"))
			{
				ServerRule *r = new ServerRule();
				r->mask = up->GetName().lower();
				r->type = "allow";
				r->reason = "services uplink";
				r->creator = source.GetNick();
				rules.push_back(r);
			}
			ServerPolicy::SetMode("allowlist");
			source.Reply("Server policy mode is now \002ALLOWLIST\002: only allowed servers may link (%u linked server(s) added to the allow list).", added);
		}
		else
		{
			this->OnSyntaxError(source, "MODE");
			return;
		}
		Log(LOG_ADMIN, source, this) << "MODE " << mode.upper();
		policy->Enforce(Config->GetModule(this->owner)->Get<time_t>("requireoper_grace", "2m"));
	}

	void Check(CommandSource &source, const Anope::string &sname)
	{
		Server *s = Server::Find(sname, true);
		Anope::string why = ServerPolicy::Refused(sname);
		if (ServerPolicy::ExemptName(sname))
			source.Reply("\002%s\002 is services or their uplink: always allowed.", sname.c_str());
		else if (!why.empty())
			source.Reply("\002%s\002 may NOT link: %s.%s", sname.c_str(), why.c_str(), policy->held.count(sname.lower()) ? " Its sname is held by services." : "");
		else
			source.Reply("\002%s\002 may link%s.", sname.c_str(), ServerPolicy::Find(sname, "allow") ? " (on the allow list)" : "");
		if (ServerPolicy::Find(sname, "requireoper"))
			source.Reply("It may only stay linked while one of its own opers is online%s.", s && !s->IsJuped() ? (ServerPolicy::HasLocalOper(s) ? " (one is online now)" : " (none is online now)") : "");
		if (s && !s->IsJuped())
			source.Reply("It is linked now (to %s).", s->GetUplink() ? s->GetUplink()->GetName().c_str() : "-");
	}

 public:
	CommandOSServer(Module *creator) : Command(creator, "galaxynet/serverpolicy", 1, 2)
	{
		this->SetDesc(_("Allow or deny servers on the network"));
		this->SetSyntax(_("DENY [+\037expiry\037] \037mask\037[,\037mask\037...] {malicious|lowsec|flood|other} [FORCE] [\037reason\037]"));
		this->SetSyntax(_("ALLOW [+\037expiry\037] \037mask\037[,\037mask\037...] [\037reason\037]"));
		this->SetSyntax(_("REQUIREOPER \037mask\037[,\037mask\037...] {ON|OFF}"));
		this->SetSyntax(_("DEL \037mask\037[,\037mask\037...] [ALLOW|DENY|REQUIREOPER]"));
		this->SetSyntax(_("MODE [OPEN|ALLOWLIST]"));
		this->SetSyntax(_("LIST [ALLOW|DENY|REQUIREOPER]"));
		this->SetSyntax(_("CHECK \037server\037"));
	}

	void Execute(CommandSource &source, const std::vector<Anope::string> &params) anope_override
	{
		Anope::string cmd = params[0].upper();
		std::vector<Anope::string> rest(params.begin() + 1, params.end());
		/* params[1] is the rest of the line */
		if (!rest.empty())
		{
			spacesepstream sep(rest.back());
			rest.pop_back();
			Anope::string t;
			while (sep.GetToken(t))
				rest.push_back(t);
		}
		if (cmd == "LIST")
			List(source, rest.empty() ? "" : rest[0].lower());
		else if (cmd == "DENY" || cmd == "ALLOW")
			Add(source, cmd.lower(), rest);
		else if (cmd == "REQUIREOPER" && rest.size() == 2 && rest[1].equals_ci("ON"))
		{
			std::vector<Anope::string> p(1, rest[0]);
			Add(source, "requireoper", p);
		}
		else if (cmd == "REQUIREOPER" && rest.size() == 2 && rest[1].equals_ci("OFF"))
			Del(source, rest[0], "requireoper");
		else if (cmd == "DEL" && !rest.empty())
			Del(source, rest[0], rest.size() > 1 ? rest[1] : "");
		else if (cmd == "MODE")
			Mode(source, rest.empty() ? "" : rest[0]);
		else if (cmd == "CHECK" && !rest.empty())
			Check(source, rest[0]);
		else
			this->OnSyntaxError(source, cmd);
	}

	bool OnHelp(CommandSource &source, const Anope::string &subcommand) anope_override
	{
		this->SendSyntax(source);
		source.Reply(" ");
		source.Reply(_("Decides which servers may be part of the network. A server that\n"
			"may not is split off and services hold its name, so it cannot\n"
			"link again. Masks may use * and ?, and several masks may be given\n"
			"separated by commas. A deny always wins over an allow.\n"
			" \n"
			"\002DENY\002 keeps servers out. Categories: \002malicious\002,\n"
			"\002lowsec\002 (low security), \002flood\002 (flooding/botting) or \002other\002.\n"
			"A linked hub with servers behind it needs \002FORCE\002.\n"
			"\002ALLOW\002 lists the servers that may link in ALLOWLIST mode.\n"
			"\002MODE OPEN\002 lets every server link except denied ones;\n"
			"\002MODE ALLOWLIST\002 only lets allowed servers link, and allows the\n"
			"servers linked at that moment.\n"
			"\002REQUIREOPER\002 \037mask\037 ON: the server is split off when none of\n"
			"its own opers has been online on it for a while (it may relink\n"
			"when one is).\n"
			"\002DEL\002 removes entries and releases names that are no longer\n"
			"denied. \002CHECK\002 tells whether a server may link and why.\n"
			"Services and their uplink hub cannot be denied.\n"
			" \n"
			"Examples:\n"
			"   \002SERVER DENY +30d evil.example.net,*.botnet.example malicious\002\n"
			"   \002SERVER MODE ALLOWLIST\002\n"
			"   \002SERVER ALLOW sg3.galaxynet.org new leaf of Kyros\002"));
		return true;
	}
};

class GalaxyServerPolicy : public Module
{
	CommandOSServer cmd;
	Serialize::Type rule_type;
	ServerPolicy pol;

	class EnforceTimer : public Timer
	{
		GalaxyServerPolicy *m;
	 public:
		EnforceTimer(GalaxyServerPolicy *mod) : Timer(mod, 5, Anope::CurTime, true), m(mod) { }
		void Tick(time_t) anope_override { m->Run(); }
	} timer;

	void Flood(const Anope::string &server, bool quit)
	{
		Configuration::Block *b = Config->GetModule(this);
		unsigned maxc = b->Get<unsigned>("flood_connects", "60"), maxq = b->Get<unsigned>("flood_quits", "20");
		ServerPolicy::Count &c = pol.counts[server.lower()];
		if (c.start + 60 <= Anope::CurTime)
		{
			c.start = Anope::CurTime;
			c.connects = c.quits = 0;
		}
		quit ? ++c.quits : ++c.connects;
		if ((!maxc || c.connects <= maxc) && (!maxq || c.quits <= maxq))
			return;
		if (c.warned + 300 > Anope::CurTime)
			return;
		c.warned = Anope::CurTime;
		Anope::string what = stringify(c.connects) + " connections and " + stringify(c.quits) + " flood quits in the last minute";
		Server *s = Server::Find(server, true);
		if (b->Get<Anope::string>("flood_action", "warn").equals_ci("deny") && s && !ServerPolicy::Exempt(s) && !ServerPolicy::Behind(s))
		{
			ServerRule *r = new ServerRule();
			r->mask = server.lower();
			r->type = "deny";
			r->category = "flood";
			r->reason = "automatic: " + what;
			r->creator = "OperServ";
			time_t t = b->Get<time_t>("flood_deny_time", "1h");
			r->expires = t ? Anope::CurTime + t : 0;
			rules.push_back(r);
			pol.Notice("Flooding/botting from " + server + " (" + what + "): denied for " + Anope::Duration(t));
			Run();
		}
		else
			pol.Notice("WARNING: flooding/botting from " + server + " (" + what + "). Deny it with: /msg OS SERVER DENY " + server + " flood");
	}

 public:
	GalaxyServerPolicy(const Anope::string &modname, const Anope::string &creator) : Module(modname, creator, THIRD),
		cmd(this), rule_type("GalaxyServerRule", ServerRule::Unserialize), timer(this)
	{
		this->SetAuthor("GalaxyNet Revival");
		this->SetVersion("1.0");
		policy = &pol;
	}

	~GalaxyServerPolicy()
	{
		while (!rules.empty())
			delete rules.back();
		policy = NULL;
	}

	void Run()
	{
		pol.Enforce(Config->GetModule(this)->Get<time_t>("requireoper_grace", "2m"));
	}

	void OnUplinkSync(Server *) anope_override
	{
		pol.held.clear();
		Run();
	}

	void OnUserConnect(User *u, bool &exempt) anope_override
	{
		if (u->server && Me->IsSynced() && !ServerPolicy::Exempt(u->server))
			Flood(u->server->GetName(), false);
	}

	void OnUserQuit(User *u, const Anope::string &msg) anope_override
	{
		if (u->server && msg.find_ci("Excess Flood") != Anope::string::npos && !ServerPolicy::Exempt(u->server))
			Flood(u->server->GetName(), true);
	}
};

MODULE_INIT(GalaxyServerPolicy)
