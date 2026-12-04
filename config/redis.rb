# frozen_string_literal: true

redis_host = ENV["REDIS_HOST"]
redis_url = if redis_host && !redis_host.empty?
  "redis://#{redis_host}"
else
  ENV.fetch("REDIS_URL", "redis://localhost:6379/0")
end
$redis = Redis.new(url: redis_url)

# What a stalled read or write raises. redis-client reports its own timeouts and connection
# failures as RedisClient::Error, which is not a Redis::BaseError, so a rescue naming only the
# latter misses the failure it was written for.
REDIS_TRANSPORT_ERRORS = [Redis::BaseError, RedisClient::Error].freeze
