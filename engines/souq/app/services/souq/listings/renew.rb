# frozen_string_literal: true

module Souq
  module Listings
    # Puts a listing back on sale for a full period (design question Q5): the
    # owner renews a listing that ran out, or one that is about to. A `reserved`
    # listing keeps its state, an expired one is `active` again.
    #
    # `sold` and `hidden` are refused: a sold listing is put back on sale with
    # the state endpoint first, and only a moderator restores a hidden one.
    # `published_at` does not move, so renewing never pushes a listing back to
    # the top of the search.
    #
    # Like a state change, the refresh is broadcast as a status edit and takes
    # one unit of the `statuses` rate-limit quota, rolled back if the write
    # fails.
    class Renew
      REFUSED_STATES = %w(sold hidden).freeze

      def self.call(listing)
        new(listing).call
      end

      def initialize(listing)
        @listing = listing
      end

      def call
        raise ValidationError, { 'listing.state' => ['cannot be renewed'] } if REFUSED_STATES.include?(@listing.state)

        rate_limiter.record!

        begin
          @listing.with_lock do
            raise ValidationError, { 'listing.state' => ['cannot be renewed'] } if REFUSED_STATES.include?(@listing.state)

            @listing.state = 'active' if @listing.state_expired?
            @listing.expires_at = Time.current + Souq.configuration.listing_ttl_days.days
            @listing.save!
          end

          DistributionWorker.perform_async(@listing.status_id, { 'update' => true, 'skip_notifications' => true })
        rescue
          rate_limiter.rollback!
          raise
        end

        @listing.reload
      end

      private

      def rate_limiter
        @rate_limiter ||= RateLimiter.new(@listing.account, family: :statuses)
      end
    end
  end
end
