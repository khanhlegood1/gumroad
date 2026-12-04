# Deploying Gumroad to Spaceship Hyperlift

This repository includes a standalone root `Dockerfile` and `docker/hyperlift/entrypoint.sh` tailored for single-container deployments on **Spaceship Hyperlift**.

## 1. Spaceship Hyperlift Manager Setup

In **HyperLift Manager → Set up application**:

- **Application name**: e.g. `gumroad`
- **GitHub repository**: `khanhlegood1/gumroad`
- **Repository branch**: `main` (after merging the PR)
- **Dockerfile**: `Dockerfile`
- **Automatic builds**: Enabled (optional)
- **Container port**: `3000`
- **Healthcheck path**: `/healthcheck`

## 2. Required External Services

Hyperlift runs a single container. Gumroad requires external managed services accessible over the network:

1. **MySQL 8.4** (required for all pages): e.g. Aiven, Railway, DigitalOcean Managed MySQL, or a VPS running MySQL 8.4 with `utf8mb4`.
2. **Redis / Valkey** (recommended; needed for Sidekiq, Rack::Attack, Flipper, sessions/rate limits): e.g. Upstash, Redis Cloud, Railway, or Aiven.
3. **S3 / Object Storage** (or set `ACTIVE_STORAGE_SERVICE=local` for basic testing; local disk is ephemeral on container restarts).
4. **Optional**:
   - **Memcached**: If `MEMCACHE_SERVERS` is omitted, Rails automatically falls back to an in-process `:memory_store` (`32 MB`).
   - **Elasticsearch 7.x**: Required only if you use Discover/product search indexing (`ELASTICSEARCH_HOST`).

## 3. Environment Variables in Hyperlift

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

## 4. Note on Hyperlift Micro (`0.25 vCPU / 0.5 GiB RAM`)

- `Dockerfile` and `entrypoint.sh` default to `PUMA_WORKER_PROCESSES=0` (single-process Puma) and `RAILS_MAX_THREADS=3` with `libjemalloc2` and a `32 MB` memory cache fallback to stay as lean as possible.
- To keep Hyperlift Kaniko builds fast and compact, `ffmpeg` is omitted by default in `Dockerfile` (pass build arg `INSTALL_FFMPEG=true` if you also run video poster extraction).
- However, Gumroad is a large Rails 8 + React/Vite monolith; **0.5 GiB RAM is right at the lower limit** and may OOM under traffic or during `RUN_DB_MIGRATIONS=true` schema loading. If the container restarts with exit code `137` (OOMKilled), upgrade to a **1 GiB+** Hyperlift plan or run `bundle exec rails db:prepare` from a local machine pointing at your external MySQL instance.
