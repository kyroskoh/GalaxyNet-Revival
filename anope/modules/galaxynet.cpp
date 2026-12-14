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
 *   galaxynet/set         Q SET <#chan> CHANINFO|DEFMODE|DEFTOPIC|NOOP|STRICTMODE|STRICTOPS|STRICTTOPIC|CHANNOTELVL|NOCHANNOTES
 *   galaxynet/status      Q STATUS <#chan>
 *   galaxynet/channotelvl Q CHANNOTELVL <#chan> <level>
 *   (hooks)               MS NOTE #chan obeys CHANNOTELVL / NOCHANNOTES; NOOP keeps everyone deopped
 *   (mail)                NS REGISTER and NOVA APPROVE send the galaxynet.conf mail templates
 *   galaxynet/chansup     Q CHANSUP <ON|OFF>
 *   galaxynet/nova        NOVA REGISTER / LIST / APPROVE / REJECT / STATUS
 *
 * Build: copy into anope/modules/third/ and rebuild Anope.
 */

#include "module.h"
#include "modules/sql.h"
#include "modules/pseudoclients/memoserv.h"
#include "modules/cs_mode.h"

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
/* Mail templates (galaxynet.conf: auth_*, welcome_*, chanreg_*)       */
/*   %n nick  %p password  %e e-mail  %c channel  %N network name      */
/*   %S NS's nick  %Q Q's nick  %H services server                    */
/*   %G guidelines_url  %B botflag_url  %W website_url  %M cservice_email */
/* Anope strips leading spaces from config lines, so a line may start */
/* with '|' to keep its indentation: the '|' itself is removed.       */
/* ------------------------------------------------------------------ */

static Anope::string Fill(Configuration::Block *conf, const Anope::string &raw, NickCore *nc, const Anope::string &pass, const Anope::string &chan)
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
			case 'c': out += chan; break;
			case 'N': out += Config->GetBlock("networkinfo")->Get<const Anope::string>("networkname"); break;
			case 'S': out += Config->GetModule("nickserv")->Get<const Anope::string>("client"); break;
			case 'Q': out += Config->GetModule("chanserv")->Get<const Anope::string>("client"); break;
			case 'H': out += Me->GetName(); break;
			case 'G': out += conf->Get<const Anope::string>("guidelines_url"); break;
			case 'B': out += conf->Get<const Anope::string>("botflag_url"); break;
			case 'W': out += conf->Get<const Anope::string>("website_url"); break;
			case 'M': out += conf->Get<const Anope::string>("cservice_email"); break;
			case '%': out += '%'; break;
			default: out += '%'; out += text[i];
		}
	}
	return out;
}

/* Sends template <which>_subject / <which>_message; false if mail is off or the template is empty */
static bool SendTemplate(Module *me, const Anope::string &which, NickCore *nc, const Anope::string &pass, const Anope::string &chan = "")
{
	if (!Config->GetBlock("mail")->Get<bool>("usemail"))
		return false;
	Configuration::Block *conf = Config->GetModule(me);
	const Anope::string &subject = conf->Get<const Anope::string>(which + "_subject");
	const Anope::string &message = conf->Get<const Anope::string>(which + "_message");
	if (subject.empty() || message.empty())
		return false;
	return Mail::Send(nc, Fill(conf, subject, nc, pass, chan), Fill(conf, message, nc, pass, chan));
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
	SerializableExtensibleItem<bool> noop;              /* ChannelInfo: SET NOOP ON             */
	SerializableExtensibleItem<bool> loosemode;         /* ChannelInfo: SET STRICTMODE OFF      */
	SerializableExtensibleItem<Anope::string> defmode;  /* ChannelInfo: SET DEFMODE             */
	SerializableExtensibleItem<int> notelvl;            /* ChannelInfo: CHANNOTELVL before NOCHANNOTES ON */
	SerializableExtensibleItem<Anope::string> permapp;  /* NickCore: pending NS PERM application "nick time reason" */
	SerializableExtensibleItem<Anope::string> permnote; /* NickAlias: why / by whom it never expires */
	SerializableExtensibleItem<Anope::string> novarej;  /* NickCore: last rejected NOVA application "#chan time reason" */
	SerializableExtensibleItem<Anope::string> lostpass; /* NickCore: LOSTPASS code "code time" */
	SerializableExtensibleItem<Anope::string> emailchg; /* NickCore: EMAIL change waiting for its code "address code time" */
	SerializableExtensibleItem<Anope::string> botapp;   /* NickCore (owner): pending BOTFLAG application "bot time purpose" */
	SerializableExtensibleItem<Anope::string> botflag;  /* NickCore (bot): "owner time approver" */
	SerializableExtensibleItem<Anope::string> transfer; /* ChannelInfo: pending TRANSFER "newowner time accepted" */
	SerializableExtensibleItem<bool> spamnoop;          /* ChannelInfo: NOOP set by Spam-Com (owners cannot lift it) */
	SerializableExtensibleItem<Anope::string> spamlog;  /* ChannelInfo: Spam-Com actions, newest last, "time|by|action|reason" lines */
	SerializableExtensibleItem<Anope::string> training; /* NickCore: helper training "mentor start end status by when" */
	SerializableExtensibleItem<Anope::string> trainnotes; /* NickCore: training notes, "time|by|text" lines */

	GalaxyExt(Module *m)
		: aop(m, "GALAXY_AOP"), avoice(m, "GALAXY_AVOICE"),
		  novaapp(m, "GALAXY_NOVA_APP"), nochansup(m, "GALAXY_NOCHANSUP"),
		  noop(m, "GALAXY_NOOP"), loosemode(m, "GALAXY_LOOSEMODE"), defmode(m, "GALAXY_DEFMODE"),
		  notelvl(m, "GALAXY_NOTELVL"), permapp(m, "GALAXY_PERM_APP"), permnote(m, "GALAXY_PERM_NOTE"),
		  novarej(m, "GALAXY_NOVA_REJECTED"), lostpass(m, "GALAXY_LOSTPASS"), emailchg(m, "GALAXY_EMAIL_CHANGE"),
		  botapp(m, "GALAXY_BOT_APP"), botflag(m, "GALAXY_BOT_FLAG"),
		  transfer(m, "GALAXY_TRANSFER"), spamnoop(m, "GALAXY_SPAM_NOOP"), spamlog(m, "GALAXY_SPAM_LOG"),
		  training(m, "GALAXY_TRAINING"), trainnotes(m, "GALAXY_TRAINING_NOTES") { }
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
		bool mailed = SendTemplate(this->owner, "auth", na->nc, pass);
		if (mailed)
			SendTemplate(this->owner, "welcome", na->nc, pass);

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
			if (!deop && ext->noop.HasExt(c->ci))
			{
				if (!params.empty())
					source.Reply(_("\002%s\002 is set to NOOP: nobody may be opped."), c->name.c_str());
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
		if (on && ci->c && !(ext->noop.HasExt(ci) && !voice))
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
		else if (w == "modes")
			this->SetDesc(_("Clears channel modes"));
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
		if (what == "all" || what == "modes")
		{
			/* plain channel modes, via the (hidden) MODE command */
			Command::Run(source, "MODE " + ci->name + " CLEAR");
			done = "modes, ";
		}
		if (what == "modes")
		{
			source.Reply(_("Cleared modes on \002%s\002."), ci->name.c_str());
			return;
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

/* ------------------------------------------------------------------ */
/* NS PASS <old> <new> - the old password is checked first            */
/* ------------------------------------------------------------------ */

class GalaxyPassRequest : public IdentifyRequest
{
	CommandSource source;
	Command *cmd;
	Anope::string newpass;

 public:
	GalaxyPassRequest(Module *o, CommandSource &s, Command *c, const Anope::string &acc, const Anope::string &oldpass, const Anope::string &np)
		: IdentifyRequest(o, acc, oldpass), source(s), cmd(c), newpass(np) { }

	void OnSuccess() anope_override
	{
		NickAlias *na = NickAlias::Find(GetAccount());
		if (!na || !source.GetUser())
			return;
		NickCore *nc = na->nc;
		unsigned passlen = Config->GetModule("nickserv")->Get<unsigned>("passlen", "32");
		if (newpass.equals_ci(nc->display) || newpass.equals_ci(source.GetNick())
			|| (Config->GetBlock("options")->Get<bool>("strictpasswords") && newpass.length() < 5))
		{
			source.Reply(MORE_OBSCURE_PASSWORD);
			return;
		}
		if (newpass.length() > passlen)
		{
			source.Reply(PASSWORD_TOO_LONG, passlen);
			return;
		}
		Log(LOG_COMMAND, source, cmd) << "to change their password";
		Anope::Encrypt(newpass, nc->pass);
		source.Reply(_("Password for \002%s\002 changed."), nc->display.c_str());
	}

	void OnFail() anope_override
	{
		Log(LOG_COMMAND, source, cmd) << "and gave a wrong old password for " << GetAccount();
		source.Reply(PASSWORD_INCORRECT);
		if (source.GetUser())
			source.GetUser()->BadPassword();
	}
};

class CommandGalaxyPass : public Command
{
 public:
	CommandGalaxyPass(Module *c) : Command(c, "galaxynet/pass", 2, 2)
	{
		this->SetDesc(_("Changes your password"));
		this->SetSyntax(_("\037old-password\037 \037new-password\037"));
	}

	void Execute(CommandSource &source, const std::vector<Anope::string> &params) anope_override
	{
		if (Anope::ReadOnly)
		{
			source.Reply(READ_ONLY_MODE);
			return;
		}
		if (!source.nc)
		{
			source.Reply(NICK_IDENTIFY_REQUIRED);
			return;
		}
		GalaxyPassRequest *req = new GalaxyPassRequest(owner, source, this, source.nc->display, params[0], params[1]);
		FOREACH_MOD(OnCheckAuthentication, (source.GetUser(), req));
		req->Dispatch();
	}

	bool OnHelp(CommandSource &source, const Anope::string &) anope_override
	{
		this->SendSyntax(source);
		source.Reply(" ");
		source.Reply(_("Changes your password. Give the old one first: it is\n"
			"checked before the new one is set."));
		return true;
	}
};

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

static time_t ToTime(const Anope::string &v)
{
	try { return convertTo<time_t>(v); }
	catch (const ConvertException &) { return 0; }
}

/* how long a rejected channel waits before it may be applied for again */
static time_t ReapplyWait(Module *m)
{
	return Config->GetModule(m)->Get<time_t>("nova_reapply_wait", "14d");
}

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

	static ChannelInfo *Register(const Anope::string &chan, NickCore *nc, const Anope::string &desc)
	{
		ChannelInfo *ci = new ChannelInfo(chan);
		ci->SetFounder(nc);
		ci->desc = desc;
		Channel *c = Channel::Find(chan);
		if (c && !c->topic.empty())
		{
			ci->last_topic = c->topic;
			ci->last_topic_setter = c->topic_setter;
			ci->last_topic_time = c->topic_time;
		}
		FOREACH_MOD(OnChanRegistered, (ci));
		if (c)
			c->CheckModes();
		return ci;
	}

	/* FORCEREGISTER <#chan> [#chan ...] <rnick>: network admins register channels
	 * (also #a,#b) to a registered nick at once, with no application, supporters,
	 * or the limits on pending and rejected applications */
	void DoForce(CommandSource &source, const std::vector<Anope::string> &params)
	{
		if (!source.HasCommand("nova/forceregister"))
		{
			source.Reply(ACCESS_DENIED);
			return;
		}
		if (params.size() < 3)
		{
			source.Reply(_("Syntax: \002FORCEREGISTER \037#channel\037 [\037#channel\037 ...] \037rnick\037\002"));
			return;
		}
		const Anope::string &rnick = params.back();
		NickAlias *na = NickAlias::Find(rnick);
		if (!na)
		{
			source.Reply(NICK_X_NOT_REGISTERED, rnick.c_str());
			return;
		}
		NickCore *nc = na->nc;
		std::vector<Anope::string> chans;
		for (unsigned i = 1; i + 1 < params.size(); ++i)
		{
			commasepstream cs(params[i]);
			Anope::string c;
			while (cs.GetToken(c))
				if (!c.empty())
					chans.push_back(c);
		}
		unsigned done = 0;
		for (unsigned i = 0; i < chans.size(); ++i)
		{
			const Anope::string &chan = chans[i];
			if (chan[0] != '#' || !IRCD->IsChannelValid(chan))
			{
				source.Reply(CHAN_X_INVALID, chan.c_str());
				continue;
			}
			if (ChannelInfo::Find(chan))
			{
				source.Reply(_("Channel \002%s\002 is already registered."), chan.c_str());
				continue;
			}
			/* a pending application for it is closed, and its applicant told */
			NickCore *applicant = FindApp(chan);
			if (applicant)
			{
				ext->novaapp.Unset(applicant);
				if (applicant != nc)
					Notify(applicant->display, source.service->nick, "Your application for " + chan +
						" was closed: the network admins registered the channel to " + nc->display + ".");
			}
			ChannelInfo *ci = Register(chan, nc, "Registered by the network admins");
			Log(LOG_ADMIN, source, this) << "FORCEREGISTER " << chan << " for " << nc->display;
			SendTemplate(this->owner, "chanreg", nc, "", ci->name);
			Notify(nc->display, source.service->nick, "The network admins registered " + chan +
				" to you. You are now its owner (level 500) on Q.");
			source.Reply(_("Channel \002%s\002 registered to \002%s\002."), chan.c_str(), nc->display.c_str());
			++done;
		}
		if (chans.size() > 1)
			source.Reply(_("%u of %u channel(s) registered to \002%s\002."), done, static_cast<unsigned>(chans.size()), nc->display.c_str());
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
		/* GalaxyNet: a rejected channel may be applied for again after 14 days (nova_reapply_wait) */
		for (nickcore_map::const_iterator it = NickCoreList->begin(); it != NickCoreList->end(); ++it)
		{
			Anope::string *rej = ext->novarej.Get(it->second);
			if (!rej)
				continue;
			Anope::string rchan, rtime, reason;
			spacesepstream ss(*rej);
			ss.GetToken(rchan); ss.GetToken(rtime); reason = ss.GetRemaining();
			time_t when = ToTime(rtime), until = when + ReapplyWait(this->owner);
			if (rchan.equals_ci(chan) && until > Anope::CurTime)
			{
				source.Reply(_("The application for \002%s\002 was rejected on %s: %s"), rchan.c_str(),
					Anope::strftime(when, source.nc, true).c_str(), reason.c_str());
				source.Reply(_("It may be applied for again from %s."), Anope::strftime(until, source.nc, true).c_str());
				return;
			}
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
		source.Reply(_("Your application for \002%s\002 has been submitted. A %s administrator will review it."), chan.c_str(),
			Config->GetBlock("networkinfo")->Get<const Anope::string>("networkname").c_str());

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
		this->SetSyntax(_("FORCEREGISTER \037#channel\037 [\037#channel\037 ...] \037rnick\037  (network admins)"));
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
			Anope::string *rej = ext->novaapp.HasExt(source.nc) ? NULL : ext->novarej.Get(source.nc);
			if (!app && rej)
			{
				Anope::string rchan, rtime, reason;
				spacesepstream ss(*rej);
				ss.GetToken(rchan); ss.GetToken(rtime); reason = ss.GetRemaining();
				time_t until = ToTime(rtime) + ReapplyWait(this->owner);
				source.Reply(_("Your application for \002%s\002 was rejected: %s"), rchan.c_str(), reason.c_str());
				if (until > Anope::CurTime)
					source.Reply(_("You may apply for it again from %s."), Anope::strftime(until, source.nc, true).c_str());
			}
			else if (!app)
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
				ext->novarej.Set(nc, params[1] + " " + stringify(Anope::CurTime) + " " + reason);
				Notify(nc->display, source.service->nick, "Your application for " + params[1] + " was rejected: " + reason +
					". You may apply again from " + Anope::strftime(Anope::CurTime + ReapplyWait(this->owner), nc) + ".");
				Log(LOG_ADMIN, source, this) << "REJECT " << params[1] << " (" << reason << ")";
				source.Reply(_("Application for \002%s\002 rejected."), params[1].c_str());
				return;
			}

			if (ChannelInfo::Find(params[1]))
			{
				source.Reply(_("Channel \002%s\002 is already registered."), params[1].c_str());
				return;
			}

			ChannelInfo *ci = Register(params[1], nc, "Registered via NOVA");
			Log(LOG_ADMIN, source, this) << "APPROVE " << params[1] << " for " << nc->display;
			SendTemplate(this->owner, "chanreg", nc, "", ci->name);
			Notify(nc->display, source.service->nick, "Congratulations! Your channel " + params[1] + " has been registered. You are now its owner (level 500) on Q.");
			source.Reply(_("Channel \002%s\002 registered to \002%s\002."), params[1].c_str(), nc->display.c_str());
		}
		else if (sub.equals_ci("FORCEREGISTER"))
			DoForce(source, params);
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
			"Example: /MSG NOVA REGISTER #mychan nick1 nick2 nick3 nick4 nick5 nick6\n"
			" \n"
			"Network admins register channels to a registered nick at once, with\n"
			"no application or supporters: \002FORCEREGISTER \037#channel\037 \037rnick\037\002"));
		return true;
	}
};


