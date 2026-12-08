# frozen_string_literal: true

module Souq
  module Search
    # Opaque, signed pagination cursor (design section 6.3).
    #
    # The payload is the sort and the key of the last listing of the page:
    # `(published_at, status_id)` for `newest`, `(price_minor, status_id)` for
    # the price sorts. It is signed so a client cannot forge a position, and
    # it is bound to its sort so a cursor cannot be replayed with another one.
    module Cursor
      PURPOSE = 'souq_search_cursor'

      module_function

      def encode(sort, key)
        verifier.generate({ 's' => sort, 'k' => key }.to_json)
      end

      # Returns the key of the cursor, or raises InvalidQuery when the cursor
      # was modified, is malformed or belongs to another sort.
      def decode(token, sort)
        payload = JSON.parse(verifier.verify(token.to_s))
        raise InvalidQuery, { cursor: ['does not match the sort'] } unless payload['s'] == sort

        key = payload['k']
        raise InvalidQuery, { cursor: ['is invalid'] } unless key.is_a?(Array) && key.size == 2 && key[1].is_a?(Integer)

        key
      rescue ActiveSupport::MessageVerifier::InvalidSignature, JSON::ParserError, TypeError
        raise InvalidQuery, { cursor: ['is invalid'] }
      end

      def verifier
        Rails.application.message_verifier(PURPOSE)
      end
    end
  end
end
