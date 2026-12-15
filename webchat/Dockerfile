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
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl xz-utils openssl \
	&& if [ "$NODE" = apt ]; then apt-get install -y --no-install-recommends nodejs npm; fi \
	&& rm -rf /var/lib/apt/lists/*
RUN --mount=type=secret,id=ca,required=false \
	set -e; if [ -s /run/secrets/ca ]; then export CURL_CA_BUNDLE=/run/secrets/ca NODE_EXTRA_CA_CERTS=/run/secrets/ca; fi; \
	if [ "$NODE" != apt ]; then \
		case "$(dpkg --print-architecture)" in amd64) a=x64 ;; arm64) a=arm64 ;; *) echo "no Node.js build for this CPU" >&2; exit 1 ;; esac; \
		f=node-v$NODE_VERSION-linux-$a.tar.xz; cd /tmp; \
		curl -fsSLO "https://nodejs.org/dist/v$NODE_VERSION/$f"; \
		curl -fsSL "https://nodejs.org/dist/v$NODE_VERSION/SHASUMS256.txt" | grep " $f\$" | sha256sum -c -; \
		tar -xJf "$f" -C /usr/local --strip-components=1 --exclude='*.md' --exclude=LICENSE; rm -f "$f"; \
	fi; \
	node --version; \
	npm install -g --omit=dev --no-audit --no-fund "thelounge@$THELOUNGE_VERSION"; \
	npm cache clean --force
RUN useradd --system --home-dir /var/opt/thelounge --create-home lounge
COPY --chmod=755 entrypoint.sh /entrypoint.sh
ENV THELOUNGE_HOME=/var/opt/thelounge
EXPOSE 9000
ENTRYPOINT ["/entrypoint.sh"]
