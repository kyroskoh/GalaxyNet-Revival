# The web chat: The Lounge in public mode, a gateway from the browser (HTTPS)
# to the IRC servers (SSL on 6697). See docs/DEPLOYMENT.md, "Web chat".
#
# NODE=nodejs.org (default): the official Node.js build, checked against the
# release's SHASUMS256.txt. NODE=apt: Ubuntu's Node.js, which runs The Lounge
# 4.4.x only (THELOUNGE_VERSION=4.4.3).
# Behind a proxy that re-signs TLS: docker build --secret id=ca,src=<ca.pem>
FROM ubuntu:24.04
ARG NODE=nodejs.org
ARG NODE_VERSION=22.24.0
ARG THELOUNGE_VERSION=4.5.2
# git: The Lounge installs one dependency (irc-framework) from GitHub, over HTTPS.
# It is installed into /opt/thelounge, not with npm -g: npm -g cannot build such a dependency.
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl xz-utils openssl git \
	&& if [ "$NODE" = apt ]; then apt-get install -y --no-install-recommends nodejs npm; fi \
	&& rm -rf /var/lib/apt/lists/*
RUN --mount=type=secret,id=ca,required=false \
	set -e; if [ -s /run/secrets/ca ]; then export CURL_CA_BUNDLE=/run/secrets/ca NODE_EXTRA_CA_CERTS=/run/secrets/ca GIT_SSL_CAINFO=/run/secrets/ca; fi; \
	if [ "$NODE" != apt ]; then \
		case "$(dpkg --print-architecture)" in amd64) a=x64 ;; arm64) a=arm64 ;; *) echo "no Node.js build for this CPU" >&2; exit 1 ;; esac; \
		f=node-v$NODE_VERSION-linux-$a.tar.xz; cd /tmp; \
		curl -fsSLO "https://nodejs.org/dist/v$NODE_VERSION/$f"; \
		curl -fsSL "https://nodejs.org/dist/v$NODE_VERSION/SHASUMS256.txt" | grep " $f\$" | sha256sum -c -; \
		tar -xJf "$f" -C /usr/local --strip-components=1 --exclude='*.md' --exclude=LICENSE; rm -f "$f"; \
	fi; \
	node --version; \
	git config --global url."https://github.com/".insteadOf ssh://git@github.com/; \
	git config --global --add url."https://github.com/".insteadOf git@github.com:; \
	mkdir -p /opt/thelounge; cd /opt/thelounge; \
	npm install --no-audit --no-fund "thelounge@$THELOUNGE_VERSION"; \
	ln -s /opt/thelounge/node_modules/.bin/thelounge /usr/local/bin/thelounge; \
	thelounge --version; \
	npm cache clean --force
RUN useradd --system --home-dir /var/opt/thelounge --create-home lounge
COPY lounge /opt/galaxynet-lounge
COPY --chmod=755 entrypoint.sh /entrypoint.sh
ENV THELOUNGE_HOME=/var/opt/thelounge
EXPOSE 9000
ENTRYPOINT ["/entrypoint.sh"]
