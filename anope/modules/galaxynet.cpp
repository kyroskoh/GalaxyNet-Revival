/*
 * galaxynet.cpp - GalaxyNet "Pulsar" services behaviour for Anope 2.0
 *
 * Recreates commands from GalaxyNet's Q / NS / MS / NOVA that have no
 * direct Anope equivalent. Everything else is mapped to stock Anope
 * commands with plain command{} or m_rewrite blocks in the config.
 *
 * Provides:
 *   galaxynet/version     VERSION                (any service)
 *   galaxynet/register    NS REGISTER <email>    (random password, blocks free mail)
 *   galaxynet/access      Q ACCESS <#chan> [nick] (numeric 0-500 level)
 *   galaxynet/opme        Q OPME [#chan]         (no channel = all channels)
 *   galaxynet/deopme      Q DEOPME [#chan]
 *   galaxynet/removeme    Q REMOVEME <#chan>
 *   galaxynet/bans        Q BANS <#chan>
 *   galaxynet/aop         Q AOP <#chan> <nick> <ON|OFF>
 *   galaxynet/avoice      Q AVOICE <#chan> <nick> <ON|OFF>
 *   galaxynet/deopnu      Q DEOPNU <#chan>
 *   galaxynet/cycle       Q CYCLE <#chan>
 *   galaxynet/clear*      Q CLEAR / CLEARBANS / CLEAROPS / CLEARVOICE <#chan>
 *   (hook)                MS NOTE #chan obeys Q's CHANNOTELVL / NOCHANNOTES
 *   galaxynet/chansup     Q CHANSUP <ON|OFF>
 *   galaxynet/nova        NOVA REGISTER / LIST / APPROVE / REJECT / STATUS
 *
 * Build: copy into anope/modules/third/ and rebuild Anope.
 */

#include "module.h"
#include "modules/pseudoclients/memoserv.h"

static const int Q_OWNER_LEVEL = 500;

/* ------------------------------------------------------------------ */
/* Helpers                                                            */
/* ------------------------------------------------------------------ */

/* GalaxyNet-style numeric level of an account on a channel (0..500). */
static int GalaxyLevel(ChannelInfo *ci, const NickCore *nc)
{
	if (!ci || !nc)
		return 0;
	if (ci->GetFounder() == nc)
		return Q_OWNER_LEVEL;

	int best = 0;
	for (unsigned i = 0; i < ci->GetAccessCount(); ++i)
	{
		ChanAccess *a = ci->GetAccess(i);
		if (a->GetAccount() != nc || !a->provider || a->provider->name != "access/access")
			continue;
		try
		{
			int lvl = convertTo<int>(a->AccessSerialize());
			if (lvl > best)
				best = lvl;
		}
		catch (const ConvertException &) { }
	}
	return best;
}

static bool HasPriv(CommandSource &source, ChannelInfo *ci, const Anope::string &priv)
{
	if (source.HasPriv("chanserv/administration"))
		return true;
	User *u = source.GetUser();
	AccessGroup ag = u ? ci->AccessFor(u) : ci->AccessFor(source.nc);
	return ag.HasPriv(priv);
}

static bool InWordList(const Anope::string &list, const Anope::string &word)
{
	spacesepstream sep(list);
	Anope::string t;
	while (sep.GetToken(t))
		if (t.equals_ci(word))
			return true;
	return false;
}

static Anope::string WordListSet(const Anope::string &list, const Anope::string &word, bool add)
{
	spacesepstream sep(list);
	Anope::string t, out;
	while (sep.GetToken(t))
		if (!t.equals_ci(word))
			out += " " + t;
	if (add)
		out += " " + word;
	out.trim();
	return out;
}

/* ------------------------------------------------------------------ */
/* Extension items (saved in the services database)                   */
/* ------------------------------------------------------------------ */

struct GalaxyExt
{
	SerializableExtensibleItem<Anope::string> aop;      /* ChannelInfo: accounts with auto-op   */
	SerializableExtensibleItem<Anope::string> avoice;   /* ChannelInfo: accounts with auto-voice*/
	SerializableExtensibleItem<Anope::string> novaapp;  /* NickCore: pending NOVA application   */
	SerializableExtensibleItem<bool> nochansup;         /* NickCore: CHANSUP OFF                */

	GalaxyExt(Module *m)
		: aop(m, "GALAXY_AOP"), avoice(m, "GALAXY_AVOICE"),
		  novaapp(m, "GALAXY_NOVA_APP"), nochansup(m, "GALAXY_NOCHANSUP") { }
};

static GalaxyExt *ext = NULL;

/* ------------------------------------------------------------------ */
/* VERSION                                                            */
/* ------------------------------------------------------------------ */

class CommandGalaxyVersion : public Command
{
 public:
	CommandGalaxyVersion(Module *c) : Command(c, "galaxynet/version", 0, 0)
	{
		this->SetDesc(_("Shows the services version"));
		this->AllowUnregistered(true);
	}