/* ------------------------------------------------------------------ */
/* Q CHANNOTELVL <#chan> <level>  (499; who may MS NOTE the channel)  */
/* ------------------------------------------------------------------ */

/* NOOP ON: Q gives no ops, and takes away the ops there are */
static void SetNoop(ChannelInfo *ci, bool on)
{
	if (!on)
	{
		ext->noop.Unset(ci);
		return;
	}
	ext->noop.Set(ci, true);
	if (ci->c)
	{
		std::vector<User *> ops;
		for (Channel::ChanUserList::iterator it = ci->c->users.begin(); it != ci->c->users.end(); ++it)
			if (!it->first->server->IsULined() && ci->c->HasUserStatus(it->first, "OP"))
				ops.push_back(it->first);
		for (unsigned i = 0; i < ops.size(); ++i)
			ci->c->RemoveMode(ci->WhoSends(), "OP", ops[i]->GetUID());
	}
}

static bool SetNoteLevel(CommandSource &source, ChannelInfo *ci, const Anope::string &value)
{
	int lvl = 0;
	try { lvl = convertTo<int>(value); } catch (const ConvertException &) { }
	if (lvl < 100 || lvl > Q_OWNER_LEVEL)
	{
		source.Reply(_("The channel note level must be between 100 and %d."), Q_OWNER_LEVEL);
		return false;
	}
	ci->SetLevel("MEMO", lvl);
	ext->notelvl.Unset(ci);
	source.Reply(_("Channel notes on \002%s\002 can now be sent by level \002%d\002 and up."), ci->name.c_str(), lvl);
	return true;
}

class CommandGalaxyChanNoteLvl : public Command
{
 public:
	CommandGalaxyChanNoteLvl(Module *c) : Command(c, "galaxynet/channotelvl", 2, 2)
	{
		this->SetDesc(_("Sets who may send channel notes (MS NOTE #chan)"));
		this->SetSyntax(_("\037#channel\037 \037level\037"));
	}

	void Execute(CommandSource &source, const std::vector<Anope::string> &params) anope_override
	{
		ChannelInfo *ci = ChannelInfo::Find(params[0]);
		if (!ci)
			source.Reply(CHAN_X_NOT_REGISTERED, params[0].c_str());
		else if (!HasPriv(source, ci, "Q_CHANNOTELVL"))
			source.Reply(ACCESS_DENIED);
		else
			SetNoteLevel(source, ci, params[1]);
	}

	bool OnHelp(CommandSource &source, const Anope::string &) anope_override
	{
		this->SendSyntax(source);
		source.Reply(" ");
		source.Reply(_("/MSG MS NOTE #channel <message> sends a note to all access\n"
			"holders of a channel. CHANNOTELVL sets the access level needed\n"
			"to send one. This is a 499 level command, and the level cannot\n"
			"be set under 100."));
		return true;
	}
};

/* ------------------------------------------------------------------ */
/* Q SET <#chan> <setting> [value]                                    */
/* ------------------------------------------------------------------ */

class CommandGalaxySet : public Command
{
	static bool OnOff(CommandSource &source, const Anope::string &v, bool &on)
	{
		if (v.equals_ci("ON"))
			on = true;
		else if (v.equals_ci("OFF"))
			on = false;
		else
		{
			source.Reply(_("Please use ON or OFF."));
			return false;
		}
		return true;
	}

	static Anope::string DefMode(ChannelInfo *ci)
	{
		Anope::string *m = ext->defmode.Get(ci);
		return m ? *m : Config->GetModule("chanserv")->Get<const Anope::string>("mlock", "+nt");
	}

 public:
	CommandGalaxySet(Module *c) : Command(c, "galaxynet/set", 2, 3)
	{
		this->SetDesc(_("Changes the channel's settings"));
		this->SetSyntax(_("\037#channel\037 \037setting\037 [\037value\037]"));
	}

	void Execute(CommandSource &source, const std::vector<Anope::string> &params) anope_override
	{
		ChannelInfo *ci = ChannelInfo::Find(params[0]);
		if (!ci)
		{
			source.Reply(CHAN_X_NOT_REGISTERED, params[0].c_str());
			return;
		}
		Anope::string opt = params[1].upper(), val = params.size() > 2 ? params[2] : "";
		const Anope::string &chan = ci->name;

		/* Staff only, checked by the commands themselves */
		if (opt == "SUSPEND")
		{
			Command::Run(source, "SUSPEND " + chan + (val.empty() ? "" : " " + val));
			return;
		}
		if (opt == "UNSUSPEND")
		{
			Command::Run(source, "UNSUSPEND " + chan);
			return;
		}

		if (opt == "CHANNOTELVL")
		{
			if (!HasPriv(source, ci, "Q_CHANNOTELVL"))
				source.Reply(ACCESS_DENIED);
			else
				SetNoteLevel(source, ci, val);
			return;
		}

		if (!HasPriv(source, ci, "SET"))
		{
			source.Reply(ACCESS_DENIED);
			return;
		}

		bool on = false;
		if (opt == "CHANINFO" || opt == "INFO")
			Command::Run(source, "SET DESC " + chan + (val.empty() ? "" : " " + val));
		else if (opt == "DEFTOPIC" || opt == "TOPIC")
			Command::Run(source, "TOPIC " + chan + " SET " + val);
		else if (opt == "DEFMODE" || opt == "MODES")
		{
			if (val.empty() || (val[0] != '+' && val[0] != '-'))
			{
				source.Reply(_("Syntax: SET %s DEFMODE +modes  (for example +tn)"), chan.c_str());
				return;
			}
			ext->defmode.Set(ci, val);
			if (ext->loosemode.HasExt(ci))
				Command::Run(source, "MODE " + chan + " SET " + val);
			else
				Command::Run(source, "MODE " + chan + " LOCK SET " + val);
		}
		else if (opt == "STRICTMODE")
		{
			if (!OnOff(source, val, on))
				return;
			if (on)
			{
				ext->loosemode.Unset(ci);
				Command::Run(source, "MODE " + chan + " LOCK SET " + DefMode(ci));
			}
			else
			{
				ext->loosemode.Set(ci, true);
				ModeLocks *ml = ci->GetExt<ModeLocks>("modelocks");
				if (ml)
					ml->ClearMLock();
			}
			source.Reply(_("StrictMode for \002%s\002 is now \002%s\002."), chan.c_str(), on ? "ON" : "OFF");
		}
		else if (opt == "STRICTOPS")
		{
			if (OnOff(source, val, on))
				Command::Run(source, "SET SECUREOPS " + chan + (on ? " ON" : " OFF"));
		}
		else if (opt == "STRICTTOPIC")
		{
			if (OnOff(source, val, on))
				Command::Run(source, "TOPIC " + chan + (on ? " LOCK" : " UNLOCK"));
		}
		else if (opt == "NOOP")
		{
			if (!OnOff(source, val, on))
				return;
			if (!on && ext->spamnoop.HasExt(ci))
			{
				source.Reply(_("Spam-Com turned NoOp on for \002%s\002: only Spam-Com can lift it. Ask in %s."), chan.c_str(),
					Config->GetModule("galaxynet")->Get<const Anope::string>("spam_channel", "#Spam").c_str());
				return;
			}
			SetNoop(ci, on);
			source.Reply(_("NoOp for \002%s\002 is now \002%s\002."), chan.c_str(), on ? "ON" : "OFF");
		}
		else if (opt == "NOCHANNOTES")
		{
			if (!OnOff(source, val, on))
				return;
			if (on)
			{
				if (ci->GetLevel("MEMO") != ACCESS_INVALID)
					ext->notelvl.Set(ci, ci->GetLevel("MEMO"));
				ci->SetLevel("MEMO", ACCESS_INVALID);
				source.Reply(_("Channel notes on \002%s\002 are now \002disabled\002."), chan.c_str());
			}
			else
			{
				int *old = ext->notelvl.Get(ci);
				ci->SetLevel("MEMO", old ? *old : 100);
				ext->notelvl.Unset(ci);
				source.Reply(_("Channel notes on \002%s\002 can be sent by level \002%d\002 and up."), chan.c_str(), ci->GetLevel("MEMO"));
			}
		}
		else
			source.Reply(_("Unknown setting \002%s\002. Type /msg %s HELP SET for the list."), opt.c_str(), source.service->nick.c_str());
	}

