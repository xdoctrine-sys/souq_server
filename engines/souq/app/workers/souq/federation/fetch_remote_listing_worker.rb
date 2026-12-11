# frozen_string_literal: true

module Souq
  module Federation
    # Reads a peer's status back from its origin and stores, updates or
    # removes its remote listing (F2, design section 10.2).
    #
    # The Note is fetched with a signed GET on `status.uri` instead of trusting
    # the delivered payload: a relay or a forwarder cannot alter the listing,
    # and Mastodon's ActivityPub parser is not modified.
    class FetchRemoteListingWorker
      include Sidekiq::Worker
      include JsonLdHelper
      include Redisable
      include Lockable

      NOTE_TYPES = %w(Note Question Article).freeze

      sidekiq_options queue: 'pull', retry: 5, lock: :until_executing, lock_ttl: 1.hour.to_i

      def perform(status_id)
        status = ::Status.find_by(id: status_id)
        return if status.nil? || status.local? || status.reblog?

        peer = Souq::Peer.for_domain(status.account.domain)
        return if peer.nil?

        with_redis_lock("souq:remote_listing:#{status.id}", autorelease: 5.minutes) do
          sync(status, peer)
        end
      end

      private

      def sync(status, peer)
        listing = Souq::Listing.find_by(status_id: status.id)
        json = fetch_resource(status.uri, raise_on_error: :temporary)

        # Gone at the origin (404, 410) or hidden there by moderation, which
        # answers like an unknown status: the card leaves this server too.
        return hide(listing) if json.nil?
        return unless NOTE_TYPES.include?(json['type'])

        payload = json[Souq::Federation::TERM]
        return remove(listing) if payload.nil?

        attributes = RemoteListing.call(payload, peer: peer)
        listing ||= Souq::Listing.new(status: status, account_id: status.account_id, local: false, peer: peer, published_at: status.created_at)
        listing.assign_attributes(attributes.merge(peer: peer))
        return unless listing.changed?

        listing.save!
        refresh(status)
      rescue RemoteListing::Invalid => e
        Rails.logger.warn("SUQ: ignored the listing of #{status.uri}: #{e.message}")
      end

      def hide(listing)
        return if listing.nil? || listing.state_hidden?

        listing.update!(state: 'hidden')
        refresh(listing.status)
      end

      def remove(listing)
        return if listing.nil?

        listing.destroy!
        refresh(listing.status)
      end

      # Cards already displayed on this server follow the change, silently.
      def refresh(status)
        DistributionWorker.perform_async(status.id, { 'update' => true, 'skip_notifications' => true })
      end
    end
  end
end
