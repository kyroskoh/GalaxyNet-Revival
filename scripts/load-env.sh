# load-env.sh - (sourced, inside a container) re-reads the network settings
# from the mounted project folder, so scripts/reload.sh can apply changes to
# .env and secrets/galaxynet.env without recreating the containers.
# Containers get the settings from env_file when they are created; this
# refreshes them. GALAXYNET_ENV_PATH is the env file, relative to the project.
_gn_env="/galaxynet/project/${GALAXYNET_ENV_PATH:-.env}"
if [ -f "$_gn_env" ]; then
	set -a
	. "$_gn_env"
	[ -f /galaxynet/secrets/galaxynet.env ] && . /galaxynet/secrets/galaxynet.env
	# this machine's choices (scripts/compose-servers.sh)
	[ -f /galaxynet/project/.env.local ] && . /galaxynet/project/.env.local
	set +a
fi
unset _gn_env