	void Execute(CommandSource &source, const std::vector<Anope::string> &) anope_override
	{
		const Anope::string &pulsar = Config->GetModule(this->owner)->Get<const Anope::string>("pulsar_version", "Pulsar v2.5");
		const Anope::string &net = Config->GetBlock("networkinfo")->Get<const Anope::string>("networkname");
		source.Reply("%s : %s's Services %s (Anope %s)", source.service->nick.c_str(), net.c_str(), pulsar.c_str(), Anope::VersionShort().c_str());
	}
};

/* ------------------------------------------------------------------ */
/* NS REGISTER <email>  (password is generated, like GalaxyNet)       */
/* ------------------------------------------------------------------ */

class CommandGalaxyRegister : public Command
{
	/* Fills in a mail template from galaxynet.conf:
	 *   %n nick  %p password  %e e-mail  %N network name
	 *   %S NS's nick  %H services server  %G guidelines_url  %B botflag_url
	 * Anope strips leading spaces from config lines, so a line may start
	 * with '|' to keep its indentation: the '|' itself is removed. */
	static Anope::string Fill(Configuration::Block *conf, const Anope::string &raw, NickCore *nc, BotInfo *svc, const Anope::string &pass)
	{
		Anope::string text, out;
		for (size_t i = 0; i < raw.length(); ++i)
			if (!(raw[i] == '|' && (i == 0 || raw[i - 1] == '\n')))
				text += raw[i];

		for (size_t i = 0; i < text.length(); ++i)
		{
			if (text[i] != '%' || i + 1 == text.length())
			{
				out += text[i];
				continue;
			}
			switch (text[++i])
			{
				case 'n': out += nc->display; break;
				case 'p': out += pass; break;
				case 'e': out += nc->email; break;
				case 'N': out += Config->GetBlock("networkinfo")->Get<const Anope::string>("networkname"); break;
				case 'S': out += svc->nick; break;
				case 'H': out += Me->GetName(); break;
				case 'G': out += conf->Get<const Anope::string>("guidelines_url"); break;
				case 'B': out += conf->Get<const Anope::string>("botflag_url"); break;
				case '%': out += '%'; break;
				default: out += '%'; out += text[i];
			}
		}
		return out;
	}

	static bool SendTemplate(Configuration::Block *conf, const Anope::string &which, NickCore *nc, BotInfo *svc, const Anope::string &pass)
	{
		const Anope::string &subject = conf->Get<const Anope::string>(which + "_subject");
		const Anope::string &message = conf->Get<const Anope::string>(which + "_message");
		if (subject.empty() || message.empty())
			return false;
		return Mail::Send(nc, Fill(conf, subject, nc, svc, pass), Fill(conf, message, nc, svc, pass));
	}

 public:
	CommandGalaxyRegister(Module *c) : Command(c, "galaxynet/register", 1, 1)
	{
		this->SetDesc(_("Register your current nickname"));
		this->SetSyntax(_("\037e-mail\037"));
		this->AllowUnregistered(true);
		this->RequireUser(true);
	}

	void Execute(CommandSource &source, const std::vector<Anope::string> &params) anope_override
	{
		Configuration::Block *conf = Config->GetModule(this->owner);
		const Anope::string &email = params[0];

		size_t at = email.find('@');
		if (at == Anope::string::npos || !Mail::Validate(email))
		{
			source.Reply(MAIL_X_INVALID, email.c_str());
			return;
		}

		Anope::string domain = email.substr(at + 1);
		if (InWordList(conf->Get<const Anope::string>("blocked_email_domains"), domain))
		{
			source.Reply(_("Sorry, \002%s\002 is a free e-mail provider. Only ISP, school or company e-mail addresses are accepted."), domain.c_str());
			return;
		}

		ServiceReference<Command> reg("Command", "nickserv/register");
		if (!reg)
		{
			source.Reply(_("Registration is currently unavailable."));
			return;
		}

		Anope::string nick = source.GetNick();
		Anope::string pass = Anope::Random(conf->Get<unsigned>("password_length", "8"));
		bool existed = NickAlias::Find(nick) != NULL;

		std::vector<Anope::string> p;
		p.push_back(pass);
		p.push_back(email);
		reg->Execute(source, p);

		NickAlias *na = NickAlias::Find(nick);
		if (existed || !na)
			return; /* refused - the stock command already said why */

		/* GalaxyNet sent two mails: the AUTH password, then a welcome. Both
		 * texts are templates in galaxynet.conf (auth_*, welcome_*). */
		bool mailed = false;
		if (Config->GetBlock("mail")->Get<bool>("usemail"))
		{
			mailed = SendTemplate(conf, "auth", na->nc, source.service, pass);
			if (mailed)
				SendTemplate(conf, "welcome", na->nc, source.service, pass);
		}

		if (mailed)
			source.Reply(_("Your password has been sent to \002%s\002."), email.c_str());
		if (!mailed || conf->Get<bool>("show_password"))
			source.Reply(_("Your password is \002%s\002 - authenticate with: /msg %s@%s AUTH %s %s"),
				pass.c_str(), source.service->nick.c_str(), Me->GetName().c_str(), nick.c_str(), pass.c_str());
	}

