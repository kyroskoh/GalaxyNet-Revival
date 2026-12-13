/*
 * galaxynet_linkpolicy - who may link which servers (GalaxyNet revival)
 *
 * Every server has link blocks to the hubs, hubs to every leaf, and leaves
 * also to each other for emergencies (all hubs down). UnrealIRCd lets an
 * oper with "route" /CONNECT or /SQUIT anything with a link block, so this
 * module narrows it down by role (secrets/opers.conf, scripts/oper.sh):
 *
 *   netadmin     anything, including leaf <-> leaf links
 *   hubadmin     only links that touch one of their hubs:
 *                /CONNECT <their hub> ..., /CONNECT <x> <port> <their hub>,
 *                /SQUIT <their hub> or a server linked directly to it
 *   serveradmin  (operclass locop: local only) /CONNECT to a hub only
 *
 * It reads conf/galaxynet-linkpolicy.txt (written by the container's
 * entrypoint / scripts/regen.sh) on every check, so changes apply at once:
 *   hub <server name>
 *   scope <oper block name> <server name> [<server name> ...]
 *
 * GPL-2.0, like UnrealIRCd.
 */

#include "unrealircd.h"

ModuleHeader MOD_HEADER = {
	"third/galaxynet_linkpolicy",
	"1.1",
	"Role-based /CONNECT and /SQUIT: netadmin, hubadmin, serveradmin",
	"galaxynet-revival",
	"unrealircd-6",
};

CMD_OVERRIDE_FUNC(galaxynet_override_connect);
CMD_OVERRIDE_FUNC(galaxynet_override_squit);

#define POLICY_FILE CONFDIR "/galaxynet-linkpolicy.txt"

/* Looks <word> up in the policy file.
 * kind "hub": is <name> a hub?
 * kind "scope": returns 1 if <oper> has a scope line and <name> is in it,
 *   0 if it has a scope line without <name>, -1 if it has no scope line. */
static int policy_lookup(const char *kind, const char *oper, const char *name)
{
	FILE *f = fopen(POLICY_FILE, "r");
	char line[2048], *p, *tok;
	int found_scope = -1;

	if (!f)
		return strcmp(kind, "hub") ? -1 : 0;
	while (fgets(line, sizeof(line), f))
	{
		stripcrlf(line);
		tok = strtoken(&p, line, " \t");
		if (!tok)
			continue;
		if (!strcmp(kind, "hub") && !strcmp(tok, "hub"))
		{
			tok = strtoken(&p, NULL, " \t");
			if (tok && !strcasecmp(tok, name))
			{
				fclose(f);
				return 1;
			}
		}
		else if (!strcmp(kind, "scope") && !strcmp(tok, "scope"))
		{
			tok = strtoken(&p, NULL, " \t");
			if (!tok || !oper || strcasecmp(tok, oper))
				continue;
			found_scope = 0;
			while ((tok = strtoken(&p, NULL, " \t")))
				if (!strcasecmp(tok, name))
				{
					fclose(f);
					return 1;
				}
		}
	}
	fclose(f);
	return strcmp(kind, "hub") ? found_scope : 0;
}

static const char *operlogin(Client *client)
{
	return (client->user && client->user->operlogin) ? client->user->operlogin : NULL;
}

static void deny(Client *client, const char *why)
{
	sendnotice(client, "*** %s", why);
	sendnumeric(client, ERR_NOPRIVILEGES);
}

MOD_INIT()
{
	MARK_AS_GLOBAL_MODULE(modinfo);
	return MOD_SUCCESS;
}

MOD_LOAD()
{
	if (!CommandOverrideAdd(modinfo->handle, "CONNECT", 0, galaxynet_override_connect) ||
	    !CommandOverrideAdd(modinfo->handle, "SQUIT", 0, galaxynet_override_squit))
		return MOD_FAILED;
	return MOD_SUCCESS;
}

MOD_UNLOAD()
{
	return MOD_SUCCESS;
}

/* /CONNECT <server> [<port> [<remote server>]] */
CMD_OVERRIDE_FUNC(galaxynet_override_connect)
{
	if (MyUser(client) && IsOper(client) && (parc > 1) && !BadPtr(parv[1]))
	{
		const char *login = operlogin(client);
		int scoped = policy_lookup("scope", login, parv[1]);

		if (!ValidatePermissionsForPath("route:global", client, NULL, NULL, NULL))
		{
			/* server admin: link this server to a hub, nothing else */
			if (!policy_lookup("hub", NULL, parv[1]))
			{
				deny(client, "Server admins may only link their server to a hub. "
				             "Linking servers to each other needs a network admin.");
				return;
			}
		}
		else if (scoped == 0)
		{
			/* hub admin: the target or the server that dials must be one of their hubs */
			const char *remote = (parc > 3 && !BadPtr(parv[3])) ? parv[3] : me.name;
			if (policy_lookup("scope", login, remote) != 1)
			{
				deny(client, "Hub admins may only link servers to their own hub(s).");
				return;
			}
		}
	}
	CALL_NEXT_COMMAND_OVERRIDE();
}

/* /SQUIT <server> [:reason] */
CMD_OVERRIDE_FUNC(galaxynet_override_squit)
{
	if (MyUser(client) && IsOper(client) && (parc > 1) && !BadPtr(parv[1]) &&
	    ValidatePermissionsForPath("route:global", client, NULL, NULL, NULL))
	{
		const char *login = operlogin(client);
		if (policy_lookup("scope", login, parv[1]) == 0)
		{
			/* hub admin: their hub, or a server linked directly to it */
			Client *target = find_server(parv[1], NULL);
			if (!target || !target->uplink || policy_lookup("scope", login, target->uplink->name) != 1)
			{
				deny(client, "Hub admins may only unlink their own hub(s) or servers linked directly to them.");
				return;
			}
		}
	}
	CALL_NEXT_COMMAND_OVERRIDE();
}
