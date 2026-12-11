# frozen_string_literal: true

module Souq
  # Federation between SUQ country servers (design section 10).
  #
  # F1, output: the ActivityPub `Note` of a status with a local listing carries
  # the listing under the `souqListing` term (the `souq:listing` property of
  # the SUQ namespace). Ordinary Mastodon servers ignore it and keep showing
  # the text and the hashtag. A listing-only change (price, state, moderation)
  # is sent as an `Update` of the status, like a Mastodon edit.
  #
  # F2, input: a status from an active peer is read back from its origin by
  # Souq::Federation::FetchRemoteListingWorker, which stores a remote listing.
  # Mastodon's ActivityPub parser is never touched.
  module Federation
    TERM = 'souqListing'
    PROPERTY = 'souq:listing'
    FETCHED_VISIBILITIES = %w(public unlisted).freeze

    class << self
      def enabled?
        Souq.configuration.federation_enabled
      end

      # The namespace must be identical on every SUQ server (Q7). Until it is
      # configured, the local domain gives a stable https IRI; it does not need
      # to resolve.
      def namespace
        Souq.configuration.federation_namespace || "https://#{Rails.configuration.x.local_domain}/ns/souq#"
      end

      def context_extension
        { 'souq' => namespace, TERM => PROPERTY }
      end

      # The local listing a status sends in its Note, or nil. A remote listing
      # is never sent again: its origin is the only source.
      def outbound_listing(status)
        return unless enabled? && status.local?

        listing = status.souq_listing
        listing if listing&.local?
      end

      # Refreshes the cards of a listing whose fields changed without a status
      # edit (design section 5.4), locally and, for a local status, on the
      # servers that received it (F1). Called after the commit.
      def refresh!(status_id)
        DistributionWorker.perform_async(status_id, { 'update' => true, 'skip_notifications' => true })
        return unless enabled?

        status = ::Status.find_by(id: status_id)
        return unless status&.local? && !status.reblog? && FETCHED_VISIBILITIES.include?(status.visibility)

        # A status that was never edited has no `edited_at`: the Update needs
        # an explicit date, exactly like Mastodon's interaction policy change.
        ::ActivityPub::StatusUpdateDistributionWorker.perform_async(status_id, { 'updated_at' => Time.now.utc.iso8601 })
      end

      # Enqueues the read-back of a remote status published by an active peer
      # (F2). Cheap for every other status: the peer list is cached.
      def enqueue_fetch(status)
        return unless enabled?
        return if status.local? || status.reblog?
        return unless FETCHED_VISIBILITIES.include?(status.visibility)
        return unless Souq::Peer.peer_domain?(status.account&.domain)

        Souq::Federation::FetchRemoteListingWorker.perform_async(status.id)
      end
    end
  end
end