	bool OnHelp(CommandSource &source, const Anope::string &) anope_override
	{
		this->SendSyntax(source);
		source.Reply(" ");
		source.Reply(_("This command will create a user record for you.\n"
			"This is necessary if you want to be able to use Q's channel\n"
			"commands. Your current nickname will become your registered\n"
			"nickname and a password will be generated for you.\n"
			" \n"
			"Only ISP, school or company e-mail addresses are accepted.\n"
			" \n"
			"Example..: /MSG NS REGISTER me@myisp.com.sg"));
		return true;
	}
};

/* ------------------------------------------------------------------ */
/* Q ACCESS <#chan> [nick]                                            */
/* ------------------------------------------------------------------ */

class CommandGalaxyAccess : public Command
{
 public:
	CommandGalaxyAccess(Module *c) : Command(c, "galaxynet/access", 1, 2)
	{
		this->SetDesc(_("Shows your access level on a channel"));
		this->SetSyntax(_("\037#channel\037 [\037nick\037]"));
	}

	void Execute(CommandSource &source, const std::vector<Anope::string> &params) anope_override
	{
		ChannelInfo *ci = ChannelInfo::Find(params[0]);
		if (!ci)
		{
			source.Reply(CHAN_X_NOT_REGISTERED, params[0].c_str());
			return;
		}

		const NickCore *nc = source.nc;
		Anope::string who = source.GetNick();
		if (params.size() > 1)
		{
			NickAlias *na = NickAlias::Find(params[1]);
			if (!na)
			{
				source.Reply(NICK_X_NOT_REGISTERED, params[1].c_str());
				return;
			}
			nc = na->nc;
			who = na->nick;
		}

		int lvl = GalaxyLevel(ci, nc);
		source.Reply(_("Access level of \002%s\002 on \002%s\002 is \002%03d\002%s"), who.c_str(), ci->name.c_str(), lvl,
			lvl >= Q_OWNER_LEVEL ? " (Owner)" : "");
	}
};

/* ------------------------------------------------------------------ */
/* Q OPME / DEOPME [#chan]                                            */
/* ------------------------------------------------------------------ */

class CommandGalaxyOpme : public Command
{
	bool deop;
 public:
	CommandGalaxyOpme(Module *c, bool d) : Command(c, d ? "galaxynet/deopme" : "galaxynet/opme", 0, 1), deop(d)
	{
		this->SetDesc(d ? _("Removes your channel operator status") : _("Gives you channel operator status"));
		this->SetSyntax(_("[\037#channel\037]"));
		this->RequireUser(true);
	}

	void Execute(CommandSource &source, const std::vector<Anope::string> &params) anope_override
	{
		User *u = source.GetUser();
		std::vector<Channel *> targets;

		if (!params.empty())
		{
			Channel *c = Channel::Find(params[0]);
			if (!c)
			{
				source.Reply(CHAN_X_NOT_IN_USE, params[0].c_str());
				return;
			}
			targets.push_back(c);
		}
		else
			for (User::ChanUserList::iterator it = u->chans.begin(); it != u->chans.end(); ++it)
				targets.push_back(it->first);

		unsigned done = 0;
		for (unsigned i = 0; i < targets.size(); ++i)
		{
			Channel *c = targets[i];
			if (!c->ci)
			{
				if (!params.empty())
					source.Reply(CHAN_X_NOT_REGISTERED, c->name.c_str());
				continue;
			}
			if (!c->FindUser(u))
			{
				if (!params.empty())
					source.Reply(_("You are not on \002%s\002."), c->name.c_str());
				continue;
			}
			if (!deop && !HasPriv(source, c->ci, "OPME"))
			{
				if (!params.empty())
					source.Reply(ACCESS_DENIED);
				continue;
			}
			if (deop)
				c->RemoveMode(c->ci->WhoSends(), "OP", u->GetUID());
			else
				c->SetMode(c->ci->WhoSends(), "OP", u->GetUID());
			++done;
		}

		if (params.empty())
			source.Reply(deop ? _("Deopped you on %u channel(s).") : _("Opped you on %u channel(s)."), done);
	}

	bool OnHelp(CommandSource &source, const Anope::string &) anope_override
	{
		this->SendSyntax(source);
		source.Reply(" ");
		source.Reply(deop ? _("Removes your operator status. Without a channel, on every\nregistered channel you are on.")
			: _("Request operator status in a channel. Without a channel,\nQ will op you in all channels where you have enough access."));
		return true;
	}
};

/* ------------------------------------------------------------------ */
/* Q REMOVEME <#chan>                                                 */
/* ------------------------------------------------------------------ */

class CommandGalaxyRemoveMe : public Command
{
 public:
	CommandGalaxyRemoveMe(Module *c) : Command(c, "galaxynet/removeme", 1, 1)
	{
		this->SetDesc(_("Removes your own access from a channel"));
		this->SetSyntax(_("\037#channel\037"));
	}

