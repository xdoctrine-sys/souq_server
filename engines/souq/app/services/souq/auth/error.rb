# frozen_string_literal: true

module Souq
  module Auth
    # A sign-in or sign-up the SUQ form must show to the person.
    #
    # `code` is a stable machine code that the SUQ front translates (it never
    # shows Keycloak's own wording); `details` maps a form field to the codes
    # of its problems, for example `{ username: ['taken'] }`.
    class Error < StandardError
      attr_reader :code, :status, :details

      def initialize(code, status: 422, details: {})
        super(code.to_s)
        @code = code.to_s
        @status = status
        @details = details
      end
    end
  end
end