	bool OnHelp(CommandSource &source, const Anope::string &sub) anope_override
	{
		const Anope::string s = sub.upper();
		const char *q = source.service->nick.c_str();
		if (s == "CHANINFO" || s == "INFO")
			source.Reply(_("Syntax: /MSG %s SET <channel> CHANINFO <text>\n \n"
				"Sets the description of the channel, shown by CHANINFO."), q);
		else if (s == "DEFMODE" || s == "MODES")
			source.Reply(_("Syntax: /MSG %s SET <channel> DEFMODE <+modes>\n \n"
				"Sets the channel's default modes. A new channel starts with +tn.\n"
				"With STRICTMODE ON, %s keeps these modes set at all times."), q, q);
		else if (s == "DEFTOPIC" || s == "TOPIC")
			source.Reply(_("Syntax: /MSG %s SET <channel> DEFTOPIC <topic>\n \n"
				"Sets the channel's default topic. Turn STRICTTOPIC ON to make\n"
				"it stay the same all the time."), q);
		else if (s == "NOOP")
			source.Reply(_("Syntax: /MSG %s SET <channel> NOOP ON|OFF\n \n"
				"With NOOP ON nobody may be opped in the channel: %s removes\n"
				"every op straight away."), q, q);
		else if (s == "STRICTMODE")
			source.Reply(_("Syntax: /MSG %s SET <channel> STRICTMODE ON|OFF\n \n"
				"With STRICTMODE ON (the default) the DEFMODE modes are enforced;\n"
				"anyone who changes them is reverted. OFF lets ops change modes freely."), q);
		else if (s == "STRICTOPS")
			source.Reply(_("Syntax: /MSG %s SET <channel> STRICTOPS ON|OFF\n \n"
				"STRICTOPS makes sure only users added to %s can be opped. If a\n"
				"channel operator ops anyone without access, %s deops them\n"
				"immediately. This helps a lot against channel takeovers."), q, q, q);
		else if (s == "STRICTTOPIC")
			source.Reply(_("Syntax: /MSG %s SET <channel> STRICTTOPIC ON|OFF\n \n"
				"With STRICTTOPIC ON the topic set with DEFTOPIC stays the same\n"
				"all the time; other topic changes are reverted."), q);
		else if (s == "CHANNOTELVL")
			source.Reply(_("Syntax: /MSG %s SET <channel> CHANNOTELVL <level>\n \n"
				"Sets the access level needed to send channel notes\n"
				"(/MSG MS NOTE #channel). 499 level, cannot be set under 100."), q);
		else if (s == "NOCHANNOTES")
			source.Reply(_("Syntax: /MSG %s SET <channel> NOCHANNOTES ON|OFF\n \n"
				"Turns channel notes off (ON) or back on (OFF)."), q);
		else
		{
			source.Reply(_("Syntax: /MSG %s SET <channel> <setting> [value]\n \n"
				"The set commands allow a way for the owner or a channel's highest\n"
				"level users (450 and up) to change the channel's default settings.\n \n"
				"  Set commands   Set HELP command\n"
				"  ============   =================\n"
				"  ChanInfo       /MSG %s HELP set chaninfo\n"
				"  DefMode        /MSG %s HELP set defmode\n"
				"  DefTopic       /MSG %s HELP set deftopic\n"
				"  NoOp           /MSG %s HELP set noop\n"
				"  StrictMode     /MSG %s HELP set strictmode\n"
				"  StrictOps      /MSG %s HELP set strictops\n"
				"  StrictTopic    /MSG %s HELP set stricttopic\n"
				"  ChanNoteLvl    /MSG %s HELP set channotelvl\n"
				"  NoChanNotes    /MSG %s HELP set nochannotes\n \n"
				"The channel is set automatically to DEFMODE of +tn\n"
				"(type /MSG %s STATUS #channel to see this)."), q, q, q, q, q, q, q, q, q, q, q);
		}
		return true;
	}
};

/* ------------------------------------------------------------------ */
/* Q STATUS <#chan>                                                   */
/* ------------------------------------------------------------------ */

class CommandGalaxyStatus : public Command
{
 public:
	CommandGalaxyStatus(Module *c) : Command(c, "galaxynet/status", 1, 1)
	{
		this->SetDesc(_("Shows the channel's settings"));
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
		if (!HasPriv(source, ci, "INFO"))
		{
			source.Reply(ACCESS_DENIED);
			return;
		}
		ModeLocks *ml = ci->GetExt<ModeLocks>("modelocks");
		Anope::string mlock = ml ? ml->GetMLockAsString(true) : "";
		Anope::string *def = ext->defmode.Get(ci);
		int memo = ci->GetLevel("MEMO");
		const char *yes = "ON", *no = "OFF";

		source.Reply(_("Status of \002%s\002:"), ci->name.c_str());
		source.Reply(_("  Owner       : %s"), ci->GetFounder() ? ci->GetFounder()->display.c_str() : "(none)");
		source.Reply(_("  ChanInfo    : %s"), ci->desc.c_str());
		source.Reply(_("  DefMode     : %s"), def ? def->c_str() : (mlock.empty() ? "(none)" : mlock.c_str()));
		source.Reply(_("  DefTopic    : %s"), ci->last_topic.c_str());
		source.Reply(_("  StrictMode  : %s"), ext->loosemode.HasExt(ci) ? no : yes);
		source.Reply(_("  StrictOps   : %s"), ci->HasExt("SECUREOPS") ? yes : no);
		source.Reply(_("  StrictTopic : %s"), ci->HasExt("TOPICLOCK") ? yes : no);
		source.Reply(_("  NoOp        : %s"), ext->noop.HasExt(ci) ? yes : no);
		if (memo == ACCESS_INVALID)
			source.Reply(_("  ChanNoteLvl : disabled (NOCHANNOTES ON)"));
		else
			source.Reply(_("  ChanNoteLvl : %d"), memo);
		source.Reply(_("  Registered  : %s"), Anope::strftime(ci->time_registered, source.GetAccount()).c_str());
	}
};

/* ------------------------------------------------------------------ */
/* NS PERM: nicks that never expire                                    */
/*   users:      APPLY <reason> | STATUS | CANCEL                      */
/*   net admins: LIST | APPROVE <nick> [note] | REJECT <nick> <reason> */
/*               ADD <nick> [reason] | DEL <nick> [reason]             */
/* A registered nick expires when nobody has been logged in to it for  */
/* nickserv:expire (NICK_EXPIRE, default 90d). Net admins = the        */
/* nickserv/saset/noexpire command (Services Administrator, Root).     */
/* ------------------------------------------------------------------ */

static void TellAccount(NickCore *nc, const Anope::string &from, const Anope::string &msg)
{
	ServiceReference<MemoServService> ms("MemoServService", "MemoServ");
	if (ms)
		ms->Send(from, nc->display, msg, true);
	BotInfo *bi = BotInfo::Find(from, true);
	if (bi)
		for (std::list<User *>::const_iterator it = nc->users.begin(); it != nc->users.end(); ++it)
			(*it)->SendMessage(bi, msg);
}

class CommandGalaxyPerm : public Command
{
	static Anope::string Rest(const std::vector<Anope::string> &params, unsigned from)
	{
		Anope::string r;
		for (unsigned i = from; i < params.size(); ++i)
			r += (r.empty() ? "" : " ") + params[i];
		return r;
	}

	static time_t ExpireTime()
	{
		return Config->GetModule("nickserv")->Get<time_t>("expire", "21d");
	}

	Anope::string ExpiresText(CommandSource &source, NickAlias *na)
	{
		if (na->HasExt("NS_NO_EXPIRE"))
			return "never expires";
		time_t e = ExpireTime();
		if (!e)
			return "never expires (expiry is off on this network)";
		return "expires on " + Anope::strftime(na->last_seen + e, source.GetAccount(), true) + " unless you AUTH before then";
	}

	void SetPerm(CommandSource &source, NickAlias *na, bool on, const Anope::string &why)
	{
		if (on)
		{
			na->Extend<bool>("NS_NO_EXPIRE");
			ext->permnote.Set(na, "by " + source.GetNick() + " on " + Anope::strftime(Anope::CurTime, NULL, true) + (why.empty() ? "" : ": " + why));
		}
		else
		{
			na->Shrink<bool>("NS_NO_EXPIRE");
			ext->permnote.Unset(na);
			/* a fresh expiry period, so it does not vanish at the next expiry check */
			na->last_seen = Anope::CurTime;
		}
	}

	void Apply(CommandSource &source, const std::vector<Anope::string> &params)
	{
		NickCore *nc = source.nc;
		if (params.size() < 2)
		{
			source.Reply(_("Tell the network admins why: \002PERM APPLY \037reason\037\002"));
			return;
		}
		/* the nick in use if it is one of the user's, else the account's main nick */
		NickAlias *na = source.GetUser() ? NickAlias::Find(source.GetUser()->nick) : NULL;
		if (!na || na->nc != nc)
			na = NickAlias::Find(nc->display);
		if (!na)
			return;
		if (na->HasExt("NS_NO_EXPIRE"))
		{
			source.Reply(_("\002%s\002 already never expires."), na->nick.c_str());
			return;
		}
		if (ext->permapp.HasExt(nc))
		{
			Anope::string n;
			spacesepstream(*ext->permapp.Get(nc)).GetToken(n);
			source.Reply(_("You already have an application pending for \002%s\002. Use \002PERM CANCEL\002 to withdraw it."), n.c_str());
			return;
		}
		Anope::string reason = Rest(params, 1);
		ext->permapp.Set(nc, na->nick + " " + stringify(Anope::CurTime) + " " + reason);
		Log(LOG_COMMAND, source, this) << "PERM APPLY for " << na->nick << ": " << reason;
		source.Reply(_("Your application for \002%s\002 to never expire has been sent to the network admins. "
			"They decide case by case; you will get a memo with the answer. Meanwhile it %s."),
			na->nick.c_str(), ExpiresText(source, na).c_str());
	}

	void Status(CommandSource &source)
	{
		NickCore *nc = source.nc;
		Anope::string *app = ext->permapp.Get(nc);
		if (app)
		{
			Anope::string n;
			spacesepstream(*app).GetToken(n);
			source.Reply(_("Your application for \002%s\002 is pending review."), n.c_str());
		}
		for (unsigned i = 0; i < nc->aliases->size(); ++i)
		{
			NickAlias *na = nc->aliases->at(i);
			source.Reply(_("  %-20s %s"), na->nick.c_str(), ExpiresText(source, na).c_str());
		}
	}

	void List(CommandSource &source)
	{
		unsigned n = 0;
		source.Reply(_("Pending applications:"));
		for (nickcore_map::const_iterator it = NickCoreList->begin(); it != NickCoreList->end(); ++it)
		{
			Anope::string *app = ext->permapp.Get(it->second);
			if (!app)
				continue;
			spacesepstream sep(*app);
			Anope::string nick, ts;
			sep.GetToken(nick);
			sep.GetToken(ts);
			time_t when = 0;
			try { when = convertTo<time_t>(ts); } catch (const ConvertException &) { }
			NickAlias *na = NickAlias::Find(nick);
			source.Reply(" %2u. %-20s on %s, last AUTH %s: %s", ++n, nick.c_str(), Anope::strftime(when, source.GetAccount(), true).c_str(),
				na ? Anope::strftime(na->last_seen, source.GetAccount(), true).c_str() : "-", sep.GetRemaining().c_str());
		}
		if (!n)
			source.Reply(_("  (none)"));
		unsigned p = 0;
		source.Reply(_("Nicks that never expire:"));
		for (nickalias_map::const_iterator it = NickAliasList->begin(); it != NickAliasList->end(); ++it)
		{
			NickAlias *na = it->second;
			if (!na->HasExt("NS_NO_EXPIRE"))
				continue;
			Anope::string *note = ext->permnote.Get(na);
			source.Reply("  %-20s %s", na->nick.c_str(), note ? note->c_str() : "");
			++p;
		}
		if (!p)
			source.Reply(_("  (none)"));
		source.Reply(_("End of list - %u application(s), %u permanent nick(s)."), n, p);
	}

	NickCore *FindApp(const Anope::string &nick)
	{
		for (nickcore_map::const_iterator it = NickCoreList->begin(); it != NickCoreList->end(); ++it)
		{
			Anope::string *app = ext->permapp.Get(it->second);
			if (!app)
				continue;
			Anope::string n;
			spacesepstream(*app).GetToken(n);
			if (n.equals_ci(nick))
				return it->second;
		}
		return NULL;
	}

 public:
	CommandGalaxyPerm(Module *c) : Command(c, "galaxynet/perm", 1, 20)
	{
		this->SetDesc(_("Apply for your nick to never expire"));
		this->SetSyntax(_("APPLY \037reason\037"));
		this->SetSyntax(_("STATUS"));
		this->SetSyntax(_("CANCEL"));
		this->SetSyntax(_("LIST | APPROVE \037nick\037 [\037note\037] | REJECT \037nick\037 \037reason\037  (network admins)"));
		this->SetSyntax(_("ADD \037nick\037 [\037reason\037] | DEL \037nick\037 [\037reason\037]  (network admins)"));
	}