	void Execute(CommandSource &source, const std::vector<Anope::string> &params) anope_override
	{
		ChannelInfo *ci = ChannelInfo::Find(params[0]);
		if (!ci)
		{
			source.Reply(CHAN_X_NOT_REGISTERED, params[0].c_str());
			return;
		}
		if (ci->GetFounder() == source.nc)
		{
			source.Reply(_("You are the owner of \002%s\002. Use FORGET to unregister it instead."), ci->name.c_str());
			return;
		}
		for (unsigned i = ci->GetAccessCount(); i > 0; --i)
		{
			ChanAccess *a = ci->GetAccess(i - 1);
			if (a->GetAccount() == source.nc)
			{
				delete ci->EraseAccess(i - 1);
				ext->aop.Set(ci, WordListSet(ext->aop.HasExt(ci) ? *ext->aop.Get(ci) : "", source.nc->display, false));
				ext->avoice.Set(ci, WordListSet(ext->avoice.HasExt(ci) ? *ext->avoice.Get(ci) : "", source.nc->display, false));
				source.Reply(_("You have been removed from the user list of \002%s\002."), ci->name.c_str());
				return;
			}
		}
		source.Reply(_("You have no access on \002%s\002."), ci->name.c_str());
	}
};

/* ------------------------------------------------------------------ */
/* Q BANS <#chan>                                                     */
/* ------------------------------------------------------------------ */

class CommandGalaxyBans : public Command
{
 public:
	CommandGalaxyBans(Module *c) : Command(c, "galaxynet/bans", 1, 1)
	{
		this->SetDesc(_("Lists the bans currently set on a channel"));
		this->SetSyntax(_("\037#channel\037"));
	}

	void Execute(CommandSource &source, const std::vector<Anope::string> &params) anope_override
	{
		Channel *c = Channel::Find(params[0]);
		if (!c || !c->ci)
		{
			source.Reply(c ? CHAN_X_NOT_REGISTERED : CHAN_X_NOT_IN_USE, params[0].c_str());
			return;
		}
		if (!HasPriv(source, c->ci, "BAN"))
		{
			source.Reply(ACCESS_DENIED);
			return;
		}
		std::vector<Anope::string> bans = c->GetModeList("BAN");
		source.Reply(_("Bans on \002%s\002:"), c->name.c_str());
		for (unsigned i = 0; i < bans.size(); ++i)
			source.Reply(" %2u. %s", i + 1, bans[i].c_str());
		source.Reply(_("End of list - %u ban(s)."), (unsigned)bans.size());
	}
};

/* ------------------------------------------------------------------ */
/* Q AOP / AVOICE <#chan> <nick> <ON|OFF>                             */
/* ------------------------------------------------------------------ */

class CommandGalaxyAutoMode : public Command
{
	bool voice;
 public:
	CommandGalaxyAutoMode(Module *c, bool v) : Command(c, v ? "galaxynet/avoice" : "galaxynet/aop", 3, 3), voice(v)
	{
		this->SetDesc(v ? _("Sets auto-voice for a user") : _("Sets auto-op for a user"));
		this->SetSyntax(_("\037#channel\037 \037nick\037 {ON|OFF}"));
	}

	void Execute(CommandSource &source, const std::vector<Anope::string> &params) anope_override
	{
		ChannelInfo *ci = ChannelInfo::Find(params[0]);
		if (!ci)
		{
			source.Reply(CHAN_X_NOT_REGISTERED, params[0].c_str());
			return;
		}
		if (!HasPriv(source, ci, "Q_AUTOMODES"))
		{
			source.Reply(ACCESS_DENIED);
			return;
		}
		NickAlias *na = NickAlias::Find(params[1]);
		if (!na)
		{
			source.Reply(NICK_X_NOT_REGISTERED, params[1].c_str());
			return;
		}
		if (!params[2].equals_ci("ON") && !params[2].equals_ci("OFF"))
		{
			this->OnSyntaxError(source, "");
			return;
		}
		bool on = params[2].equals_ci("ON");
		if (on && GalaxyLevel(ci, na->nc) == 0)
		{
			source.Reply(_("\002%s\002 is not on the user list of \002%s\002."), na->nick.c_str(), ci->name.c_str());
			return;
		}

		SerializableExtensibleItem<Anope::string> &item = voice ? ext->avoice : ext->aop;
		Anope::string cur = item.HasExt(ci) ? *item.Get(ci) : "";
		item.Set(ci, WordListSet(cur, na->nc->display, on));
		source.Reply(_("Auto-%s for \002%s\002 on \002%s\002 is now \002%s\002."), voice ? "voice" : "op",
			na->nc->display.c_str(), ci->name.c_str(), on ? "ON" : "OFF");

		/* Apply right away if they are in the channel */
		if (on && ci->c)
			for (Channel::ChanUserList::iterator it = ci->c->users.begin(); it != ci->c->users.end(); ++it)
				if (it->first->Account() == na->nc)
					ci->c->SetMode(ci->WhoSends(), voice ? "VOICE" : "OP", it->first->GetUID());
	}
};

/* ------------------------------------------------------------------ */
/* Q DEOPNU <#chan>  - deop every op without the access for it        */
/* ------------------------------------------------------------------ */

class CommandGalaxyDeopNU : public Command
{
 public:
	CommandGalaxyDeopNU(Module *c) : Command(c, "galaxynet/deopnu", 1, 1)
	{
		this->SetDesc(_("Deops all unqualified operators"));
		this->SetSyntax(_("\037#channel\037"));
	}

