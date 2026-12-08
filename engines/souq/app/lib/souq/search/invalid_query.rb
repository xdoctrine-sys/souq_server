# frozen_string_literal: true

module Souq
  module Search
    # A search request that cannot be answered as asked: an unknown category,
    # a filter outside the effective schema, a tampered cursor... The search
    # never drops a filter silently (design section 6.3), so every problem is
    # reported, keyed by the request parameter, and rendered as a 422.
    class InvalidQuery < StandardError
      attr_reader :details

      def initialize(details)
        @details = details
        super('invalid listing search')
      end
    end
  end
end
