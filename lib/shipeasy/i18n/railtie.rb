module Shipeasy
  module I18n
    # Auto-mounts ViewHelpers into ActionView, and puts the published strings in
    # front of Rails' I18n backend, when the gem is loaded inside a Rails app.
    # Skipped silently when ::Rails isn't defined (plain Ruby consumers of the
    # SDK never see the i18n surface).
    class Railtie < ::Rails::Railtie
      initializer "shipeasy.i18n.view_helpers" do
        ActiveSupport.on_load(:action_view) do
          include Shipeasy::I18n::ViewHelpers
        end
      end

      # after_initialize: config/initializers (where Shipeasy.configure lives)
      # have run, and so has Rails' own I18n setup, which would otherwise
      # replace the backend when the app sets `config.i18n.backend`.
      config.after_initialize do
        Railtie.install_backend!
      end

      def self.install_backend!
        config = Shipeasy.config
        return unless config.i18n_backend && !config.public_key.to_s.empty?
        # Only when the i18n module is configured (always, under the barrel).
        return unless Shipeasy.module_enabled?(:i18n)

        require_relative "backend"
        Shipeasy::I18n::Backend.install!
      end
    end
  end
end