	void Execute(CommandSource &source, const std::vector<Anope::string> &params) anope_override
	{
		const Anope::string sub = params[0].upper();
		bool admin = source.HasCommand("nickserv/saset/noexpire");

		if (!source.nc)
		{
			source.Reply(NICK_IDENTIFY_REQUIRED);
			return;
		}
		if (sub == "APPLY")
			Apply(source, params);
		else if (sub == "STATUS")
			Status(source);
		else if (sub == "CANCEL")
		{
			if (!ext->permapp.HasExt(source.nc))
				source.Reply(_("You have no pending application."));
			else
			{
				ext->permapp.Unset(source.nc);
				source.Reply(_("Your application has been withdrawn."));
			}
		}
		else if ((sub == "LIST" || sub == "APPROVE" || sub == "REJECT" || sub == "ADD" || sub == "DEL") && !admin)
			source.Reply(ACCESS_DENIED);
		else if (sub == "LIST")
			List(source);
		else if ((sub == "APPROVE" || sub == "REJECT") && params.size() > 1)
		{
			NickCore *nc = FindApp(params[1]);
			NickAlias *na = NickAlias::Find(params[1]);
			if (!nc || !na)
			{
				source.Reply(_("No pending application for \002%s\002."), params[1].c_str());
				return;
			}
			ext->permapp.Unset(nc);
			Anope::string why = Rest(params, 2);
			if (sub == "REJECT")
			{
				if (why.empty())
					why = "no reason given";
				TellAccount(nc, source.service->nick, "Your application for " + na->nick + " to never expire was not accepted: " + why +
					". Log in (AUTH) at least once every " + Anope::Duration(ExpireTime()) + " to keep it.");
				Log(LOG_ADMIN, source, this) << "REJECT " << na->nick << " (" << why << ")";
				source.Reply(_("Application for \002%s\002 rejected."), na->nick.c_str());
				return;
			}
			SetPerm(source, na, true, why.empty() ? "application approved" : why);
			TellAccount(nc, source.service->nick, "Your application was approved: " + na->nick + " no longer expires.");
			Log(LOG_ADMIN, source, this) << "APPROVE " << na->nick << (why.empty() ? "" : " (" + why + ")");
			source.Reply(_("\002%s\002 now never expires."), na->nick.c_str());
		}
		else if ((sub == "ADD" || sub == "DEL") && params.size() > 1)
		{
			NickAlias *na = NickAlias::Find(params[1]);
			if (!na)
			{
				source.Reply(NICK_X_NOT_REGISTERED, params[1].c_str());
				return;
			}
			bool on = sub == "ADD";
			if (on == na->HasExt("NS_NO_EXPIRE"))
			{
				source.Reply(on ? _("\002%s\002 already never expires.") : _("\002%s\002 already expires normally."), na->nick.c_str());
				return;
			}
			Anope::string why = Rest(params, 2);
			SetPerm(source, na, on, why);
			if (on && ext->permapp.HasExt(na->nc))
				ext->permapp.Unset(na->nc);
			Log(LOG_ADMIN, source, this) << sub << " " << na->nick << (why.empty() ? "" : " (" + why + ")");
			if (on)
			{
				TellAccount(na->nc, source.service->nick, na->nick + " has been set to never expire" + (why.empty() ? "." : ": " + why));
				source.Reply(_("\002%s\002 now never expires."), na->nick.c_str());
			}
			else
			{
				TellAccount(na->nc, source.service->nick, na->nick + " expires again like every nick" + (why.empty() ? "" : " (" + why + ")") +
					": log in (AUTH) at least once every " + Anope::Duration(ExpireTime()) + " to keep it.");
				source.Reply(_("\002%s\002 expires normally again: it %s."), na->nick.c_str(), ExpiresText(source, na).c_str());
			}
		}
		else
			this->OnSyntaxError(source, sub);
	}

	bool OnHelp(CommandSource &source, const Anope::string &) anope_override
	{
		this->SendSyntax(source);
		source.Reply(" ");
		source.Reply(_("A registered nick is removed when nobody has logged in to it\n"
			"(AUTH) for %s. Log in at least once in that time to keep it.\n"
			" \n"
			"In special cases a nick may be kept forever: apply with\n"
			"\002PERM APPLY \037reason\037\002, and the network admins decide case by\n"
			"case. You get a memo with the answer. \002PERM STATUS\002 shows\n"
			"when your nicks expire.\n"
			" \n"
			"Network admins: \002LIST\002 the applications and permanent nicks,\n"
			"\002APPROVE\002 or \002REJECT\002 an application, or \002ADD\002 / \002DEL\002 any nick."),
			Anope::Duration(ExpireTime(), source.GetAccount()).c_str());
		return true;
	}
};

/* ------------------------------------------------------------------ */
/* Module                                                             */
/* ------------------------------------------------------------------ */

/* ------------------------------------------------------------------ */
/* Cservice by services (phase 8a): LOSTPASS, EMAIL, CHANGENICK,      */
/* BOTFLAG. Mail texts: galaxynet.conf lostpass_*, newemail_*,        */
/* oldemail_* (%p is the code).                                       */
/* ------------------------------------------------------------------ */

/* sends a template to an address that is not (yet) the account's own */
static bool SendTemplateTo(Module *me, const Anope::string &which, NickCore *nc, const Anope::string &address, const Anope::string &code)
{
	Anope::string old = nc->email;
	nc->email = address;
	bool ok = SendTemplate(me, which, nc, code);
	nc->email = old;
	return ok;
}

static bool FreeMail(Module *me, const Anope::string &email)
{
	size_t at = email.find('@');
	return at != Anope::string::npos && InWordList(Config->GetModule(me)->Get<const Anope::string>("blocked_email_domains"), email.substr(at + 1));
}

/* NS LOSTPASS <nick>            mails a code to the nick's registered address
 * NS LOSTPASS <nick> <code>     the code gives a new password */
class CommandGalaxyLostPass : public Command
{
 public:
	CommandGalaxyLostPass(Module *c) : Command(c, "galaxynet/lostpass", 1, 2)
	{
		this->SetDesc(_("Get a new password by mail"));
		this->SetSyntax(_("\037nick\037 [\037code\037]"));
		this->AllowUnregistered(true);
		this->RequireUser(true);
	}

	void Execute(CommandSource &source, const std::vector<Anope::string> &params) anope_override
	{
		Configuration::Block *conf = Config->GetModule(this->owner);
		NickAlias *na = NickAlias::Find(params[0]);
		if (!na)
		{
			source.Reply(NICK_X_NOT_REGISTERED, params[0].c_str());
			return;
		}
		NickCore *nc = na->nc;
		if (!Config->GetBlock("mail")->Get<bool>("usemail"))
		{
			source.Reply(_("Services cannot send mail on this network: ask in the help channel."));
			return;
		}
		time_t valid = conf->Get<time_t>("lostpass_valid", "1h");

		if (params.size() == 1)
		{
			Anope::string *old = ext->lostpass.Get(nc);
			if (old)
			{
				Anope::string code, t;
				spacesepstream ss(*old);
				ss.GetToken(code); ss.GetToken(t);
				if (ToTime(t) + conf->Get<time_t>("lostpass_every", "10m") > Anope::CurTime)
				{
					source.Reply(_("A code was sent for \002%s\002 a short while ago. Check that mailbox, or try again later."), na->nick.c_str());
					return;
				}
			}
			Anope::string code = Anope::Random(conf->Get<unsigned>("password_length", "8"));
			ext->lostpass.Set(nc, code + " " + stringify(Anope::CurTime));
			if (!SendTemplate(this->owner, "lostpass", nc, code))
			{
				ext->lostpass.Unset(nc);
				source.Reply(_("The mail could not be sent: ask in the help channel."));
				return;
			}
			Log(LOG_COMMAND, source, this) << "for " << nc->display << " (code mailed)";
			/* the address is not shown: anyone may ask */
			source.Reply(_("A code has been sent to the address registered for \002%s\002. Then: /msg %s LOSTPASS %s \037code\037"),
				na->nick.c_str(), source.service->nick.c_str(), na->nick.c_str());
			return;
		}

		Anope::string *pending = ext->lostpass.Get(nc);
		Anope::string code, t;
		if (pending)
		{
			spacesepstream ss(*pending);
			ss.GetToken(code); ss.GetToken(t);
		}
		if (!pending || ToTime(t) + valid < Anope::CurTime || !code.equals_cs(params[1]))
		{
			if (source.GetUser())
				source.GetUser()->BadPassword();
			source.Reply(_("That code is wrong or too old. Ask for a new one: /msg %s LOSTPASS %s"), source.service->nick.c_str(), na->nick.c_str());
			return;
		}
		ext->lostpass.Unset(nc);
		Anope::string pass = Anope::Random(conf->Get<unsigned>("password_length", "8"));
		Anope::Encrypt(pass, nc->pass);
		Log(LOG_COMMAND, source, this) << "and set a new password for " << nc->display;
		source.Reply(_("Your new password is \002%s\002 - authenticate with: /msg %s@%s AUTH %s %s"),
			pass.c_str(), Config->GetClient("NickServ") ? Config->GetClient("NickServ")->nick.c_str() : "NS",
			Me->GetName().c_str(), na->nick.c_str(), pass.c_str());
		source.Reply(_("Change it with: /msg NS PASS %s \037new password\037"), pass.c_str());
	}

	bool OnHelp(CommandSource &source, const Anope::string &) anope_override
	{
		this->SendSyntax(source);
		source.Reply(" ");
		source.Reply(_("Lost your password? LOSTPASS sends a code to the address\n"
			"your nick is registered with. Send the code back with LOSTPASS\n"
			"and you get a new password. The code works for an hour."));
		return true;
	}
};

/* NS EMAIL <address>            mails a code to the new address (no free mail)
 * NS EMAIL CONFIRM <code>       the new address takes over; the old one is told */
class CommandGalaxyEmail : public Command
{
 public:
	CommandGalaxyEmail(Module *c) : Command(c, "galaxynet/email", 1, 2)
	{
		this->SetDesc(_("Change your e-mail address"));
		this->SetSyntax(_("\037new address\037"));
		this->SetSyntax(_("CONFIRM \037code\037"));
	}

	void Execute(CommandSource &source, const std::vector<Anope::string> &params) anope_override
	{
		NickCore *nc = source.nc;
		Configuration::Block *conf = Config->GetModule(this->owner);
		if (params[0].equals_ci("CONFIRM"))
		{
			Anope::string *pending = ext->emailchg.Get(nc);
			Anope::string address, code, t;
			if (pending)
			{
				spacesepstream ss(*pending);
				ss.GetToken(address); ss.GetToken(code); ss.GetToken(t);
			}
			if (!pending || params.size() < 2 || !code.equals_cs(params[1]) || ToTime(t) + conf->Get<time_t>("emailchange_valid", "1d") < Anope::CurTime)
			{
				source.Reply(_("That code is wrong or too old. Start again: /msg %s EMAIL \037new address\037"), source.service->nick.c_str());
				return;
			}
			ext->emailchg.Unset(nc);
			Anope::string old = nc->email;
			nc->email = address;
			/* the old address hears about it, in case it was not its owner */
			if (!old.empty())
				SendTemplateTo(this->owner, "oldemail", nc, old, address);
			Log(LOG_COMMAND, source, this) << "and changed the address of " << nc->display << " from " << old << " to " << address;
			source.Reply(_("Your e-mail address is now \002%s\002."), address.c_str());
			return;
		}

		const Anope::string &address = params[0];
		if (!Mail::Validate(address))
		{
			source.Reply(MAIL_X_INVALID, address.c_str());
			return;
		}
		if (FreeMail(this->owner, address))
		{
			source.Reply(_("Sorry, \002%s\002 is a free e-mail provider. Only ISP, school or company e-mail addresses are accepted."),
				address.substr(address.find('@') + 1).c_str());
			return;
		}
		if (address.equals_ci(nc->email))
		{
			source.Reply(_("That is already your address."));
			return;
		}
		if (!Config->GetBlock("mail")->Get<bool>("usemail"))
		{
			source.Reply(_("Services cannot send mail on this network, so the new address cannot be confirmed: ask in the help channel."));
			return;
		}
		Anope::string code = Anope::Random(conf->Get<unsigned>("password_length", "8"));
		ext->emailchg.Set(nc, address + " " + code + " " + stringify(Anope::CurTime));
		if (!SendTemplateTo(this->owner, "newemail", nc, address, code))
		{
			ext->emailchg.Unset(nc);
			source.Reply(_("The mail could not be sent: check the address."));
			return;
		}
		Log(LOG_COMMAND, source, this) << "to change the address of " << nc->display << " to " << address << " (code mailed)";
		source.Reply(_("A code has been sent to \002%s\002. Then: /msg %s EMAIL CONFIRM \037code\037"), address.c_str(), source.service->nick.c_str());
	}

	bool OnHelp(CommandSource &source, const Anope::string &) anope_override
	{
		this->SendSyntax(source);
		source.Reply(" ");
		source.Reply(_("Moves your nick to a new e-mail address. A code goes to the\n"
			"new address; send it back with EMAIL CONFIRM. Your old address\n"
			"is told about the change. Free mail is not accepted."));
		return true;
	}
};

/* NS CHANGENICK                 from a new, unregistered nick: the account
 *                               (and every channel access) moves to it, and
 *                               the old nick is released */
class CommandGalaxyChangeNick : public Command
{
 public:
	CommandGalaxyChangeNick(Module *c) : Command(c, "galaxynet/changenick", 0, 0)
	{
		this->SetDesc(_("Move your registration to the nick you are using"));
		this->RequireUser(true);
	}