	void Execute(CommandSource &source, const std::vector<Anope::string> &params) anope_override
	{
		Channel *c = Channel::Find(params[0]);
		if (!c || !c->ci)
		{
			source.Reply(c ? CHAN_X_NOT_REGISTERED : CHAN_X_NOT_IN_USE, params[0].c_str());
			return;
		}
		if (!HasPriv(source, c->ci, "Q_AUTOMODES"))
		{
			source.Reply(ACCESS_DENIED);
			return;
		}
		unsigned n = 0;
		for (Channel::ChanUserList::iterator it = c->users.begin(); it != c->users.end(); ++it)
		{
			User *u = it->first;
			if (u->server->IsULined() || !c->HasUserStatus(u, "OP"))
				continue;
			if (c->ci->AccessFor(u).HasPriv("OPME"))
				continue;
			c->RemoveMode(c->ci->WhoSends(), "OP", u->GetUID());
			++n;
		}
		source.Reply(_("Deopped %u unqualified operator(s) on \002%s\002."), n, c->name.c_str());
	}
};

/* ------------------------------------------------------------------ */
/* Q CLEAR <#chan> - modes, bans, ops and voices in one go            */
/* ------------------------------------------------------------------ */

class CommandGalaxyClear : public Command
{
	Anope::string what; /* all, bans, ops, voices */

	/* Removes a status mode from everyone who has it, except services and
	 * users with a higher Q level than the requester. Returns the count. */
	unsigned ClearStatus(CommandSource &source, ChannelInfo *ci, const Anope::string &mode)
	{
		Channel *c = ci->c;
		int mylevel = source.HasPriv("chanserv/administration") ? 10000 : GalaxyLevel(ci, source.nc);
		std::vector<User *> targets;
		for (Channel::ChanUserList::iterator it = c->users.begin(); it != c->users.end(); ++it)
		{
			User *u = it->first;
			if (u->server->IsULined() || !c->HasUserStatus(u, mode))
				continue;
			if (u->Account() && u->Account() != source.nc && GalaxyLevel(ci, u->Account()) > mylevel)
				continue;
			targets.push_back(u);
		}
		for (unsigned i = 0; i < targets.size(); ++i)
			c->RemoveMode(ci->WhoSends(), mode, targets[i]->GetUID());
		return targets.size();
	}

 public:
	CommandGalaxyClear(Module *c, const Anope::string &w) : Command(c, "galaxynet/clear" + (w == "all" ? Anope::string() : w), 1, 1), what(w)
	{
		if (w == "all")
			this->SetDesc(_("Clears all modes, bans, ops and voices"));
		else if (w == "bans")
			this->SetDesc(_("Clears all bans"));
		else if (w == "ops")
			this->SetDesc(_("Deops everyone"));
		else
			this->SetDesc(_("Devoices everyone"));
		this->SetSyntax(_("\037#channel\037"));
	}

	void Execute(CommandSource &source, const std::vector<Anope::string> &params) anope_override
	{
		ChannelInfo *ci = ChannelInfo::Find(params[0]);
		if (!ci || !ci->c)
		{
			source.Reply(ci ? CHAN_X_NOT_IN_USE : CHAN_X_NOT_REGISTERED, params[0].c_str());
			return;
		}
		if (!HasPriv(source, ci, "MODE"))
		{
			source.Reply(ACCESS_DENIED);
			return;
		}

		Anope::string done;
		if (what == "all")
		{
			/* plain channel modes, via the (hidden) MODE command */
			Command::Run(source, "MODE " + ci->name + " CLEAR");
			done = "modes, ";
		}
		if (what == "all" || what == "bans")
		{
			std::vector<Anope::string> bans = ci->c->GetModeList("BAN");
			for (unsigned i = 0; i < bans.size(); ++i)
				ci->c->RemoveMode(ci->WhoSends(), "BAN", bans[i]);
			done += stringify(bans.size()) + " ban(s), ";
		}
		if (what == "all" || what == "ops")
			done += stringify(ClearStatus(source, ci, "OP")) + " op(s), ";
		if (what == "all" || what == "voices")
			done += stringify(ClearStatus(source, ci, "VOICE")) + " voice(s), ";
		done = done.substr(0, done.length() - 2);
		source.Reply(_("Cleared %s on \002%s\002."), done.c_str(), ci->name.c_str());
	}
};

/* ------------------------------------------------------------------ */
/* Q CYCLE <#chan>                                                    */
/* ------------------------------------------------------------------ */

class CommandGalaxyCycle : public Command
{
 public:
	CommandGalaxyCycle(Module *c) : Command(c, "galaxynet/cycle", 1, 1)
	{
		this->SetDesc(_("Makes Q part and rejoin the channel"));
		this->SetSyntax(_("\037#channel\037"));
	}

