require "net/http"
require "uri"
require "json"

module Shipeasy
  module I18n
    class LabelFetcher
      LABEL_KEY_PREFIX = "i18n:strings:"

      def initialize(config = Shipeasy.config)
        @config = config
      end

      # Fetch a profile's published strings.
      #
      # Publishing is PROFILE-WIDE: the whole profile is snapshotted into one
      # blob and served from a single endpoint, so there is no sub-profile unit
      # to select. This used to fetch a `manifest.json` and index it by "chunk"
      # — an endpoint the worker never served, so SSR i18n always came back
      # empty and pages rendered raw `{{var}}` templates and key fallbacks.
      # (sdk-ts hit the same bug and moved to this endpoint; see its
      # `fetchLabelsForSSR`.)
      #
      # Returns the `{ "locale" => ..., "strings" => { key => value } }` blob,
      # or nil when it cannot be fetched.
      def fetch(profile: @config.profile)
        cache_key = "#{LABEL_KEY_PREFIX}#{@config.public_key}:#{profile}"
        cache_fetch(cache_key, @config.label_file_cache_ttl) do
          url = "#{@config.cdn_base_url}/sdk/i18n/strings?profile=#{URI.encode_www_form_component(profile)}"
          http_get_json(url, { "X-SDK-Key" => @config.public_key.to_s })
        end
      rescue => e
        ::Rails.logger.warn("[Shipeasy::I18n] Failed to fetch labels: #{e.message}") if defined?(::Rails)
        nil
      end

      private

      def cache_fetch(key, ttl, &block)
        if defined?(::Rails) && ::Rails.respond_to?(:cache) && ::Rails.cache
          ::Rails.cache.fetch(key, expires_in: ttl.seconds, &block)
        else
          self.class.memory_fetch(key, ttl, &block)
        end
      end

      MEMORY_CACHE = {}
      MEMORY_LOCK  = Mutex.new

      # Without Rails.cache (plain Ruby, Sinatra, scripts) `Shipeasy::I18n.t`
      # would otherwise refetch the profile on every call. Keep each profile
      # in process for the same TTL. A failed fetch raises past this and is
      # not cached, so the next call retries.
      def self.memory_fetch(key, ttl)
        now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        hit = MEMORY_LOCK.synchronize { MEMORY_CACHE[key] }
        return hit[1] if hit && hit[0] > now

        value = yield
        MEMORY_LOCK.synchronize { MEMORY_CACHE[key] = [now + ttl.to_f, value] }
        value
      end

      def self.clear_memory_cache!
        MEMORY_LOCK.synchronize { MEMORY_CACHE.clear }
      end

      def http_get_json(url, headers = {})
        uri  = URI.parse(url)
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl      = (uri.scheme == "https")
        http.open_timeout = @config.http_timeout
        http.read_timeout = @config.http_timeout
        res  = http.get(uri.request_uri, { "Accept" => "application/json" }.merge(headers))
        raise "HTTP #{res.code} fetching #{url}" unless res.is_a?(Net::HTTPSuccess)
        JSON.parse(res.body)
      end
    end
  end
end