	void Execute(CommandSource &source, const std::vector<Anope::string> &) anope_override
	{
		User *u = source.GetUser();
		NickCore *nc = source.nc;
		const Anope::string oldnick = nc->display, newnick = u->nick;
		if (newnick.equals_ci(oldnick))
		{
			source.Reply(_("Change your nick first (/nick \037new nick\037), then use CHANGENICK."));
			return;
		}
		if (NickAlias::Find(newnick))
		{
			source.Reply(_("\002%s\002 is already registered."), newnick.c_str());
			return;
		}
		if (IRCD->IsNickValid(newnick) == false || BotInfo::Find(newnick, true))
		{
			source.Reply(NICK_CANNOT_BE_REGISTERED, newnick.c_str());
			return;
		}
		NickAlias *oldna = NickAlias::Find(oldnick);
		NickAlias *na = new NickAlias(newnick, nc);
		na->time_registered = oldna ? oldna->time_registered : Anope::CurTime;
		na->last_seen = Anope::CurTime;
		na->last_usermask = u->GetIdent() + "@" + u->GetDisplayedHost();
		na->last_realname = u->realname;
		nc->SetDisplay(na);

		/* AOP / AVOICE lists hold the account's name */
		for (registered_channel_map::const_iterator it = RegisteredChannelList->begin(); it != RegisteredChannelList->end(); ++it)
		{
			Anope::string *lists[2] = { ext->aop.Get(it->second), ext->avoice.Get(it->second) };
			for (int i = 0; i < 2; ++i)
				if (lists[i] && InWordList(*lists[i], oldnick))
				{
					Anope::string out, w;
					for (spacesepstream ss(*lists[i]); ss.GetToken(w);)
						out += (out.empty() ? "" : " ") + (w.equals_ci(oldnick) ? newnick : w);
					*lists[i] = out;
					it->second->QueueUpdate();
				}
		}
		if (oldna)
			delete oldna;   /* the old nick is free again */
		u->Login(nc);
		Log(LOG_COMMAND, source, this) << "to move account " << oldnick << " to " << newnick;
		source.Reply(_("Your registration is now \002%s\002, with all your channel access. \002%s\002 is free again."),
			newnick.c_str(), oldnick.c_str());
	}

	bool OnHelp(CommandSource &source, const Anope::string &) anope_override
	{
		this->SendSyntax(source);
		source.Reply(" ");
		source.Reply(_("Keeps your channel access under a new nick. While logged in,\n"
			"change to the new nick (it must not be registered), then use\n"
			"CHANGENICK. Your password, address and every channel access\n"
			"move to the new nick, and the old one is released."));
		return true;
	}
};

/* NS BOTFLAG APPLY <bot> <purpose> | STATUS | CANCEL
 * staff (Cservice: nova/admin): LIST | APPROVE <bot> [note] | REJECT <bot> <reason> | DEL <bot> [reason]
 * An approved bot shows [BOT] in NS INFO and gets the bot mode (+B) when it logs in. */
class CommandGalaxyBotFlag : public Command
{
	static Anope::string Rest(const std::vector<Anope::string> &params, unsigned from)
	{
		Anope::string out;
		for (unsigned i = from; i < params.size(); ++i)
			out += (out.empty() ? "" : " ") + params[i];
		return out;
	}

 public:
	CommandGalaxyBotFlag(Module *c) : Command(c, "galaxynet/botflag", 1, 20)
	{
		this->SetDesc(_("Apply for a bot flag"));
		this->SetSyntax(_("APPLY \037bot nick\037 \037what it does\037"));
		this->SetSyntax(_("STATUS | CANCEL"));
		this->SetSyntax(_("LIST | APPROVE \037bot\037 [\037note\037] | REJECT \037bot\037 \037reason\037 | DEL \037bot\037 [\037reason\037]  (Cservice)"));
	}

	void Execute(CommandSource &source, const std::vector<Anope::string> &params) anope_override
	{
		const Anope::string sub = params[0].upper();
		bool staff = source.HasPriv("nova/admin");
		NickCore *me = source.nc;

		if (sub == "APPLY")
		{
			if (params.size() < 3)
			{
				this->OnSyntaxError(source, "APPLY");
				return;
			}
			NickAlias *bot = NickAlias::Find(params[1]);
			if (!bot)
			{
				source.Reply(_("Register the bot's nick first, with your own address: \002%s\002 is not registered."), params[1].c_str());
				return;
			}
			if (bot->nc == me)
			{
				source.Reply(_("The bot needs its own registered nick, not one of yours."));
				return;
			}
			if (!bot->nc->email.equals_ci(me->email))
			{
				source.Reply(_("Register \002%s\002 with your own address (%s) so it is yours."), bot->nick.c_str(), me->email.c_str());
				return;
			}
			if (ext->botflag.HasExt(bot->nc))
			{
				source.Reply(_("\002%s\002 already has a bot flag."), bot->nick.c_str());
				return;
			}
			for (nickcore_map::const_iterator it = NickCoreList->begin(); it != NickCoreList->end(); ++it)
			{
				Anope::string *f = ext->botflag.Get(it->second);
				Anope::string keeper;
				if (f && spacesepstream(*f).GetToken(keeper) && keeper.equals_ci(me->display))
				{
					source.Reply(_("You already have a bot (\002%s\002): one bot per person."), it->second->display.c_str());
					return;
				}
			}
			if (ext->botapp.HasExt(me))
			{
				source.Reply(_("You already have an application pending. CANCEL it first."));
				return;
			}
			ext->botapp.Set(me, bot->nc->display + " " + stringify(Anope::CurTime) + " " + Rest(params, 2));
			Log(LOG_COMMAND, source, this) << "APPLY for " << bot->nc->display;
			source.Reply(_("Your application for a bot flag on \002%s\002 has been sent to Cservice."), bot->nc->display.c_str());
		}
		else if (sub == "STATUS" || sub == "CANCEL")
		{
			Anope::string *app = ext->botapp.Get(me);
			if (sub == "CANCEL")
			{
				if (!app)
					source.Reply(_("You have no pending application."));
				else
				{
					ext->botapp.Unset(me);
					source.Reply(_("Your application has been withdrawn."));
				}
				return;
			}
			if (app)
			{
				Anope::string bot;
				spacesepstream(*app).GetToken(bot);
				source.Reply(_("Your application for \002%s\002 is pending review."), bot.c_str());
			}
			for (nickcore_map::const_iterator it = NickCoreList->begin(); it != NickCoreList->end(); ++it)
			{
				Anope::string *f = ext->botflag.Get(it->second);
				Anope::string keeper;
				if (f && spacesepstream(*f).GetToken(keeper) && keeper.equals_ci(me->display))
					source.Reply(_("\002%s\002 is your bot, flagged."), it->second->display.c_str());
			}
			if (!app)
				source.Reply(_("No application pending."));
		}
		else if (sub == "LIST" && staff)
		{
			unsigned n = 0, b = 0;
			for (nickcore_map::const_iterator it = NickCoreList->begin(); it != NickCoreList->end(); ++it)
			{
				Anope::string *app = ext->botapp.Get(it->second);
				if (app)
				{
					Anope::string bot, t, purpose;
					spacesepstream ss(*app);
					ss.GetToken(bot); ss.GetToken(t); purpose = ss.GetRemaining();
					source.Reply(_(" %2u. %-15s for %-15s on %s: %s"), ++n, bot.c_str(), it->second->display.c_str(),
						Anope::strftime(ToTime(t), source.nc, true).c_str(), purpose.c_str());
				}
			}
			for (nickcore_map::const_iterator it = NickCoreList->begin(); it != NickCoreList->end(); ++it)
			{
				Anope::string *f = ext->botflag.Get(it->second);
				if (f)
				{
					Anope::string keeper, t, by;
					spacesepstream ss(*f);
					ss.GetToken(keeper); ss.GetToken(t); ss.GetToken(by);
					source.Reply(_("     %-15s [BOT] of %s, approved by %s"), it->second->display.c_str(), keeper.c_str(), by.c_str());
					++b;
				}
			}
			source.Reply(_("End of list - %u application(s), %u flagged bot(s)."), n, b);
		}
		else if ((sub == "APPROVE" || sub == "REJECT" || sub == "DEL") && staff && params.size() > 1)
		{
			NickAlias *bot = NickAlias::Find(params[1]);
			if (!bot)
			{
				source.Reply(NICK_X_NOT_REGISTERED, params[1].c_str());
				return;
			}
			if (sub == "DEL")
			{
				Anope::string *f = ext->botflag.Get(bot->nc);
				if (!f)
				{
					source.Reply(_("\002%s\002 has no bot flag."), bot->nick.c_str());
					return;
				}
				Anope::string keeper;
				spacesepstream(*f).GetToken(keeper);
				ext->botflag.Unset(bot->nc);
				for (std::list<User *>::const_iterator it = bot->nc->users.begin(); it != bot->nc->users.end(); ++it)
					(*it)->RemoveMode(source.service, "BOT");
				NickCore *onc = NickCore::Find(keeper);
				Anope::string why = Rest(params, 2);
				if (onc)
					TellAccount(onc, source.service->nick, "The bot flag of " + bot->nc->display + " was removed" + (why.empty() ? "." : ": " + why));
				Log(LOG_ADMIN, source, this) << "DEL " << bot->nc->display << (why.empty() ? "" : " (" + why + ")");
				source.Reply(_("Bot flag removed from \002%s\002."), bot->nc->display.c_str());
				return;
			}
			NickCore *keeper = NULL;
			for (nickcore_map::const_iterator it = NickCoreList->begin(); it != NickCoreList->end() && !keeper; ++it)
			{
				Anope::string *app = ext->botapp.Get(it->second), b;
				if (app && spacesepstream(*app).GetToken(b) && b.equals_ci(bot->nc->display))
					keeper = it->second;
			}
			if (!keeper)
			{
				source.Reply(_("No pending application for \002%s\002."), bot->nick.c_str());
				return;
			}
			ext->botapp.Unset(keeper);
			Anope::string note = Rest(params, 2);
			if (sub == "REJECT")
			{
				if (note.empty())
				{
					source.Reply(_("Give a reason: REJECT \037bot\037 \037reason\037"));
					ext->botapp.Set(keeper, bot->nc->display + " " + stringify(Anope::CurTime));
					return;
				}
				TellAccount(keeper, source.service->nick, "Your bot flag application for " + bot->nc->display + " was not accepted: " + note);
				Log(LOG_ADMIN, source, this) << "REJECT " << bot->nc->display << " (" << note << ")";
				source.Reply(_("Application for \002%s\002 rejected."), bot->nc->display.c_str());
				return;
			}
			ext->botflag.Set(bot->nc, keeper->display + " " + stringify(Anope::CurTime) + " " + source.GetNick());
			for (std::list<User *>::const_iterator it = bot->nc->users.begin(); it != bot->nc->users.end(); ++it)
				(*it)->SetMode(source.service, "BOT");
			TellAccount(keeper, source.service->nick, "Your bot " + bot->nc->display + " has its bot flag" + (note.empty() ? "." : ": " + note));
			Log(LOG_ADMIN, source, this) << "APPROVE " << bot->nc->display << " for " << keeper->display;
			source.Reply(_("\002%s\002 is now a flagged bot of \002%s\002."), bot->nc->display.c_str(), keeper->display.c_str());
		}
		else
			this->OnSyntaxError(source, sub);
	}

	bool OnHelp(CommandSource &source, const Anope::string &) anope_override
	{
		this->SendSyntax(source);
		source.Reply(" ");
		source.Reply(_("A bot needs a bot flag. Register the bot's nick with your own\n"
			"address, then apply, saying what it does. Cservice decides.\n"
			"One bot per person. A flagged bot shows [BOT] in NS INFO."));
		return true;
	}
};

/* ------------------------------------------------------------------ */
/* Cservice by services (phase 8b): channel transfers, Spam-Com       */
/* ------------------------------------------------------------------ */

/* gives nc exactly this level on the channel (0: no access) */
static void SetAccessLevel(ChannelInfo *ci, NickCore *nc, int level, const Anope::string &creator)
{
	for (unsigned i = ci->GetAccessCount(); i > 0; --i)
		if (ci->GetAccess(i - 1)->GetAccount() == nc)
			delete ci->EraseAccess(i - 1);
	if (level <= 0)
		return;
	ServiceReference<AccessProvider> provider("AccessProvider", "access/access");
	if (!provider)
		return;
	ChanAccess *a = provider->Create();
	a->SetMask(nc->display, ci);
	a->creator = creator;
	a->last_seen = 0;
	a->created = Anope::CurTime;
	a->AccessUnserialize(stringify(level));
	ci->AddAccess(a);
}

static Anope::string RestFrom(const std::vector<Anope::string> &params, unsigned from)
{
	Anope::string out;
	for (unsigned i = from; i < params.size(); ++i)
		out += (out.empty() ? "" : " ") + params[i];
	return out;
}