	void Execute(CommandSource &source, const std::vector<Anope::string> &params) anope_override
	{
		Channel *c = Channel::Find(params[0]);
		if (!c || !c->ci)
		{
			source.Reply(c ? CHAN_X_NOT_REGISTERED : CHAN_X_NOT_IN_USE, params[0].c_str());
			return;
		}
		if (!HasPriv(source, c->ci, "Q_CYCLE"))
		{
			source.Reply(ACCESS_DENIED);
			return;
		}
		BotInfo *bi = c->ci->bi;
		if (!bi || !c->FindUser(bi))
		{
			source.Reply(_("Q is not on \002%s\002."), c->name.c_str());
			return;
		}
		bi->Part(c, "Cycling");
		/* Parting may have destroyed an otherwise empty channel */
		Channel *nc = Channel::Find(params[0]);
		if (nc)
		{
			ChannelStatus status(Config->GetModule("botserv")->Get<const Anope::string>("botmodes"));
			bi->Join(nc, &status);
		}
		source.Reply(_("Cycled \002%s\002."), params[0].c_str());
	}
};

/* ------------------------------------------------------------------ */
/* Q CHANSUP <ON|OFF> - whether you may be listed as a NOVA supporter */
/* ------------------------------------------------------------------ */

class CommandGalaxyChanSup : public Command
{
 public:
	CommandGalaxyChanSup(Module *c) : Command(c, "galaxynet/chansup", 0, 1)
	{
		this->SetDesc(_("Allow or refuse being a channel supporter"));
		this->SetSyntax(_("[ON|OFF]"));
	}

	void Execute(CommandSource &source, const std::vector<Anope::string> &params) anope_override
	{
		if (!params.empty())
		{
			if (params[0].equals_ci("ON"))
				ext->nochansup.Unset(source.nc);
			else if (params[0].equals_ci("OFF"))
				ext->nochansup.Set(source.nc, true);
			else
			{
				this->OnSyntaxError(source, "");
				return;
			}
		}
		source.Reply(_("Channel support is \002%s\002 for %s."), ext->nochansup.HasExt(source.nc) ? "OFF" : "ON", source.nc->display.c_str());
	}
};

/* ------------------------------------------------------------------ */
/* NOVA - channel registration by application with 6 supporters       */
/* ------------------------------------------------------------------ */

class CommandGalaxyNova : public Command
{
	static void Notify(const Anope::string &account, const Anope::string &from, const Anope::string &msg)
	{
		ServiceReference<MemoServService> ms("MemoServService", "MemoServ");
		if (ms)
			ms->Send(from, account, msg, true);
		NickAlias *na = NickAlias::Find(account);
		if (na)
			for (std::list<User *>::const_iterator it = na->nc->users.begin(); it != na->nc->users.end(); ++it)
			{
				BotInfo *bi = BotInfo::Find(from, true);
				if (bi)
					(*it)->SendMessage(bi, msg);
			}
	}

	void DoRegister(CommandSource &source, const std::vector<Anope::string> &params)
	{
		unsigned need = Config->GetModule(this->owner)->Get<unsigned>("nova_supporters", "6");
		if (params.size() < 2 + need)
		{
			source.Reply(_("You MUST include %u of your supporters' nicknames."), need);
			source.Reply(_("Syntax: \002REGISTER #channel supporter1 ... supporter%u\002"), need);
			return;
		}

		const Anope::string &chan = params[1];
		if (chan[0] != '#' || !IRCD->IsChannelValid(chan))
		{
			source.Reply(CHAN_X_INVALID, chan.c_str());
			return;
		}
		if (ChannelInfo::Find(chan))
		{
			source.Reply(_("Channel \002%s\002 is already registered."), chan.c_str());
			return;
		}
		if (ext->novaapp.HasExt(source.nc))
		{
			source.Reply(_("You already have an application pending: \002%s\002"), ext->novaapp.Get(source.nc)->c_str());
			return;
		}
		/* No two pending applications for the same channel */
		for (nickcore_map::const_iterator it = NickCoreList->begin(); it != NickCoreList->end(); ++it)
		{
			Anope::string *app = ext->novaapp.Get(it->second);
			if (app)
			{
				Anope::string other;
				spacesepstream(*app).GetToken(other);
				if (other.equals_ci(chan))
				{
					source.Reply(_("There is already an application pending for \002%s\002."), chan.c_str());
					return;
				}
			}
		}

		std::set<NickCore *> seen;
		Anope::string supporters;
		for (unsigned i = 2; i < params.size(); ++i)
		{
			NickAlias *na = NickAlias::Find(params[i]);
			if (!na)
			{
				source.Reply(_("Supporter \002%s\002 is not a registered nickname. Your support nickname must be registered with NS."), params[i].c_str());
				return;
			}
			if (na->nc == static_cast<NickCore *>(source.nc))
			{
				source.Reply(_("You cannot support your own application."));
				return;
			}
			if (ext->nochansup.HasExt(na->nc))
			{
				source.Reply(_("\002%s\002 does not accept being a channel supporter (CHANSUP OFF)."), na->nick.c_str());
				return;
			}
			if (!seen.insert(na->nc).second)
			{
				source.Reply(_("Supporter \002%s\002 is listed more than once."), na->nc->display.c_str());
				return;
			}
			supporters += " " + na->nc->display;
		}
		if (seen.size() < need)
		{
			source.Reply(_("You MUST include %u different supporters."), need);
			return;
		}

		ext->novaapp.Set(source.nc, chan + " " + stringify(Anope::CurTime) + supporters);
		Log(LOG_COMMAND, source, this) << "NOVA application for " << chan << " supporters:" << supporters;
		source.Reply(_("Your application for \002%s\002 has been submitted. A GalaxyNet administrator will review it."), chan.c_str());

		/* Tell the supporters they were named */
		spacesepstream sup(supporters);
		Anope::string s;
		while (sup.GetToken(s))
			Notify(s, source.service->nick, "You have been named as a supporter of " + chan + " by " + source.nc->display + ".");
	}

