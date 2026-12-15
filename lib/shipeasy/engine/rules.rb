require_relative "../engine"
require_relative "../sdk/eval"
require_relative "../sdk/override_cookie"

module Shipeasy
  class Engine
    # INTERNAL shared piece under flags AND experiments: the /sdk/flags blob
    # (gates, configs, kill switches — experiments need it for targeting and
    # holdout gates), the gate evaluator (sdk/eval.rb), the signed DevTools
    # request overrides, change listeners, and the SSR bootstrap tag both
    # modules feed. It has no public API of its own: `require "shipeasy/flags"`
    # or `require "shipeasy/experiments"` pulls it in, never the other module.
    #
    # The flags blob is fetched when either flags or experiments is configured.
    module Rules
      # Verify a Cookie header (or bare se_ov value) against the project verify
      # key the platform served in /sdk/flags (`overrideKey` / `overrideKeyId`).
      # Returns the verified override map or nil — nil when no key was served
      # (fail closed), no cookie, or any verification failure. Called once per
      # request at scope entry, never per read.
      #
      # +overrides_header+ is the optional `X-Shipeasy-Overrides` request header
      # (cookie-header syntax) for APIs the cookie does not reach; per cookie name
      # the Cookie header wins and the custom header fills in when it is absent.
      def verify_request_overrides(cookie_header, overrides_header = nil)
        signed = nil
        raw = Shipeasy::SDK::OverrideCookie.extract(cookie_header) ||
              Shipeasy::SDK::OverrideCookie.extract(overrides_header)
        if raw
          blob = @mutex.synchronize { @flags_blob }
          if blob.is_a?(Hash)
            signed = Shipeasy::SDK::OverrideCookie.verify(raw, blob["overrideKey"], blob["overrideKeyId"])
          end
        end

        dev = nil
        if dev_overrides_active?
          dev_name = Shipeasy::SDK::OverrideCookie::DEV_COOKIE_NAME
          dev_raw = Shipeasy::SDK::OverrideCookie.extract(cookie_header, dev_name) ||
                    Shipeasy::SDK::OverrideCookie.extract(overrides_header, dev_name)
          dev = Shipeasy::SDK::OverrideCookie.decode_dev(dev_raw) if dev_raw
        end

        Shipeasy::SDK::OverrideCookie.merge(dev, signed)
      rescue StandardError
        nil
      end

      # Register a listener fired after a background poll fetches NEW flag/config
      # data (HTTP 200, not 304). Accepts either a block or any callable (an
      # object responding to #call). Returns an unsubscribe proc — call it to
      # remove the listener. Never fires in test/offline mode (no poll thread).
      def on_change(callable = nil, &block)
        listener = callable || block
        raise ArgumentError, "on_change requires a block or callable" unless listener.respond_to?(:call)
        @mutex.synchronize { @change_listeners << listener }
        proc { @mutex.synchronize { @change_listeners.delete(listener) } }
      end

      # Batch-evaluate every loaded gate, config and experiment for +user+ into
      # a bootstrap payload (+{ "flags" => ..., "configs" => ..., "experiments"
      # => ..., "killswitches" => ... }+) keyed to match the browser SDK's
      # window.__SE_BOOTSTRAP shape. Local overrides win. Killswitches are folded
      # into per-gate evaluation, so the standalone +killswitches+ map is empty
      # for this SDK. No telemetry (a batch evaluate is not a per-flag exposure).
      # Each configured module fills its own part (flags: flags + configs;
      # experiments: experiments + universes).
      def evaluate(user)
        u = with_anon_id(user)
        flags, configs = evaluate_flags(u)
        experiments, universes = evaluate_experiments(u)
        { "flags" => flags, "configs" => configs, "experiments" => experiments,
          "killswitches" => {}, "universes" => universes }
      end

      # Return the cross-platform SSR bootstrap <script> tag for a request:
      # /sdk/runtime.js reads its data-* attributes, installs window.shipeasy,
      # republishes window.__SE_BOOTSTRAP for the npm client SDK and writes the
      # anon cookie. No key is embedded.
      #
      # Every argument is OPTIONAL and falls back to `Shipeasy.configure`:
      # `user` to an anonymous request, `i18n_profile:` to `config.profile`,
      # `base_url:` to `config.cdn_base_url` — so `bootstrap_script_tag` alone
      # is a valid call for a logged-out page.
      def bootstrap_script_tag(user = nil, anon_id: nil, i18n_profile: nil, base_url: nil)
        user ||= {}
        payload = evaluate(user)
        base = cdn_base(base_url || Shipeasy.config.cdn_base_url)
        attrs = [
          "data-se-bootstrap",
          "data-se-boot",
          attr("data-flags", JSON.generate(payload["flags"])),
          attr("data-configs", JSON.generate(payload["configs"])),
          attr("data-experiments", JSON.generate(payload["experiments"])),
          attr("data-killswitches", JSON.generate(payload["killswitches"])),
          attr("data-i18n-profile", resolved_profile(i18n_profile)),
          attr("data-api-url", base),
        ]
        attrs << attr("data-anon-id", anon_id) if anon_id && !anon_id.empty?
        data_user = identity_attrs(user)
        attrs << attr("data-user", data_user) if data_user
        html %(<script src="#{CGI.escapeHTML("#{base}/sdk/runtime.js")}" #{attrs.join(' ')}></script>)
      end

      private

      def setup_module_state
        super
        @flags_blob = nil
        @flags_etag = nil
        # Change listeners — fired after a background poll returns NEW data
        # (HTTP 200, not 304). Never fired in test/offline mode. Guarded by
        # @mutex; see on_change / notify_change.
        @change_listeners = []
      end

      # The flags blob is needed by flags AND by experiments (targeting gates).
      def fetch_tasks
        tasks = super
        tasks = [:fetch_flags] + tasks if module_enabled?(:flags) || module_enabled?(:experiments)
        tasks
      end

      def load_blobs(flags, experiments)
        super
        @mutex.synchronize { @flags_blob = flags }
      end

      # The verified request-scoped override map (see verify_request_overrides),
      # or nil outside a request scope.
      def request_overrides_map
        Shipeasy::SDK::RequestOverrides.current
      end

      # One signed override value for +kind+ ("gates" | "configs" | "exps") and
      # +key+, or nil when none applies.
      def request_override(kind, key)
        ov = request_overrides_map
        return nil unless ov

        sub = ov[kind]
        sub.is_a?(Hash) ? sub[key] : nil
      end

      # Fire each change listener, snapshotting the array under the mutex so a
      # listener that unsubscribes mid-callback doesn't mutate the list we're
      # iterating. Listener errors are isolated (warn, never propagate).
      def notify_change
        listeners = @mutex.synchronize { @change_listeners.dup }
        listeners.each do |listener|
          begin
            listener.call
          rescue => e
            Shipeasy::Logging.warn "[shipeasy] on_change listener raised: #{e.message}"
          end
        end
      end

      def fetch_flags
        headers = { "X-SDK-Key" => @api_key }
        headers["If-None-Match"] = @flags_etag if @flags_etag
        res = http_get("/sdk/flags", headers)
        interval = (res["X-Poll-Interval"] || "30").to_i
        return interval if res.code == "304"
        raise "GET /sdk/flags returned #{res.code}" unless res.is_a?(Net::HTTPSuccess)
        etag = res["ETag"]
        blob = JSON.parse(res.body)
        @mutex.synchronize do
          @flags_etag = etag if etag
          @flags_blob = blob
        end
        # New data arrived (200, not the 304 returned above) — notify listeners.
        notify_change
        interval
      end
    end
    include Rules
  end
end