/* Q TRANSFER #chan <new owner>        the owner asks; the new owner must have 499 and the
 *                                     channel 60 days with this owner (galaxynet.conf)
 * Q TRANSFER #chan ACCEPT|CANCEL|STATUS
 * staff (Cservice: nova/admin): TRANSFER LIST | TRANSFER #chan APPROVE | REJECT <reason> */
class CommandGalaxyTransfer : public Command
{
	struct Pending { NickCore *to; time_t when; bool accepted; };

	static bool Get(ChannelInfo *ci, Pending &p)
	{
		Anope::string *t = ext->transfer.Get(ci);
		if (!t)
			return false;
		Anope::string to, when, acc;
		spacesepstream ss(*t);
		ss.GetToken(to); ss.GetToken(when); ss.GetToken(acc);
		p.to = NickCore::Find(to);
		p.when = ToTime(when);
		p.accepted = acc == "1";
		if (!p.to)
		{
			ext->transfer.Unset(ci);   /* the new owner's nick is gone */
			return false;
		}
		return true;
	}

 public:
	CommandGalaxyTransfer(Module *c) : Command(c, "galaxynet/transfer", 1, 3)
	{
		this->SetDesc(_("Hand your channel to a new owner"));
		this->SetSyntax(_("\037#channel\037 \037new owner\037"));
		this->SetSyntax(_("\037#channel\037 ACCEPT | CANCEL | STATUS"));
		this->SetSyntax(_("LIST | \037#channel\037 APPROVE | \037#channel\037 REJECT \037reason\037  (Cservice)"));
	}

	void Execute(CommandSource &source, const std::vector<Anope::string> &params) anope_override
	{
		Configuration::Block *conf = Config->GetModule(this->owner);
		bool staff = source.HasPriv("nova/admin");
		const int level = conf->Get<int>("transfer_level", "499");
		const time_t min_age = conf->Get<time_t>("transfer_min_age", "60d");

		if (params[0].equals_ci("LIST"))
		{
			if (!staff)
			{
				source.Reply(ACCESS_DENIED);
				return;
			}
			unsigned n = 0;
			for (registered_channel_map::const_iterator it = RegisteredChannelList->begin(); it != RegisteredChannelList->end(); ++it)
			{
				Pending p;
				if (!Get(it->second, p))
					continue;
				source.Reply(_(" %2u. %-20s from %-15s to %-15s %s"), ++n, it->second->name.c_str(),
					it->second->GetFounder() ? it->second->GetFounder()->display.c_str() : "-", p.to->display.c_str(),
					p.accepted ? "accepted, waiting for Cservice" : "waiting for the new owner");
			}
			source.Reply(_("End of list - %u transfer(s)."), n);
			return;
		}

		ChannelInfo *ci = ChannelInfo::Find(params[0]);
		if (!ci)
		{
			source.Reply(CHAN_X_NOT_REGISTERED, params[0].c_str());
			return;
		}
		NickCore *founder = ci->GetFounder();
		if (params.size() < 2)
		{
			this->OnSyntaxError(source, "");
			return;
		}
		const Anope::string what = params[1].upper();
		Pending p;
		bool pending = Get(ci, p);
		NickCore *me = source.GetAccount();

		if (what == "ACCEPT" || what == "CANCEL" || what == "STATUS")
		{
			if (!pending)
			{
				source.Reply(_("No transfer is pending for \002%s\002."), ci->name.c_str());
				return;
			}
			bool is_new = me == p.to, is_owner = me == founder;
			if (!is_new && !is_owner && !staff)
			{
				source.Reply(ACCESS_DENIED);
				return;
			}
			if (what == "STATUS")
				source.Reply(_("\002%s\002 goes from %s to %s: %s."), ci->name.c_str(), founder ? founder->display.c_str() : "-",
					p.to->display.c_str(), p.accepted ? "accepted, waiting for Cservice" : "waiting for the new owner to ACCEPT");
			else if (what == "CANCEL")
			{
				ext->transfer.Unset(ci);
				TellAccount(is_new ? founder : p.to, source.service->nick, "The transfer of " + ci->name + " was cancelled by " + source.GetNick() + ".");
				source.Reply(_("The transfer of \002%s\002 is cancelled."), ci->name.c_str());
			}
			else if (!is_new)
				source.Reply(_("Only %s can accept it."), p.to->display.c_str());
			else
			{
				ext->transfer.Set(ci, p.to->display + " " + stringify(p.when) + " 1");
				Log(LOG_COMMAND, source, this) << "ACCEPT " << ci->name;
				if (founder)
					TellAccount(founder, source.service->nick, p.to->display + " accepted " + ci->name + ". Cservice will review the transfer.");
				source.Reply(_("You accepted \002%s\002. Cservice will review the transfer."), ci->name.c_str());
			}
			return;
		}

		if (what == "APPROVE" || what == "REJECT")
		{
			if (!staff)
			{
				source.Reply(ACCESS_DENIED);
				return;
			}
			if (!pending || !p.accepted)
			{
				source.Reply(_("No accepted transfer is pending for \002%s\002."), ci->name.c_str());
				return;
			}
			if (what == "REJECT")
			{
				Anope::string why = RestFrom(params, 2);
				if (why.empty())
				{
					source.Reply(_("Give a reason: \002%s REJECT \037reason\037\002"), ci->name.c_str());
					return;
				}
				ext->transfer.Unset(ci);
				Anope::string msg = "The transfer of " + ci->name + " to " + p.to->display + " was not approved: " + why;
				TellAccount(p.to, source.service->nick, msg);
				if (founder)
					TellAccount(founder, source.service->nick, msg);
				Log(LOG_ADMIN, source, this) << "REJECT " << ci->name << " (" << why << ")";
				source.Reply(_("Transfer of \002%s\002 rejected."), ci->name.c_str());
				return;
			}
			ext->transfer.Unset(ci);
			ci->SetFounder(p.to);
			SetAccessLevel(ci, p.to, 0, source.GetNick());             /* the owner's 500 needs no entry */
			if (founder && founder != p.to)
				SetAccessLevel(ci, founder, level, source.GetNick());   /* the old owner keeps 499 */
			Log(LOG_ADMIN, source, this) << "APPROVE " << ci->name << " from " << (founder ? founder->display : "-") << " to " << p.to->display;
			TellAccount(p.to, source.service->nick, "You are the owner of " + ci->name + " now.");
			if (founder)
				TellAccount(founder, source.service->nick, ci->name + " belongs to " + p.to->display + " now; you have level " + stringify(level) + ".");
			source.Reply(_("\002%s\002 now belongs to \002%s\002."), ci->name.c_str(), p.to->display.c_str());
			return;
		}

		/* the owner asks */
		if (!me || me != founder)
		{
			source.Reply(_("Only the owner of \002%s\002 can hand it on."), ci->name.c_str());
			return;
		}
		if (pending)
		{
			source.Reply(_("A transfer to %s is already pending. CANCEL it first."), p.to->display.c_str());
			return;
		}
		NickAlias *na = NickAlias::Find(params[1]);
		if (!na)
		{
			source.Reply(NICK_X_NOT_REGISTERED, params[1].c_str());
			return;
		}
		if (na->nc == founder)
		{
			source.Reply(_("You already own \002%s\002."), ci->name.c_str());
			return;
		}
		if (ci->time_registered + min_age > Anope::CurTime)
		{
			source.Reply(_("A channel can be handed on once it has been registered for %s: \002%s\002 can be from %s."),
				Anope::Duration(min_age, source.nc).c_str(), ci->name.c_str(), Anope::strftime(ci->time_registered + min_age, source.nc, true).c_str());
			return;
		}
		if (GalaxyLevel(ci, na->nc) != level)
		{
			source.Reply(_("Add \002%s\002 at level %d first: /msg %s ADD %s %s %d"), na->nick.c_str(), level,
				source.service->nick.c_str(), ci->name.c_str(), na->nick.c_str(), level);
			return;
		}
		ext->transfer.Set(ci, na->nc->display + " " + stringify(Anope::CurTime) + " 0");
		Log(LOG_COMMAND, source, this) << "to hand " << ci->name << " to " << na->nc->display;
		TellAccount(na->nc, source.service->nick, source.GetNick() + " wants to hand " + ci->name + " to you. To accept: /msg " +
			source.service->nick + " TRANSFER " + ci->name + " ACCEPT");
		source.Reply(_("\002%s\002 has been asked to accept \002%s\002. Then Cservice reviews it."), na->nc->display.c_str(), ci->name.c_str());
	}

	bool OnHelp(CommandSource &source, const Anope::string &) anope_override
	{
		this->SendSyntax(source);
		source.Reply(" ");
		source.Reply(_("Hands your channel to a new owner. The channel must have been\n"
			"registered for 60 days, and the new owner must already have\n"
			"level 499. The new owner ACCEPTs, then Cservice approves; you\n"
			"keep level 499."));
		return true;
	}
};

/* Q SPAM #chan WARN | NOOP | SUSPEND <reason>     Spam-Com (spamcom/admin)
 * Q SPAM #chan LIFT [reason]                       lifts NOOP and SUSPEND
 * Q SPAM #chan                                     the channel's Spam-Com history
 * Q SPAM LIST                                      channels Spam-Com acted on */
class CommandGalaxySpam : public Command
{
	static void Note(ChannelInfo *ci, const Anope::string &by, const Anope::string &action, const Anope::string &reason)
	{
		Anope::string log = ext->spamlog.HasExt(ci) ? *ext->spamlog.Get(ci) : "";
		log += stringify(Anope::CurTime) + "|" + by + "|" + action + "|" + reason.replace_all_cs("\n", " ") + "\n";
		/* keep the last 20 */
		unsigned lines = 0;
		for (unsigned i = 0; i < log.length(); ++i)
			lines += log[i] == '\n';
		while (lines-- > 20)
			log = log.substr(log.find('\n') + 1);
		ext->spamlog.Set(ci, log);
	}

 public:
	CommandGalaxySpam(Module *c) : Command(c, "galaxynet/spam", 1, 3)
	{
		this->SetDesc(_("Spam-Com: act on a channel that spams"));
		this->SetSyntax(_("\037#channel\037 WARN | NOOP | SUSPEND \037reason\037"));
		this->SetSyntax(_("\037#channel\037 LIFT [\037reason\037]"));
		this->SetSyntax(_("\037#channel\037 | LIST"));
	}

	void Execute(CommandSource &source, const std::vector<Anope::string> &params) anope_override
	{
		if (!source.HasPriv("spamcom/admin"))
		{
			source.Reply(ACCESS_DENIED);
			return;
		}
		if (params[0].equals_ci("LIST"))
		{
			unsigned n = 0;
			for (registered_channel_map::const_iterator it = RegisteredChannelList->begin(); it != RegisteredChannelList->end(); ++it)
			{
				ChannelInfo *ci = it->second;
				if (!ext->spamlog.HasExt(ci))
					continue;
				Anope::string state = ci->HasExt("CS_SUSPENDED") ? "suspended" : ext->spamnoop.HasExt(ci) ? "NoOp" : "lifted or warned";
				source.Reply(_(" %2u. %-20s %s"), ++n, ci->name.c_str(), state.c_str());
			}
			source.Reply(_("End of list - %u channel(s)."), n);
			return;
		}
		ChannelInfo *ci = ChannelInfo::Find(params[0]);
		if (!ci)
		{
			source.Reply(CHAN_X_NOT_REGISTERED, params[0].c_str());
			return;
		}
		if (params.size() < 2)
		{
			Anope::string *log = ext->spamlog.Get(ci);
			if (!log)
			{
				source.Reply(_("Spam-Com has not acted on \002%s\002."), ci->name.c_str());
				return;
			}
			source.Reply(_("Spam-Com on \002%s\002:"), ci->name.c_str());
			Anope::string line;
			for (sepstream ss(*log, '\n'); ss.GetToken(line);)
			{
				Anope::string t, by, action, reason;
				sepstream ls(line, '|');
				ls.GetToken(t); ls.GetToken(by); ls.GetToken(action); reason = ls.GetRemaining();
				source.Reply(_("  %s  %-8s by %-12s %s"), Anope::strftime(ToTime(t), source.nc, true).c_str(), action.c_str(), by.c_str(), reason.c_str());
			}
			return;
		}

		const Anope::string what = params[1].upper(), reason = RestFrom(params, 2);
		NickCore *founder = ci->GetFounder();
		const Anope::string ask = " Ask in " + Config->GetModule(this->owner)->Get<const Anope::string>("spam_channel", "#Spam") + ".";
		if (what == "LIFT")
		{
			bool any = false;
			if (ext->spamnoop.HasExt(ci))
			{
				ext->spamnoop.Unset(ci);
				SetNoop(ci, false);
				any = true;
			}
			if (ci->HasExt("CS_SUSPENDED"))
			{
				ServiceReference<Command> unsuspend("Command", "chanserv/unsuspend");
				if (unsuspend)
				{
					std::vector<Anope::string> p(1, ci->name);
					unsuspend->Execute(source, p);
				}
				any = true;
			}
			if (!any)
			{
				source.Reply(_("Spam-Com has nothing to lift on \002%s\002."), ci->name.c_str());
				return;
			}
			Note(ci, source.GetNick(), "LIFT", reason);
			if (founder)
				TellAccount(founder, source.service->nick, "Spam-Com lifted its measures on " + ci->name + (reason.empty() ? "." : ": " + reason));
			Log(LOG_ADMIN, source, this) << "LIFT " << ci->name;
			source.Reply(_("Spam-Com's measures on \002%s\002 are lifted."), ci->name.c_str());
			return;
		}
		if (what != "WARN" && what != "NOOP" && what != "SUSPEND")
		{
			this->OnSyntaxError(source, what);
			return;
		}
		if (reason.empty())
		{
			source.Reply(_("Give a reason: \002%s %s \037reason\037\002 (the owner is told)"), ci->name.c_str(), what.c_str());
			return;
		}
		if (what == "NOOP")
		{
			ext->spamnoop.Set(ci, true);
			SetNoop(ci, true);
		}
		else if (what == "SUSPEND")
		{
			ServiceReference<Command> suspend("Command", "chanserv/suspend");
			if (!suspend)
			{
				source.Reply(_("Suspending is not available."));
				return;
			}
			std::vector<Anope::string> p;
			p.push_back(ci->name);
			p.push_back("Spam-Com: " + reason);
			suspend->Execute(source, p);
		}
		Note(ci, source.GetNick(), what, reason);
		const Anope::string msg = what == "WARN" ? "Spam-Com warns " + ci->name + ": " + reason + ". Next time Q may stop serving it." :
			what == "NOOP" ? "Spam-Com stopped Q giving ops in " + ci->name + ": " + reason + "." + ask :
			"Spam-Com suspended " + ci->name + ": " + reason + "." + ask;
		if (founder)
			TellAccount(founder, source.service->nick, msg);
		Log(LOG_ADMIN, source, this) << what << " " << ci->name << " (" << reason << ")";
		if (what != "SUSPEND")
			source.Reply(_("\002%s\002: %s done, the owner is told."), ci->name.c_str(), what.c_str());
	}

