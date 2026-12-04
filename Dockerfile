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

# Official ruby:*-slim-bookworm already ships Ruby 3.4 headers in /usr/local/include.
# Avoid Debian's ruby-dev (pulls Ruby 3.1 + ICU) and NodeSource apt/gnupg (pulls Python 3.11),
# which inflate image layers and slow down constrained builders like Kaniko.
RUN apt-get update -y -qq \
  && apt-get install -yq --no-install-recommends \
    build-essential \
    ca-certificates \
    curl \
    default-libmysqlclient-dev \
    git \
    libffi-dev \
    libssl-dev \
    libyaml-dev \
    pkg-config \
    xz-utils \
    zlib1g-dev \
  && ARCH="$(dpkg --print-architecture)" \
  && case "$ARCH" in \
       amd64) NODE_ARCH="x64" ;; \
       arm64) NODE_ARCH="arm64" ;; \
       *) echo "Unsupported architecture: $ARCH" >&2; exit 1 ;; \
     esac \
  && curl -fsSL "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-${NODE_ARCH}.tar.xz" \
     | tar -xJ -C /usr/local --strip-components=1 \
  && rm -rf /var/lib/apt/lists/*

COPY Gemfile Gemfile.lock .ruby-version ./
RUN echo "gem: --no-document" > /etc/gemrc \
  && gem install "bundler:$(awk '/BUNDLED WITH/{getline; print}' Gemfile.lock | tr -d ' ')" --no-document \
  && bundle config set --local without 'development test' \
  && export MAKEFLAGS="-j1" CFLAGS="-O1 -fPIC" CXXFLAGS="-O0 -fPIC" MALLOC_ARENA_MAX=2 RUBY_GC_HEAP_GROWTH_FACTOR=1.1 BUNDLE_DISABLE_PLATFORM_WARNINGS=true \
  && if [ -n "$BUNDLE_GEMS__CONTRIBSYS__COM" ]; then \
       BUNDLE_GEMS__CONTRIBSYS__COM="$BUNDLE_GEMS__CONTRIBSYS__COM" bundle install --jobs 1 --retry 3; \
     else \
       env -u BUNDLE_GEMS__CONTRIBSYS__COM bundle install --jobs 1 --retry 3; \
     fi \
  && chmod -R a+rX "${BUNDLE_PATH}" \
  && rm -rf "${BUNDLE_PATH}"/ruby/*/cache /root/.bundle/cache

COPY package.json package-lock.json .npmrc ./
COPY patches ./patches
RUN PUPPETEER_SKIP_DOWNLOAD=true NODE_ENV=development MALLOC_ARENA_MAX=2 NODE_OPTIONS="--max-old-space-size=512" npm ci --no-audit --no-fund --prefer-offline \
  && rm -rf /root/.npm /root/.cache

# Copy only application/build files so spec/ (~284 MB), test/, and docs/ are never snapshotted.
COPY config.ru Rakefile postcss.config.js tsconfig.json vite.config.ts vite.config.widget.ts auto-imports.d.ts ./
COPY app ./app
COPY bin ./bin
COPY config ./config
COPY db ./db
COPY lib ./lib
COPY public ./public
COPY scripts ./scripts
COPY vendor ./vendor
COPY docker/hyperlift ./docker/hyperlift

RUN echo "${REVISION}" > /app/revision \
  && if [ -n "$CUSTOM_DOMAIN" ]; then export CUSTOM_DOMAIN; else unset CUSTOM_DOMAIN; fi \
  && if [ -n "$ASSET_DOMAIN" ]; then export ASSET_DOMAIN; else unset ASSET_DOMAIN; fi \
  && export RAILS_ENV=production \
     NODE_ENV=production \
     MALLOC_ARENA_MAX=2 \
     NODE_OPTIONS="--max-old-space-size=512" \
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
  && bundle exec rake js:export \
  && npm run build:pages-tailwind \
  && VITE_RUBY_MODE=production npx vite build \
  && PROTOCOL="${CUSTOM_PROTOCOL:-https}" \
     DOMAIN="${CUSTOM_DOMAIN:-gumroad.com}" \
     ROOT_DOMAIN="${CUSTOM_DOMAIN:-gumroad.com}" \
     SHORT_DOMAIN="gum.co" \
     npm run build:widget \
  && bundle exec bootsnap precompile --gemfile app/ lib/ \
  && rm -rf node_modules tmp/cache/assets /tmp/node-compile-cache

# -----------------------------------------------------------------------------
# Runtime stage: lean production image
# -----------------------------------------------------------------------------
FROM base AS runtime

ARG INSTALL_FFMPEG=false

RUN apt-get update -y -qq \
  && apt-get install -yq --no-install-recommends \
    ca-certificates \
    curl \
    imagemagick \
    libjemalloc2 \
    libmariadb3 \
    libyaml-0-2 \
    tzdata \
    $(if [ "$INSTALL_FFMPEG" = "true" ]; then echo "ffmpeg"; fi) \
  && mkdir -p /usr/local/lib \
  && ln -sf /usr/lib/*-linux-gnu/libjemalloc.so.2 /usr/local/lib/libjemalloc.so.2 \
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

ENV LD_PRELOAD=/usr/local/lib/libjemalloc.so.2 \
    MALLOC_ARENA_MAX=2 \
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
