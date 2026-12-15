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
      #
      # A profile with test strings (`Shipeasy.configure_for_testing(strings:)`
      # / `Shipeasy.override_strings`) is answered from them, with no network.
      #
      # A failed fetch (no public_key, a non-2xx answer, a timeout, bad JSON)
      # never raises into the render — callers fall back to their default
      # copy — but it is reported through `see()` with the profile and HTTP
      # status, so a broken key doesn't silently serve English everywhere.
      def fetch(profile: @config.profile)
        profile = profile.to_s
        overridden = self.class.overrides_for(profile)
        return overridden if overridden

        cache_key = "#{LABEL_KEY_PREFIX}#{@config.public_key}:#{profile}"
        cache_fetch(cache_key, @config.label_file_cache_ttl) do
          if @config.public_key.to_s.empty?
            raise FetchError.new("no public_key configured", profile: profile)
          end

          url = "#{@config.cdn_base_url}/sdk/i18n/strings?profile=#{URI.encode_www_form_component(profile)}"
          http_get_json(url, profile, { "X-SDK-Key" => @config.public_key.to_s })
        end
      rescue => e
        report_failure(e, profile)
        nil
      end

      # Raised (and rescued) inside #fetch; what see() receives.
      class FetchError < StandardError
        attr_reader :profile, :status

        def initialize(message, profile:, status: nil)
          @profile = profile
          @status = status
          super("i18n strings for #{profile.inspect}: #{message}")
        end
      end

      # ---- test strings -------------------------------------------------------

      OVERRIDES = {}
      OVERRIDES_LOCK = Mutex.new

      # Serve `strings` ({ key => value }) for `profile` instead of the CDN.
      # Merges into what the profile already has. Backs
      # `Shipeasy.override_strings` and `configure_for_testing(strings:)`.
      def self.override_strings(profile, strings)
        OVERRIDES_LOCK.synchronize do
          (OVERRIDES[profile.to_s] ||= {}).merge!(strings.to_h.transform_keys(&:to_s))
        end
        nil
      end

      def self.clear_overrides
        OVERRIDES_LOCK.synchronize { OVERRIDES.clear }
        nil
      end

      # The label blob for an overridden profile, or nil.
      def self.overrides_for(profile)
        strings = OVERRIDES_LOCK.synchronize { OVERRIDES[profile.to_s]&.dup }
        return nil unless strings

        locale = Shipeasy::I18n::Formatter.locale_from_profile(profile) || "en"
        { "locale" => locale, "strings" => strings }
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

      def report_failure(err, profile)
        status = err.respond_to?(:status) ? err.status : nil
        msg = "[Shipeasy::I18n] Failed to fetch labels: #{err.message}"
        if defined?(::Rails) && ::Rails.respond_to?(:logger) && ::Rails.logger
          ::Rails.logger.warn(msg)
        else
          Shipeasy::Logging.warn(msg)
        end
        # The report rides the errors module; an i18n-only app gets the log line
        # above and no "add the errors module" warning for the SDK's own report.
        return nil unless Shipeasy.module_enabled?(:errors)

        extras = { profile: profile, error: err.class.name }
        extras[:http_status] = status if status
        Shipeasy::SDK.see(err).causes_the("i18n strings").to("render the fallback copy", extras)
      rescue StandardError
        nil # reporting must never break a render
      end

      def http_get_json(url, profile, headers = {})
        uri  = URI.parse(url)
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl      = (uri.scheme == "https")
        http.open_timeout = @config.http_timeout
        http.read_timeout = @config.http_timeout
        res  = http.get(uri.request_uri, { "Accept" => "application/json" }.merge(headers))
        unless res.is_a?(Net::HTTPSuccess)
          raise FetchError.new("HTTP #{res.code} from #{url}", profile: profile, status: res.code.to_i)
        end

        JSON.parse(res.body)
      end
    end
  end
end