	bool OnHelp(CommandSource &source, const Anope::string &) anope_override
	{
		this->SendSyntax(source);
		source.Reply(" ");
		source.Reply(_("Spam-Com's tools for channels that spam. WARN tells the owner;\n"
			"NOOP stops Q giving ops there (the owner cannot undo it);\n"
			"SUSPEND suspends the channel. LIFT undoes NOOP and SUSPEND.\n"
			"Every action is kept in the channel's history."));
		return true;
	}
};

/* OS TRAINING: helper training (phase 8c). Opers see it; trainees don't.
 *   ADD <trainee> <mentor> [+period]        staff (nova/admin)
 *   NOTE <trainee> <text>                    the mentor, or staff
 *   RESULT <trainee> PASS|FAIL|PROBATION [note]   staff
 *   LIST [ALL] | INFO <trainee> | DEL <trainee>   (DEL: staff) */
class CommandGalaxyTraining : public Command
{
	struct Record { Anope::string mentor, status, by; time_t start, end, when; };

	static bool Get(NickCore *nc, Record &r)
	{
		Anope::string *t = ext->training.Get(nc);
		if (!t)
			return false;
		Anope::string start, end, when;
		spacesepstream ss(*t);
		ss.GetToken(r.mentor); ss.GetToken(start); ss.GetToken(end); ss.GetToken(r.status); ss.GetToken(r.by); ss.GetToken(when);
		r.start = ToTime(start);
		r.end = ToTime(end);
		r.when = ToTime(when);
		return true;
	}

	static void Put(NickCore *nc, const Record &r)
	{
		ext->training.Set(nc, r.mentor + " " + stringify(r.start) + " " + stringify(r.end) + " " + r.status + " " +
			(r.by.empty() ? "-" : r.by) + " " + stringify(r.when));
	}

	static void Note(NickCore *nc, const Anope::string &by, const Anope::string &text)
	{
		Anope::string log = ext->trainnotes.HasExt(nc) ? *ext->trainnotes.Get(nc) : "";
		log += stringify(Anope::CurTime) + "|" + by + "|" + text + "\n";
		unsigned lines = 0;
		for (unsigned i = 0; i < log.length(); ++i)
			lines += log[i] == '\n';
		while (lines-- > 30)
			log = log.substr(log.find('\n') + 1);
		ext->trainnotes.Set(nc, log);
	}

	static bool Active(const Record &r)
	{
		return r.status == "training" || r.status == "probation";
	}

	Anope::string Status(CommandSource &source, const Record &r)
	{
		if (!Active(r))
			return r.status + " (" + r.by + ", " + Anope::strftime(r.when, source.nc, true) + ")";
		return r.status + ", " + (r.end <= Anope::CurTime ? "due since " : "until ") + Anope::strftime(r.end, source.nc, true);
	}

 public:
	CommandGalaxyTraining(Module *c) : Command(c, "galaxynet/training", 1, 4)
	{
		this->SetDesc(_("Helper training: trainees, mentors and results"));
		this->SetSyntax(_("ADD \037trainee\037 \037mentor\037 [+\037period\037]"));
		this->SetSyntax(_("NOTE \037trainee\037 \037text\037"));
		this->SetSyntax(_("RESULT \037trainee\037 PASS|FAIL|PROBATION [\037note\037]"));
		this->SetSyntax(_("LIST [ALL] | INFO \037trainee\037 | DEL \037trainee\037"));
	}

	void Execute(CommandSource &source, const std::vector<Anope::string> &params) anope_override
	{
		Configuration::Block *conf = Config->GetModule(this->owner);
		const Anope::string cmd = params[0].upper();
		const bool staff = source.HasPriv("nova/admin");

		if (cmd == "LIST")
		{
			bool all = params.size() > 1 && params[1].equals_ci("ALL");
			unsigned n = 0;
			for (nickcore_map::const_iterator it = NickCoreList->begin(); it != NickCoreList->end(); ++it)
			{
				Record r;
				if (!Get(it->second, r) || (!all && !Active(r)))
					continue;
				source.Reply(_(" %2u. %-15s mentor %-15s %s"), ++n, it->second->display.c_str(), r.mentor.c_str(), Status(source, r).c_str());
			}
			source.Reply(_("End of list - %u trainee(s)."), n);
			return;
		}
		if (params.size() < 2)
		{
			this->OnSyntaxError(source, cmd);
			return;
		}
		NickAlias *na = NickAlias::Find(params[1]);
		if (!na)
		{
			source.Reply(NICK_X_NOT_REGISTERED, params[1].c_str());
			return;
		}
		NickCore *nc = na->nc;
		Record r;
		bool has = Get(nc, r);

		if (cmd == "ADD")
		{
			if (!staff)
			{
				source.Reply(ACCESS_DENIED);
				return;
			}
			if (params.size() < 3)
			{
				this->OnSyntaxError(source, cmd);
				return;
			}
			if (has && Active(r))
			{
				source.Reply(_("\002%s\002 is already in training, with %s."), nc->display.c_str(), r.mentor.c_str());
				return;
			}
			NickAlias *ma = NickAlias::Find(params[2]);
			if (!ma)
			{
				source.Reply(NICK_X_NOT_REGISTERED, params[2].c_str());
				return;
			}
			if (!ma->nc->o)
			{
				source.Reply(_("A mentor must be an oper: \002%s\002 is not."), ma->nc->display.c_str());
				return;
			}
			if (ma->nc == nc)
			{
				source.Reply(_("A trainee can't be their own mentor."));
				return;
			}
			time_t period = conf->Get<time_t>("training_period", "14d");
			if (params.size() > 3)
			{
				Anope::string p = params[3];
				period = Anope::DoTime(p[0] == '+' ? p.substr(1) : p);
				if (period <= 0)
				{
					source.Reply(_("Invalid period \002%s\002."), params[3].c_str());
					return;
				}
			}
			r.mentor = ma->nc->display;
			r.start = r.when = Anope::CurTime;
			r.end = Anope::CurTime + period;
			r.status = "training";
			r.by = source.GetNick();
			Put(nc, r);
			ext->trainnotes.Unset(nc);
			Note(nc, source.GetNick(), "started, mentor " + r.mentor);
			Log(LOG_ADMIN, source, this) << "ADD " << nc->display << " mentor " << r.mentor;
			TellAccount(ma->nc, source.service->nick, "You mentor " + nc->display + " until " + Anope::strftime(r.end, ma->nc, true) +
				". Notes: /msg " + source.service->nick + " TRAINING NOTE " + nc->display + " <text>");
			TellAccount(nc, source.service->nick, "Welcome to helper training. Your mentor is " + r.mentor + ".");
			source.Reply(_("\002%s\002 is in training with \002%s\002 until %s."), nc->display.c_str(), r.mentor.c_str(),
				Anope::strftime(r.end, source.nc, true).c_str());
			return;
		}

		if (!has)
		{
			source.Reply(_("\002%s\002 is not a trainee."), nc->display.c_str());
			return;
		}
		const bool mentor = source.nc && source.GetAccount()->display == r.mentor;

		if (cmd == "INFO")
		{
			source.Reply(_("Trainee \002%s\002, mentor \002%s\002, since %s: %s"), nc->display.c_str(), r.mentor.c_str(),
				Anope::strftime(r.start, source.nc, true).c_str(), Status(source, r).c_str());
			Anope::string *log = ext->trainnotes.Get(nc), line;
			if (log)
				for (sepstream ss(*log, '\n'); ss.GetToken(line);)
				{
					Anope::string t, by;
					sepstream ls(line, '|');
					ls.GetToken(t); ls.GetToken(by);
					source.Reply(_("  %s  %-12s %s"), Anope::strftime(ToTime(t), source.nc, true).c_str(), by.c_str(), ls.GetRemaining().c_str());
				}
			return;
		}
		if (cmd == "NOTE")
		{
			if (!mentor && !staff)
			{
				source.Reply(_("Only %s (the mentor) or Cservice staff can add notes."), r.mentor.c_str());
				return;
			}
			Anope::string text = RestFrom(params, 2);
			if (text.empty())
			{
				this->OnSyntaxError(source, cmd);
				return;
			}
			Note(nc, source.GetNick(), text);
			source.Reply(_("Noted for \002%s\002."), nc->display.c_str());
			return;
		}
		if (!staff)
		{
			source.Reply(ACCESS_DENIED);
			return;
		}
		if (cmd == "DEL")
		{
			ext->training.Unset(nc);
			ext->trainnotes.Unset(nc);
			Log(LOG_ADMIN, source, this) << "DEL " << nc->display;
			source.Reply(_("The training record of \002%s\002 is deleted."), nc->display.c_str());
			return;
		}
		if (cmd != "RESULT" || params.size() < 3)
		{
			this->OnSyntaxError(source, cmd);
			return;
		}
		const Anope::string result = params[2].upper(), note = RestFrom(params, 3);
		if (result != "PASS" && result != "FAIL" && result != "PROBATION")
		{
			this->OnSyntaxError(source, cmd);
			return;
		}
		if (!Active(r))
		{
			source.Reply(_("\002%s\002 already has a result: %s."), nc->display.c_str(), r.status.c_str());
			return;
		}
		r.by = source.GetNick();
		r.when = Anope::CurTime;
		if (result == "PROBATION")
		{
			r.status = "probation";
			r.end = Anope::CurTime + conf->Get<time_t>("training_probation", "14d");
		}
		else
			r.status = result == "PASS" ? "passed" : "failed";
		Put(nc, r);
		Note(nc, source.GetNick(), result + (note.empty() ? "" : ": " + note));
		Log(LOG_ADMIN, source, this) << "RESULT " << nc->display << " " << result;
		NickCore *mnc = NickCore::Find(r.mentor);
		if (mnc)
			TellAccount(mnc, source.service->nick, "Training result for " + nc->display + ": " + result + (note.empty() ? "" : " (" + note + ")"));
		if (result == "PROBATION")
			source.Reply(_("\002%s\002 is on probation until %s; give the result again then."), nc->display.c_str(), Anope::strftime(r.end, source.nc, true).c_str());
		else
			source.Reply(_("\002%s\002: %s."), nc->display.c_str(), result.c_str());
		if (result == "PASS")
			source.Reply(_("Make them a helper on the network's machine: \002./scripts/oper.sh add %s helper\002"), nc->display.c_str());
	}

	bool OnHelp(CommandSource &source, const Anope::string &) anope_override
	{
		this->SendSyntax(source);
		source.Reply(" ");
		source.Reply(_("Keeps track of helper trainees. Cservice staff add a trainee with\n"
			"a mentor (an oper) for a period (14 days by default), and give\n"
			"the result: PASS, FAIL, or PROBATION for another period. The\n"
			"mentor and staff add notes. Only opers see the records."));
		return true;
	}
};

/* A bot's UID must start with the SID of the server it sits on; User keeps
 * the UID protected, so reach it through a derived class. */
