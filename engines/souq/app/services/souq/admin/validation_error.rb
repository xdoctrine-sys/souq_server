# frozen_string_literal: true

module Souq
  module Admin
    # `details` maps a field to its problems, like the category services, so
    # the admin API renders every service error with one shape.
    class ValidationError < StandardError
      attr_reader :details

      def initialize(details)
        @details = details
        super('invalid admin operation')
      end
    end
  end
end
