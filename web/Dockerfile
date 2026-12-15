# The website, built with the network's .env and served by nginx.
# Build context: the project root (docker-compose.yml sets it), so the build
# can read .env. Only .env, web/ and the published documents (docs/, OPERS.md,
# ARCHITECTURE.md: the /guides/ pages) are copied in; secrets/ never is, so this
# build leaves out the protected guides, which need OPS_DOCS_PASSWORD.
FROM node:22-alpine AS build
WORKDIR /src/web
COPY web/package.json web/package-lock.json ./
RUN npm ci
COPY .env /src/.env
COPY docs/ /src/docs/
COPY OPERS.md ARCHITECTURE.md /src/
COPY web/ ./
ARG SITE_URL=
ARG SITE_BASE=/
ENV SITE_URL=$SITE_URL SITE_BASE=$SITE_BASE
RUN npm run build

FROM nginx:alpine
COPY web/nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /src/web/dist /usr/share/nginx/html
EXPOSE 80
