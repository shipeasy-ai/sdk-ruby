# The bug_reports module — `require "shipeasy/bug_reports"`: public bug and
# feature-request intake onto the project's ops queue, with a CLIENT key.
#
#   require "shipeasy/core"
#   require "shipeasy/bug_reports"
#   Shipeasy.configure do |c|
#     c.public_key = ENV["SHIPEASY_CLIENT_KEY"]   # sdk_client_… with tickets:public_create
#     c.modules    = [Shipeasy::BugReports]
#   end
#
#   Shipeasy::BugReports.create_bug(title: "Checkout 500s on Safari", priority: "high")
#   Shipeasy::BugReports.create_feature_request(title: "Dark mode")
#
# A thin door to the existing intake in the optional Admin API client
# (Shipeasy::Admin, lib/shipeasy/admin.rb) — no second implementation. That
# client needs the `faraday` gem, which is NOT a dependency of shipeasy-sdk:
# add `gem "faraday"` to your Gemfile. Loading this file does not load it; the
# first intake call does.
require_relative "core"

module Shipeasy
  module BugReports
    def self.module_name
      :bug_reports
    end

    class << self
      # File a bug (fields of Shipeasy::Admin::Generated::CreatePublicBugRequest:
      # title, steps_to_reproduce, actual_result, priority, tags, user, …).
      # Returns the CreatePublicTicketResponse, or nil (with one warning) when
      # bug_reports is not in c.modules.
      def create_bug(client_key: nil, **fields)
        return nil unless enabled?("create_bug")

        intake(client_key).ops.create_public_bug(
          Shipeasy::Admin::Generated::CreatePublicBugRequest.new(**fields),
        )
      end

      # File a feature request (fields of CreatePublicFeatureRequestRequest:
      # title, use_case, …). Same return / gating as create_bug.
      def create_feature_request(client_key: nil, **fields)
        return nil unless enabled?("create_feature_request")

        intake(client_key).ops.create_public_feature_request(
          Shipeasy::Admin::Generated::CreatePublicFeatureRequestRequest.new(**fields),
        )
      end

      # The underlying Shipeasy::Admin::Client, carrying only the client key —
      # for the raw intake calls (`.ops.create_public_bug(...)`). +client_key+
      # defaults to `c.public_key`.
      def intake(client_key = nil)
        load_admin!
        Shipeasy::Admin::Client.new(
          api_key: nil,
          client_key: client_key || Shipeasy.config.public_key,
        )
      end

      private

      def enabled?(fn_name)
        return true if Shipeasy.module_enabled?(:bug_reports)

        Shipeasy::Modules.warn_missing(:bug_reports, "Shipeasy::BugReports.#{fn_name}")
        false
      end

      def load_admin!
        return if defined?(Shipeasy::Admin::Client)

        begin
          require "faraday"
        rescue LoadError
          raise LoadError, "Shipeasy::BugReports needs the `faraday` gem, which shipeasy-sdk does not " \
                           "install — add `gem \"faraday\"` to your Gemfile"
        end
        require_relative "admin"
      end
    end
  end
end

Shipeasy::Modules.register(:bug_reports, Shipeasy::BugReports)