	NickCore *FindApp(const Anope::string &chan)
	{
		for (nickcore_map::const_iterator it = NickCoreList->begin(); it != NickCoreList->end(); ++it)
		{
			Anope::string *app = ext->novaapp.Get(it->second);
			if (!app)
				continue;
			Anope::string c;
			spacesepstream(*app).GetToken(c);
			if (c.equals_ci(chan))
				return it->second;
		}
		return NULL;
	}

 public:
	CommandGalaxyNova(Module *c) : Command(c, "galaxynet/nova", 1, 20)
	{
		this->SetDesc(_("Channel registration"));
		this->SetSyntax(_("REGISTER \037#channel\037 \037supporter1\037 ... \037supporter6\037"));
		this->SetSyntax(_("STATUS"));
		this->SetSyntax(_("CANCEL"));
		this->SetSyntax(_("LIST | APPROVE \037#channel\037 | REJECT \037#channel\037 [\037reason\037]  (staff)"));
	}

	void Execute(CommandSource &source, const std::vector<Anope::string> &params) anope_override
	{
		const Anope::string &sub = params[0];
		bool staff = source.HasPriv("nova/admin");

		if (sub.equals_ci("REGISTER"))
			DoRegister(source, params);
		else if (sub.equals_ci("STATUS") || sub.equals_ci("CANCEL"))
		{
			Anope::string *app = ext->novaapp.Get(source.nc);
			if (!app)
				source.Reply(_("You have no pending application."));
			else if (sub.equals_ci("CANCEL"))
			{
				ext->novaapp.Unset(source.nc);
				source.Reply(_("Your application has been withdrawn."));
			}
			else
			{
				Anope::string c;
				spacesepstream(*app).GetToken(c);
				source.Reply(_("Your application for \002%s\002 is pending review."), c.c_str());
			}
		}
		else if (sub.equals_ci("LIST") && staff)
		{
			unsigned n = 0;
			for (nickcore_map::const_iterator it = NickCoreList->begin(); it != NickCoreList->end(); ++it)
			{
				Anope::string *app = ext->novaapp.Get(it->second);
				if (!app)
					continue;
				spacesepstream sep(*app);
				Anope::string chan, ts, rest;
				sep.GetToken(chan);
				sep.GetToken(ts);
				rest = sep.GetRemaining();
				time_t when = 0;
				try { when = convertTo<time_t>(ts); } catch (const ConvertException &) { }
				source.Reply(" %2u. %-20s by %-15s on %s  supporters: %s", ++n, chan.c_str(), it->second->display.c_str(),
					Anope::strftime(when, source.GetAccount(), true).c_str(), rest.c_str());
			}
			source.Reply(_("End of list - %u application(s)."), n);
		}
		else if ((sub.equals_ci("APPROVE") || sub.equals_ci("REJECT")) && staff && params.size() > 1)
		{
			NickCore *nc = FindApp(params[1]);
			if (!nc)
			{
				source.Reply(_("No pending application for \002%s\002."), params[1].c_str());
				return;
			}
			ext->novaapp.Unset(nc);

			if (sub.equals_ci("REJECT"))
			{
				Anope::string reason = params.size() > 2 ? params[2] : "no reason given";
				for (unsigned i = 3; i < params.size(); ++i)
					reason += " " + params[i];
				Notify(nc->display, source.service->nick, "Your application for " + params[1] + " was rejected: " + reason);
				Log(LOG_ADMIN, source, this) << "REJECT " << params[1] << " (" << reason << ")";
				source.Reply(_("Application for \002%s\002 rejected."), params[1].c_str());
				return;
			}

			if (ChannelInfo::Find(params[1]))
			{
				source.Reply(_("Channel \002%s\002 is already registered."), params[1].c_str());
				return;
			}

			ChannelInfo *ci = new ChannelInfo(params[1]);
			ci->SetFounder(nc);
			ci->desc = "Registered via NOVA";
			Channel *c = Channel::Find(params[1]);
			if (c && !c->topic.empty())
			{
				ci->last_topic = c->topic;
				ci->last_topic_setter = c->topic_setter;
				ci->last_topic_time = c->topic_time;
			}
			FOREACH_MOD(OnChanRegistered, (ci));
			if (c)
				c->CheckModes();

			Log(LOG_ADMIN, source, this) << "APPROVE " << params[1] << " for " << nc->display;
			Notify(nc->display, source.service->nick, "Congratulations! Your channel " + params[1] + " has been registered. You are now its owner (level 500) on Q.");
			source.Reply(_("Channel \002%s\002 registered to \002%s\002."), params[1].c_str(), nc->display.c_str());
		}
		else
			this->OnSyntaxError(source, "");
	}

