#!/bin/sh
# sync-secrets.sh - copies secrets/ (and, with --env, .env) from this machine to
# the network's other machines over SSH, then reloads the servers and services
# there and here (scripts/reload.sh).
#
#   ./scripts/sync-secrets.sh --setup-key [user@host ...]   once: makes the key pair
#   ./scripts/sync-secrets.sh [--dry-run] [--env] [--no-reload] [user@host ...]
#
#   --setup-key  makes an SSH key pair for syncing (SYNC_SSH_KEY) if there is
#                none, and installs its public key on the machines (asks for
#                their password this once); every later run logs in with it
#   --dry-run    show what would change, copy nothing
#   --env        copy .env too (normally it comes with git pull)
#   --no-reload  copy only
#   user@host    the machines to copy to (default: SYNC_HOSTS in .env)
#
# Settings in .env: SYNC_HOSTS (ssh targets, e.g. kyroskoh@hub-na2.galaxynet.cc;
# an alias from ~/.ssh/config works too, for another port), SYNC_PATH (the project
# folder there; relative: from that user's home; empty: the same path as here) and SYNC_SSH_KEY (the private key;
# empty: ~/.ssh/galaxynet_sync). rsync must be installed on
# both ends. Files only on the other machine are kept. .env.local is never copied:
# each machine has its own.
set -eu
cd "$(dirname "$0")/.."
HERE=$PWD
die() { echo "sync-secrets: $*" >&2; exit 1; }
set -a; _e=${GALAXYNET_ENV:-./.env}; case "$_e" in /*|./*) ;; *) _e="./$_e" ;; esac; . "$_e"; [ -f ./.env.local ] && . ./.env.local; set +a

dry=no; env=no; reload=yes; hosts=""; setup=no
for a in "$@"; do
	case "$a" in
		--dry-run) dry=yes ;;
		--env) env=yes ;;
		--no-reload) reload=no ;;
		--setup-key) setup=yes ;;
		-h|--help) sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
		-*) die "unknown option $a (see --help)" ;;
		*) hosts="$hosts $a" ;;
	esac
done
[ -n "$hosts" ] || hosts=$(echo "${SYNC_HOSTS:-}" | tr ',' ' ')
[ -n "$(echo $hosts)" ] || die "no machines: set SYNC_HOSTS in .env (e.g. root@hub-na2.galaxynet.cc) or name them"
REMOTE=${SYNC_PATH:-$HERE}
KEY=${SYNC_SSH_KEY:-$HOME/.ssh/galaxynet_sync}
case "$KEY" in "~/"*) KEY="$HOME/${KEY#\~/}" ;; esac

if [ "$setup" = yes ]; then
	command -v ssh-keygen >/dev/null || die "ssh-keygen is not installed: apt install openssh-client"
	if [ -f "$KEY" ]; then
		echo "Key pair: $KEY (already there)"
	else
		mkdir -p "$(dirname "$KEY")"; chmod 700 "$(dirname "$KEY")"
		ssh-keygen -q -t ed25519 -N "" -C "galaxynet-sync@$(hostname)" -f "$KEY" || die "could not make $KEY"
		echo "Key pair: $KEY (new; the private key never leaves this machine)"
	fi
	bad=""
	for h in $hosts; do
		echo "== $h: installing the public key (its password is asked once)"
		if ssh -i "$KEY" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=10 "$h" true 2>/dev/null; then
			echo "   already installed"
		elif ssh-copy-id -i "$KEY.pub" -o IdentitiesOnly=yes "$h" >/dev/null 2>&1 || \
			ssh -o IdentitiesOnly=no "$h" 'umask 077; mkdir -p ~/.ssh && cat >> ~/.ssh/authorized_keys' < "$KEY.pub"; then
			ssh -i "$KEY" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=10 "$h" true 2>/dev/null \
				&& echo "   installed: logins with the key work" || { echo "   installed, but a login with the key fails" >&2; bad="$bad $h"; }
		else
			echo "   could not install it" >&2; bad="$bad $h"
		fi
	done
	[ -z "$bad" ] || die "key not working on:$bad"
	echo "Now: ./scripts/sync-secrets.sh"
	exit 0
fi
[ -f "$KEY" ] || die "no key pair at $KEY: run ./scripts/sync-secrets.sh --setup-key first"
[ -d secrets ] || die "no secrets/ here: run ./setup.sh first"
command -v rsync >/dev/null || die "rsync is not installed here: apt install rsync"

# one SSH connection per machine, reused by every step (one password prompt at most)
CTL=$(mktemp -d)
trap 'for h in $hosts; do ssh -o ControlPath="$CTL/%C" -O exit "$h" 2>/dev/null || true; done; rm -rf "$CTL"' EXIT
# the sync key only, and never a password prompt (a missing key fails at once)
SSH="ssh -i $KEY -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=15 -o ControlMaster=auto -o ControlPath=$CTL/%C -o ControlPersist=120"

q() { printf "'%s'" "$(printf %s "$1" | sed "s/'/'\\\\''/g")"; }   # quoted for the remote shell
failed=""
for h in $hosts; do
	echo "== $h:$REMOTE"
	if ! $SSH "$h" true 2>/dev/null; then
		echo "   SSH with the key refused: ./scripts/sync-secrets.sh --setup-key $h" >&2
		failed="$failed $h"; continue
	fi
	# what the user there lacks, in plain words (it need not be root)
	why=$($SSH "$h" "cd $(q "$REMOTE") 2>/dev/null || { echo \"no project at $REMOTE (SYNC_PATH; a relative path is from \$(whoami)'s home)\"; exit; }
		test -x scripts/reload.sh || { echo \"no project at $REMOTE (scripts/reload.sh missing)\"; exit; }
		command -v rsync >/dev/null || { echo 'rsync is not installed there: sudo apt install rsync'; exit; }
		mkdir -p secrets 2>/dev/null; test -w secrets && test -x secrets && ! find secrets ! -user \$(whoami) -print -quit 2>/dev/null | grep -q . \
			|| { echo \"\$(whoami) does not own $REMOTE/secrets there: sudo chown -R \$(whoami): $(q "$REMOTE")/secrets\"; exit; }
		[ $(q "$reload") = no ] || docker ps >/dev/null 2>&1 \
			|| echo \"\$(whoami) cannot use Docker there, so it cannot reload: sudo usermod -aG docker \$(whoami), then log in again\"" 2>&1)
	if [ -n "$why" ]; then
		echo "   $why" >&2
		failed="$failed $h"; continue
	fi
	opts="-a --itemize-changes"
	[ "$dry" = yes ] && opts="$opts --dry-run"
	# secrets/ stays private there as here
	$SSH "$h" "mkdir -p $(q "$REMOTE")/secrets && chmod 700 $(q "$REMOTE")/secrets"
	changes=$(rsync $opts -e "$SSH" secrets/ "$h:$REMOTE/secrets/") || { echo "   copy failed" >&2; failed="$failed $h"; continue; }
	if [ "$env" = yes ]; then
		changes="$changes$(rsync $opts -e "$SSH" "$_e" "$h:$REMOTE/$(basename "$_e")")" || { echo "   copy of .env failed" >&2; failed="$failed $h"; continue; }
	fi
	if [ -z "$changes" ]; then echo "   up to date"; else echo "$changes" | sed 's/^/   /'; fi
	[ "$dry" = yes ] && continue
	if [ "$reload" = yes ] && [ -n "$changes" ]; then
		out=$($SSH "$h" "cd $(q "$REMOTE") && ./scripts/reload.sh" 2>&1) || failed="$failed $h"
		echo "$out" | sed 's/^/   /'
	fi
done

[ "$dry" = yes ] && { echo "(dry run: nothing copied)"; exit 0; }
if [ "$reload" = yes ]; then
	echo "== here"
	out=$(./scripts/reload.sh 2>&1) || failed="$failed here"
	echo "$out" | sed 's/^/   /'
fi
[ -z "$failed" ] || die "not done on:$failed"
echo "Done. Check with /map as an oper: every server and services server listed."