struct UidAccess : User
{
	static Anope::string &Of(User *u) { return u->*(&UidAccess::uid); }
};
static Anope::string &UidOf(User *u) { return UidAccess::Of(u); }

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
	CommandGalaxyClear cmd_clear, cmd_clearbans, cmd_clearops, cmd_clearvoice, cmd_clearmodes;
	CommandGalaxyChanSup cmd_chansup;
	CommandGalaxyPass cmd_pass;
	CommandGalaxyNova cmd_nova;
	CommandGalaxyChanNoteLvl cmd_channotelvl;
	CommandGalaxySet cmd_set;
	CommandGalaxyStatus cmd_status;
	CommandGalaxyPerm cmd_perm;
	CommandGalaxyLostPass cmd_lostpass;
	CommandGalaxyEmail cmd_email;
	CommandGalaxyChangeNick cmd_changenick;
	CommandGalaxyBotFlag cmd_botflag;
	CommandGalaxyTransfer cmd_transfer;
	CommandGalaxySpam cmd_spam;
	CommandGalaxyTraining cmd_training;

 public:
	GalaxyNet(const Anope::string &modname, const Anope::string &creator) : Module(modname, creator, THIRD),
		exts(this), cmd_version(this), cmd_register(this), cmd_access(this),
		cmd_opme(this, false), cmd_deopme(this, true), cmd_removeme(this), cmd_bans(this),
		cmd_aop(this, false), cmd_avoice(this, true), cmd_deopnu(this), cmd_cycle(this), cmd_clear(this, "all"), cmd_clearbans(this, "bans"),
		cmd_clearops(this, "ops"), cmd_clearvoice(this, "voices"), cmd_clearmodes(this, "modes"),
		cmd_chansup(this), cmd_pass(this), cmd_nova(this), cmd_channotelvl(this), cmd_set(this), cmd_status(this), cmd_perm(this),
		cmd_lostpass(this), cmd_email(this), cmd_changenick(this), cmd_botflag(this),
		cmd_transfer(this), cmd_spam(this), cmd_training(this),
		standin_timer(this)
	{
		this->SetAuthor("galaxynet-revival");
		this->SetVersion("1.0");
		ext = &exts;
	}

	~GalaxyNet()
	{
		ext = NULL;
	}


	/* ---- services2: some bots live on a second services server ----------
	 * services.<domain> and services2.<domain> are both shown on the network,
	 * as on the old GalaxyNet. The services process that is running links as
	 * its own name (services or services2) and introduces the other name as
	 * a server behind itself; each bot sits on its home server (services2_bots
	 * on services2, the rest on services), whichever process is running. */
	Server *Services2Child(bool create)
	{
		Configuration::Block *conf = Config->GetModule(this);
		const Anope::string s1 = conf->Get<const Anope::string>("services_name"),
			s2 = conf->Get<const Anope::string>("services2_name");
		if (!Me || s1.empty() || s2.empty() || conf->Get<const Anope::string>("services2_bots").empty())
			return NULL;
		const Anope::string &child = Me->GetName().equals_ci(s1) ? s2 : s1;
		if (child.equals_ci(Me->GetName()))
			return NULL;
		Server *cs = Server::Find(child);
		if (!cs && create)
		{
			cs = new Server(Me, child, 1, Config->GetBlock("serverinfo")->Get<const Anope::string>("description"), IRCD->SID_Retrieve(), true);
			if (Servers::GetUplink())
				IRCD->SendServer(cs);
		}
		return cs;
	}

	/* moves a bot to another of our servers, with a new UID from that server */
	void MoveBot(BotInfo *bi, Server *to, bool announce)
	{
		if (bi->server == to)
			return;
		announce = announce && bi->introduced;
		if (announce)
			IRCD->SendQuit(bi, "Moving to %s", to->GetName().c_str());
		BotListByUID->erase(bi->GetUID());
		UserListByUID.erase(bi->GetUID());
		if (bi->server && bi->server->users)
			--bi->server->users;
		bi->server = to;
		++to->users;
		Anope::string uid = IRCD->UID_Retrieve();
		if (!uid.empty())
			UidOf(bi) = to->GetSID() + uid.substr(Me->GetSID().length());
		(*BotListByUID)[bi->GetUID()] = bi;
		UserListByUID[bi->GetUID()] = bi;
		if (announce)
		{
			IRCD->SendClientIntroduction(bi);
			for (User::ChanUserList::const_iterator it = bi->chans.begin(); it != bi->chans.end(); ++it)
				IRCD->SendJoin(bi, it->second->chan, &it->second->status);
		}
	}

	void PlaceBots(bool announce)
	{
		Server *child = Services2Child(true);
		Configuration::Block *conf = Config->GetModule(this);
		const Anope::string s1 = conf->Get<const Anope::string>("services_name"),
			bots = conf->Get<const Anope::string>("services2_bots");
		for (botinfo_map::const_iterator it = BotListByNick->begin(); it != BotListByNick->end(); ++it)
		{
			BotInfo *bi = it->second;
			/* a twin (Q2) sits on the other server from its bot (Q) */
			Anope::string base = TwinOf(bi->nick);
			bool on2 = child && InWordList(bots, base.empty() ? bi->nick : base);
			if (!base.empty())
				on2 = !on2;
			/* home: services2_bots on services2, the rest on services */
			bool home_is_me = !child || (on2 != Me->GetName().equals_ci(s1));
			MoveBot(bi, home_is_me ? Me : child, announce);
		}
	}

	/* "Q2" -> "Q" when Q is in the twins list; "" for anything else */
	Anope::string TwinOf(const Anope::string &nick)
	{
		Configuration::Block *conf = Config->GetModule(this);
		const Anope::string twins = conf->Get<const Anope::string>("twins"), suffix = conf->Get<const Anope::string>("twin_suffix", "2");
		if (twins.empty() || suffix.empty() || nick.length() <= suffix.length() || !nick.substr(nick.length() - suffix.length()).equals_ci(suffix))
			return "";
		Anope::string base = nick.substr(0, nick.length() - suffix.length());
		return InWordList(twins, base) ? base : "";
	}

 public:
	/* Q2 stands in for Q: in a registered channel whose bot (Q) is not there
	 * at a check (every 15 seconds, so a quick CYCLE does not count), Q2 joins
	 * with the bot's modes; when Q is back, Q2 leaves at once. */
	void CheckStandIns()
	{
		Configuration::Block *conf = Config->GetModule(this);
		BotInfo *q = Config->GetClient("ChanServ");
		if (!q || !Me || !Servers::GetUplink() || !Servers::GetUplink()->IsSynced())
			return;
		BotInfo *twin = BotInfo::Find(q->nick + conf->Get<const Anope::string>("twin_suffix", "2"), true);
		if (!twin || TwinOf(twin->nick).empty())
			return;
		for (registered_channel_map::const_iterator it = RegisteredChannelList->begin(); it != RegisteredChannelList->end(); ++it)
		{
			ChannelInfo *ci = it->second;
			Channel *c = ci->c;
			if (!c || !ci->bi || ci->bi == twin)
				continue;
			bool bot_in = c->FindUser(ci->bi) != NULL, twin_in = c->FindUser(twin) != NULL;
			unsigned people = 0;   /* users who are not services */
			for (Channel::ChanUserList::const_iterator u = c->users.begin(); u != c->users.end(); ++u)
				if (!u->first->server->IsULined())
					++people;
			if (twin_in && (bot_in || !people))
				twin->Part(c, bot_in ? ci->bi->nick + " is back" : "");
			else if (!bot_in && !twin_in && people)
			{
				ChannelStatus status(Config->GetModule("botserv")->Get<const Anope::string>("botmodes"));
				twin->Join(c, &status);
				Log(LOG_DEBUG) << twin->nick << " stands in for " << ci->bi->nick << " on " << c->name;
			}
		}
	}

 private:
	class StandInTimer : public Timer
	{
		GalaxyNet *mod;
	 public:
		StandInTimer(GalaxyNet *m) : Timer(m, 15, Anope::CurTime, true), mod(m) { }
		void Tick(time_t) anope_override { mod->CheckStandIns(); }
	} standin_timer;

 public:
	void OnJoinChannel(User *u, Channel *c) anope_override
	{
		if (c->ci && u == c->ci->bi)
			CheckStandIns();
	}

	/* the [BOT] marker: NS INFO / WHOAMI, and the bot mode when the bot logs in */
	void OnNickInfo(CommandSource &source, NickAlias *na, InfoFormatter &info, bool) anope_override
	{
		Anope::string *f = ext->botflag.Get(na->nc);
		if (f)
		{
			Anope::string owner;
			spacesepstream(*f).GetToken(owner);
			info[_("Bot")] = "[BOT] of " + owner;
		}
	}

	void OnNickIdentify(User *u) anope_override
	{
		if (u->Account() && ext->botflag.HasExt(u->Account()))
			u->SetMode(Config->GetClient("NickServ"), "BOT");
	}

	void OnServerConnect() anope_override
	{
		PlaceBots(false);   /* before the burst: the child and its bots are sent with it */
	}

	void OnReload(Configuration::Conf *) anope_override
	{
		if (Me && Servers::GetUplink() && Servers::GetUplink()->IsSynced())
		{
			PlaceBots(true);
			ResaveAll();
		}
	}

	/* Writes every object to the database again. A change made while the
	 * database was unreachable (a cluster failing over) was lost there, though
	 * services still have it; failover.sh rehashes services (SIGHUP) when the
	 * database is back, so the database catches up. */
	void ResaveAll()
	{
		SQL::Data nothing;   /* forget what was last written, so everything is written */
		const std::list<Serializable *> &items = Serializable::GetItems();
		for (std::list<Serializable *>::const_iterator it = items.begin(); it != items.end(); ++it)
		{
			(*it)->UpdateCache(nothing);
			(*it)->QueueUpdate();
		}
		Log(LOG_DEBUG) << "galaxynet: queued " << items.size() << " objects to be saved again";
	}

	void OnServerQuit(Server *s) anope_override
	{
		/* someone SQUIT the child: keep its bots, on our own server for now */
		if (s->IsJuped() && s->GetUplink() == Me && s == Services2Child(false))
			for (botinfo_map::const_iterator it = BotListByNick->begin(); it != BotListByNick->end(); ++it)
				if (it->second->server == s)
					MoveBot(it->second, Me, true);
	}

	void OnBotCreate(BotInfo *bi) anope_override
	{
		if (Me && Servers::GetUplink() && Servers::GetUplink()->IsSynced())
			PlaceBots(true);
	}

	/* Per-user AOP / AVOICE, applied whenever Anope sets modes on join */
	void OnSetCorrectModes(User *user, Channel *chan, AccessGroup &access, bool &give_modes, bool &take_modes) anope_override
	{
		if (chan->ci && ext->noop.HasExt(chan->ci))
		{
			give_modes = false;    /* NOOP: no auto-op / auto-voice */
			return;
		}
		if (!give_modes || !chan->ci || !user->Account())
			return;
		const Anope::string &acc = user->Account()->display;
		if (ext->aop.HasExt(chan->ci) && InWordList(*ext->aop.Get(chan->ci), acc))
			chan->SetMode(chan->ci->WhoSends(), "OP", user->GetUID());
		else if (ext->avoice.HasExt(chan->ci) && InWordList(*ext->avoice.Get(chan->ci), acc))
			chan->SetMode(chan->ci->WhoSends(), "VOICE", user->GetUID());
	}

	/* SET NOOP ON: an op given by a user or server is taken away again.
	 * (Services themselves never give ops there: see OnPreCommand and
	 * OnSetCorrectModes.) */
	EventReturn OnChannelModeSet(Channel *c, MessageSource &setter, ChannelMode *mode, const Anope::string &param) anope_override
	{
		if (mode->name != "OP" || !c->ci || !ext->noop.HasExt(c->ci))
			return EVENT_CONTINUE;
		if (setter.GetBot() || (setter.GetServer() && setter.GetServer()->IsULined()))
			return EVENT_CONTINUE;
		User *u = User::Find(param);
		if (u && !u->server->IsULined())
			c->RemoveMode(c->ci->WhoSends(), "OP", u->GetUID());
		return EVENT_CONTINUE;
	}

	/* MS NOTE #chan: sending a channel note needs Q's MEMO level
	 * (SET #chan CHANNOTELVL n); SET #chan NOCHANNOTES ON disables them. */
	EventReturn OnPreCommand(CommandSource &source, Command *command, std::vector<Anope::string> &params) anope_override
	{
		/* Q OP #chan [nick] on a NOOP channel */
		if (command->name == "chanserv/modes" && source.command.equals_ci("OP") && !params.empty())
		{
			ChannelInfo *ci = ChannelInfo::Find(params[0]);
			if (ci && ext->noop.HasExt(ci))
			{
				source.Reply(_("\002%s\002 is set to NOOP: nobody may be opped."), ci->name.c_str());
				return EVENT_STOP;
			}
			return EVENT_CONTINUE;
		}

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

	/* Anope quits WITHOUT saving when the hub unlinks it (/SQUIT services:
	 * "Received ERROR from uplink"), losing everything since the last
	 * periodic save. Save on every shutdown; docker then restarts services,
	 * which link back to the hub. */
	void OnShutdown() anope_override
	{
		if (!Anope::ReadOnly)
			Anope::SaveDatabases();
	}

	void OnRestart() anope_override
	{
		if (!Anope::ReadOnly)
			Anope::SaveDatabases();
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
