# Standalone production Dockerfile for Spaceship Hyperlift (and single-container PaaS deploys)
ARG RUBY_VERSION=3.4.12
FROM ruby:${RUBY_VERSION}-slim-bookworm AS base

ENV APP_DIR=/app \
    BUNDLE_PATH=/bundle_path \
    LANG=C.UTF-8

WORKDIR /app

# -----------------------------------------------------------------------------
# Builder stage: Ruby gems, Node.js, Vite/Tailwind asset precompile, Bootsnap
# -----------------------------------------------------------------------------
FROM base AS builder

ARG NODE_VERSION=22.23.4
ARG BUNDLE_GEMS__CONTRIBSYS__COM=""
ARG CUSTOM_DOMAIN=""
ARG CUSTOM_PROTOCOL="https"
ARG ASSET_DOMAIN=""
ARG REVISION="hyperlift"

RUN apt-get update -y -qq \
  && apt-get install -yq --no-install-recommends \
    build-essential \
    ca-certificates \
    curl \
    default-libmysqlclient-dev \
    git \
    gnupg \
    libcurl4-openssl-dev \
    libffi-dev \
    liblzma-dev \
    libssl-dev \
    libxml2-dev \
    libyaml-dev \
    pkg-config \
    ruby-dev \
    zlib1g-dev \
  && mkdir -p /etc/apt/keyrings \
  && curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key | gpg --batch --yes --dearmor -o /etc/apt/keyrings/nodesource.gpg \
  && echo "deb [signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_22.x nodistro main" > /etc/apt/sources.list.d/nodesource.list \
  && apt-get update -y -qq \
  && (apt-get install -yq --no-install-recommends "nodejs=${NODE_VERSION}-1nodesource1" || apt-get install -yq --no-install-recommends nodejs) \
  && corepack enable \
  && rm -rf /var/lib/apt/lists/*

COPY Gemfile Gemfile.lock .ruby-version ./
RUN gem install "bundler:$(awk '/BUNDLED WITH/{getline; print}' Gemfile.lock | tr -d ' ')" --no-document \
  && bundle config set --local without 'development test' \
  && if [ -n "$BUNDLE_GEMS__CONTRIBSYS__COM" ]; then \
       BUNDLE_GEMS__CONTRIBSYS__COM="$BUNDLE_GEMS__CONTRIBSYS__COM" bundle install --jobs 4 --retry 3; \
     else \
       env -u BUNDLE_GEMS__CONTRIBSYS__COM bundle install --jobs 4 --retry 3; \
     fi \
  && chmod -R a+rX "${BUNDLE_PATH}" \
  && rm -rf "${BUNDLE_PATH}"/ruby/*/cache /root/.bundle/cache

COPY package.json package-lock.json .npmrc ./
COPY patches ./patches
RUN PUPPETEER_SKIP_DOWNLOAD=true NODE_ENV=development npm ci \
  && rm -rf /root/.npm /root/.cache

COPY . .

RUN echo "${REVISION}" > /app/revision \
  && if [ -n "$CUSTOM_DOMAIN" ]; then export CUSTOM_DOMAIN; else unset CUSTOM_DOMAIN; fi \
  && if [ -n "$ASSET_DOMAIN" ]; then export ASSET_DOMAIN; else unset ASSET_DOMAIN; fi \
  && RAILS_ENV=production \
     NODE_ENV=production \
     PUPPETEER_SKIP_DOWNLOAD=true \
     VITE_RUBY_SKIP_ASSETS_PRECOMPILE_INSTALL=true \
     SECRET_KEY_BASE=build-placeholder-secret-key-base \
     DEVISE_SECRET_KEY=build-placeholder-devise-secret-key \
     REVISION="${REVISION}" \
     DATABASE_NAME=gumroad_build \
     DATABASE_HOST=127.0.0.1 \
     DATABASE_PORT=3306 \
     DATABASE_USERNAME=gumroad \
     REDIS_HOST=127.0.0.1:6379/0 \
     RACK_ATTACK_REDIS_HOST=127.0.0.1:6379/3 \
     ELASTICSEARCH_HOST=http://127.0.0.1:9200 \
     bundle exec rake js:export assets:precompile \
  && bundle exec bootsnap precompile --gemfile app/ lib/ \
  && rm -rf node_modules spec test tmp/cache/assets /tmp/node-compile-cache

# -----------------------------------------------------------------------------
# Runtime stage: lean production image
# -----------------------------------------------------------------------------
FROM base AS runtime

RUN apt-get update -y -qq \
  && apt-get install -yq --no-install-recommends \
    ca-certificates \
    curl \
    ffmpeg \
    imagemagick \
    libjemalloc2 \
    libmariadb3 \
    libyaml-0-2 \
    tzdata \
  && rm -rf /var/lib/apt/lists/*

RUN sed -r 's/(name="memory" value=")[^"]+"/\1256MiB"/' -i /etc/ImageMagick-6/policy.xml \
  && sed -r 's/(name="disk" value=")[^"]+"/\11GiB"/' -i /etc/ImageMagick-6/policy.xml \
  && sed -r 's/(name="width" value=")[^"]+"/\150KP"/' -i /etc/ImageMagick-6/policy.xml \
  && sed -r 's/(name="height" value=")[^"]+"/\150KP"/' -i /etc/ImageMagick-6/policy.xml \
  && sed -i 's@</policymap>@  <policy domain="coder" rights="none" pattern="*" />\n  <policy domain="coder" rights="read|write" pattern="{GIF,JPEG,JPG,PNG,PNG8,PNG24,PNG32,WEBP,TIFF,TIF,BMP,BMP2,BMP3,PSD}" />\n</policymap>@' /etc/ImageMagick-6/policy.xml

RUN useradd -ms /bin/bash app

COPY --from=builder /usr/local/bundle /usr/local/bundle
COPY --from=builder "${BUNDLE_PATH}" "${BUNDLE_PATH}"
COPY --from=builder --chown=app:app /app /app

RUN mkdir -p /app/tmp/pids /app/log /app/storage \
  && chown -R app:app /app/tmp /app/log /app/storage \
  && chmod +x /app/docker/hyperlift/entrypoint.sh

ENV LD_PRELOAD=/usr/lib/x86_64-linux-gnu/libjemalloc.so.2 \
    RAILS_ENV=production \
    RACK_ENV=production \
    RAILS_SERVE_STATIC_FILES=true \
    PUMA_WORKER_PROCESSES=0 \
    RAILS_MAX_THREADS=3 \
    PORT=3000 \
    IN_DOCKER=true

USER app

EXPOSE 3000

HEALTHCHECK --interval=30s --timeout=5s --start-period=45s --retries=3 \
  CMD curl -fsS "http://127.0.0.1:${PORT}/healthcheck" || exit 1

CMD ["/app/docker/hyperlift/entrypoint.sh"]
