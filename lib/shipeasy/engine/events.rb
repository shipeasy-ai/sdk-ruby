require_relative "../engine"

module Shipeasy
  class Engine
    # The events module's engine method: track() metric events onto the
    # shared /collect transport. Mixed into Shipeasy::Engine by
    # `require "shipeasy/events"`.
    module EventsMethods
      def track(user_id, event_name, props = {})
        safe_run("track('#{event_name}')", nil) do
          next if @offline

          safe_props = strip_private(props)

          payload = JSON.generate({
            events: [{
              type: "metric",
              event_name: event_name,
              user_id: user_id.to_s,
              ts: (Time.now.to_f * 1000).to_i,
              **(safe_props.empty? ? {} : { properties: safe_props }),
            }],
          })

          send_collect(payload, "track")
          nil
        end
      end
    end
    include EventsMethods
  end
end
