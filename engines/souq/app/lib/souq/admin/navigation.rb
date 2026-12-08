# frozen_string_literal: true

module Souq
  module Admin
    # Label of the SOUQ entry in the upstream admin menu (config/navigation.rb).
    # The string lives in the engine locales, which upstream i18n-tasks does
    # not read, so the lookup stays inside the engine.
    module Navigation
      def self.label
        I18n.t('souq.admin.menu')
      end
    end
  end
end
