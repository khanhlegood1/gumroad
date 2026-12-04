#!/bin/bash
set -e

cd "${APP_DIR:-/app}"

export RAILS_ENV="${RAILS_ENV:-production}"
export RACK_ENV="${RACK_ENV:-$RAILS_ENV}"
export PORT="${PORT:-3000}"
export RAILS_SERVE_STATIC_FILES="${RAILS_SERVE_STATIC_FILES:-true}"
export PUMA_WORKER_PROCESSES="${PUMA_WORKER_PROCESSES:-0}"
export RAILS_MAX_THREADS="${RAILS_MAX_THREADS:-3}"
export PUMA_ROOT="${PUMA_ROOT:-/app}"

if [ -z "${REVISION:-}" ] && [ -f /app/revision ]; then
  REVISION="$(cat /app/revision)"
  export REVISION
fi
export REVISION="${REVISION:-main}"

if [ -n "${CUSTOM_DOMAIN:-}" ]; then
  export CUSTOM_DOMAIN
  export ASSET_DOMAIN="${ASSET_DOMAIN:-$CUSTOM_DOMAIN}"
  export CUSTOM_PROTOCOL="${CUSTOM_PROTOCOL:-https}"
  if [ -z "${VITE_RUBY_ASSET_HOST:-}" ]; then
    export VITE_RUBY_ASSET_HOST="${CUSTOM_PROTOCOL}://${ASSET_DOMAIN}"
  fi
fi

if [ -z "${SECRET_KEY_BASE:-}" ] && [ -z "${RAILS_MASTER_KEY:-}" ]; then
  echo "WARNING: Neither SECRET_KEY_BASE nor RAILS_MASTER_KEY is set; generating an ephemeral SECRET_KEY_BASE for this container." >&2
  SECRET_KEY_BASE="$(ruby -rsecurerandom -e 'puts SecureRandom.hex(64)')"
  export SECRET_KEY_BASE
fi

if [ "${RUN_DB_MIGRATIONS:-false}" = "true" ]; then
  echo "Running database setup/migrations (bundle exec rails db:prepare)..."
  bundle exec rails db:prepare
fi

mkdir -p tmp/pids log
exec bundle exec puma -C config/puma.rb
