# Deploying Gumroad to Spaceship Hyperlift

This repository uses a two-part setup tailored for **Spaceship Hyperlift Micro**:

1. **`.github/workflows/hyperlift-image.yml` + `docker/hyperlift/Dockerfile.build`**: GitHub Actions builds the full Ruby 3.4 + Node 22 + Vite/Tailwind production image and pushes it to `ghcr.io/khanhlegood1/gumroad:hyperlift`.
2. **Root `Dockerfile`**: Pulls `ghcr.io/khanhlegood1/gumroad:hyperlift` so Hyperlift's constrained Kaniko builder doesn't have to compile native C/C++ gems or Vite bundles inside a ~512 MiB build pod.

## 1. Build & Publish the GHCR Image (One-Time Setup)

1. Push/merge to `main` (or run **Actions → Build Hyperlift Docker image → Run workflow**).
2. Wait for `.github/workflows/hyperlift-image.yml` to finish pushing `ghcr.io/khanhlegood1/gumroad:hyperlift`.
3. **One-time only**: Make the GHCR package public so Hyperlift can pull it unauthenticated:
   - Open `https://github.com/users/khanhlegood1/packages/container/gumroad/settings`
   - Under **Danger Zone → Change visibility**, set it to **Public**.

## 2. Spaceship Hyperlift Manager Setup

In **HyperLift Manager → Set up application**:

- **Application name**: e.g. `gumroad`
- **GitHub repository**: `khanhlegood1/gumroad`
- **Repository branch**: `main`
- **Dockerfile**: `Dockerfile`
- **Automatic builds**: Enabled (optional — note that if enabled on push to `main`, wait for the GitHub Action to finish pushing `:hyperlift` before triggering a Hyperlift build)
- **Container port**: `3000`
- **Healthcheck path**: `/healthcheck`

## 3. Required External Services

Hyperlift runs a single container. Gumroad requires external managed services accessible over the network:

1. **MySQL 8.4** (required for all pages): e.g. Aiven, Railway, DigitalOcean Managed MySQL, or a VPS running MySQL 8.4 with `utf8mb4`.
2. **Redis / Valkey** (recommended; needed for Sidekiq, Rack::Attack, Flipper, sessions/rate limits): e.g. Upstash, Redis Cloud, Railway, or Aiven.
3. **S3 / Object Storage** (or set `ACTIVE_STORAGE_SERVICE=local` for basic testing; local disk is ephemeral on container restarts).
4. **Optional**:
   - **Memcached**: If `MEMCACHE_SERVERS` is omitted, Rails automatically falls back to an in-process `:memory_store` (`32 MB`).
   - **Elasticsearch 7.x**: Required only if you use Discover/product search indexing (`ELASTICSEARCH_HOST`).

## 4. Environment Variables in Hyperlift

Set these under your Hyperlift application environment variables:

### Core & Domain (match your Hyperlift ingress host)

```env
RAILS_ENV=production
RAILS_SERVE_STATIC_FILES=true
CUSTOM_DOMAIN=d05b6a6f6f7049b92fd4de2e3af380cb.ingress-vorlis.hyperlift.io
ASSET_DOMAIN=d05b6a6f6f7049b92fd4de2e3af380cb.ingress-vorlis.hyperlift.io
CUSTOM_PROTOCOL=https
SECRET_KEY_BASE=<generate with: openssl rand -hex 64>
DEVISE_SECRET_KEY=<generate with: openssl rand -hex 64>
```

### Database (either `DATABASE_URL` or individual `DATABASE_*` vars)

```env
DATABASE_URL=mysql2://USER:PASSWORD@HOST:3306/gumroad_production
```

Or:

```env
DATABASE_HOST=your-mysql-host
DATABASE_PORT=3306
DATABASE_NAME=gumroad_production
DATABASE_USERNAME=your-user
DATABASE_PASSWORD=your-password
```

### Redis (either `REDIS_URL` or `REDIS_HOST`)

```env
REDIS_URL=rediss://default:PASSWORD@your-redis-host:6379
```

### First-time DB Schema Initialization

On the very first deploy against an empty MySQL database, set:

```env
RUN_DB_MIGRATIONS=true
```

Once the first deploy succeeds and `db/schema.rb` has been loaded, you can set `RUN_DB_MIGRATIONS=false` (or remove it) for faster restarts.

### Storage (optional fallback for initial smoke testing)

```env
ACTIVE_STORAGE_SERVICE=local
```

For real uploads in production, configure AWS S3 credentials (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_DEFAULT_REGION`, `PUBLIC_STORAGE_S3_BUCKET`, etc. from `.env.production.example`) and keep `ACTIVE_STORAGE_SERVICE=amazon`.

## 5. Note on Hyperlift Micro (`0.25 vCPU / 0.5 GiB RAM`)

- `docker/hyperlift/Dockerfile.build` and `docker/hyperlift/entrypoint.sh` default to `PUMA_WORKER_PROCESSES=0` (single-process Puma) and `RAILS_MAX_THREADS=3` with `libjemalloc2`, `MALLOC_ARENA_MAX=2`, and a `32 MB` memory cache fallback to stay as lean as possible.
- `ffmpeg` is omitted by default in `docker/hyperlift/Dockerfile.build` (pass build arg `INSTALL_FFMPEG=true` if you also run video poster extraction).
- However, Gumroad is a large Rails 8 + React/Vite monolith; **0.5 GiB RAM is right at the lower limit** and may OOM under traffic or during `RUN_DB_MIGRATIONS=true` schema loading. If the container restarts with exit code `137` (OOMKilled), upgrade to a **1 GiB+** Hyperlift plan or run `bundle exec rails db:prepare` from a local machine pointing at your external MySQL instance.
