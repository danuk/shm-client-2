FROM --platform=$BUILDPLATFORM node:20-alpine AS builder

WORKDIR /app

COPY package*.json ./
RUN npm ci

COPY . .
RUN npm run build

FROM nginx:stable-alpine AS client

EXPOSE 80

COPY entry.sh integration-form.json runtime-config.jq /
RUN apk add --no-cache curl jq && chmod +x /entry.sh && \
    sed -i 's|application/json\s*json;|application/json json;\n    application/manifest+json webmanifest;|' /etc/nginx/mime.types

COPY nginx.conf /default.conf.template
COPY --from=builder /app/dist /app
COPY --from=builder /app/dist/index.html /index.html.template

ENTRYPOINT ["/entry.sh"]