	bool OnHelp(CommandSource &source, const Anope::string &) anope_override
	{
		this->SendSyntax(source);
		source.Reply(" ");
		source.Reply(_("NOVA handles channel registration applications.\n"
			" \n"
			"You MUST include 6 of your supporters' nicknames, and\n"
			"each supporter nickname must be registered with NS.\n"
			"Supporters can refuse with /MSG Q CHANSUP OFF.\n"
			" \n"
			"Example: /MSG NOVA REGISTER #mychan nick1 nick2 nick3 nick4 nick5 nick6"));
		return true;
	}
};

/* ------------------------------------------------------------------ */
/* Module                                                             */
/* ------------------------------------------------------------------ */

class GalaxyNet : public Module
{
	GalaxyExt exts;
	CommandGalaxyVersion cmd_version;
	CommandGalaxyRegister cmd_register;
	CommandGalaxyAccess cmd_access;
	CommandGalaxyOpme cmd_opme, cmd_deopme;
	CommandGalaxyRemoveMe cmd_removeme;
	CommandGalaxyBans cmd_bans;
	CommandGalaxyAutoMode cmd_aop, cmd_avoice;
	CommandGalaxyDeopNU cmd_deopnu;
	CommandGalaxyCycle cmd_cycle;
	CommandGalaxyClear cmd_clear, cmd_clearbans, cmd_clearops, cmd_clearvoice;
	CommandGalaxyChanSup cmd_chansup;
	CommandGalaxyNova cmd_nova;

 public:
	GalaxyNet(const Anope::string &modname, const Anope::string &creator) : Module(modname, creator, THIRD),
		exts(this), cmd_version(this), cmd_register(this), cmd_access(this),
		cmd_opme(this, false), cmd_deopme(this, true), cmd_removeme(this), cmd_bans(this),
		cmd_aop(this, false), cmd_avoice(this, true), cmd_deopnu(this), cmd_cycle(this), cmd_clear(this, "all"), cmd_clearbans(this, "bans"),
		cmd_clearops(this, "ops"), cmd_clearvoice(this, "voices"),
		cmd_chansup(this), cmd_nova(this)
	{
		this->SetAuthor("galaxynet-revival");
		this->SetVersion("1.0");
		ext = &exts;
	}

	~GalaxyNet()
	{
		ext = NULL;
	}

	/* Per-user AOP / AVOICE, applied whenever Anope sets modes on join */
	void OnSetCorrectModes(User *user, Channel *chan, AccessGroup &access, bool &give_modes, bool &take_modes) anope_override
	{
		if (!give_modes || !chan->ci || !user->Account())
			return;
		const Anope::string &acc = user->Account()->display;
		if (ext->aop.HasExt(chan->ci) && InWordList(*ext->aop.Get(chan->ci), acc))
			chan->SetMode(chan->ci->WhoSends(), "OP", user->GetUID());
		else if (ext->avoice.HasExt(chan->ci) && InWordList(*ext->avoice.Get(chan->ci), acc))
			chan->SetMode(chan->ci->WhoSends(), "VOICE", user->GetUID());
	}

	/* MS NOTE #chan: sending a channel note needs Q's MEMO level
	 * (SET #chan CHANNOTELVL n); SET #chan NOCHANNOTES ON disables them. */
	EventReturn OnPreCommand(CommandSource &source, Command *command, std::vector<Anope::string> &params) anope_override
	{
		if (command->name != "memoserv/send" || !source.nc || params.empty() || params[0][0] != '#')
			return EVENT_CONTINUE;
		ChannelInfo *ci = ChannelInfo::Find(params[0]);
		if (!ci || source.HasPriv("memoserv/no-limit"))
			return EVENT_CONTINUE;
		if (ci->GetLevel("MEMO") == ACCESS_INVALID)
		{
			source.Reply(_("Channel notes are disabled on \002%s\002."), ci->name.c_str());
			return EVENT_STOP;
		}
		if (!ci->AccessFor(source.nc).HasPriv("MEMO"))
		{
			source.Reply(_("You need level %d on \002%s\002 to send channel notes."), ci->GetLevel("MEMO"), ci->name.c_str());
			return EVENT_STOP;
		}
		return EVENT_CONTINUE;
	}

	/* Keep AOP/AVOICE lists tidy when an account goes away */
	void OnDelCore(NickCore *nc) anope_override
	{
		for (registered_channel_map::const_iterator it = RegisteredChannelList->begin(); it != RegisteredChannelList->end(); ++it)
		{
			ChannelInfo *ci = it->second;
			if (ext->aop.HasExt(ci))
				ext->aop.Set(ci, WordListSet(*ext->aop.Get(ci), nc->display, false));
			if (ext->avoice.HasExt(ci))
				ext->avoice.Set(ci, WordListSet(*ext->avoice.Get(ci), nc->display, false));
		}
	}
};

MODULE_INIT(GalaxyNet)
