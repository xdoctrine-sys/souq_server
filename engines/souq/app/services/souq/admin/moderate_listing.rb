# frozen_string_literal: true

module Souq
  module Admin
    # Hides a listing, or restores a hidden one to `active` (design 5.3, 6.4).
    # Only a moderator does this: the owner can never leave `hidden`
    # (Souq::Listings::ChangeState). A listing is not taxonomy, so the taxonomy
    # version does not move; the audit line records who did it.
    class ModerateListing < Write
      STATES = %w(hidden active).freeze

      def call(account:, listing:, state:)
        state = state.to_s
        result = write(account: account) do
          raise ValidationError, { state: ["must be one of #{STATES.join(', ')}"] } unless STATES.include?(state)

          row = Listing.lock('FOR NO KEY UPDATE').find(listing.is_a?(Listing) ? listing.id : listing)
          raise ConflictError, 'only a hidden listing can be restored' if state == 'active' && !row.state_hidden?
          next { listing: row, changed: false } if row.state == state

          before = row.state
          row.update!(state: state)
          record!(action: 'moderate', target: row, before: { 'state' => before }, after: { 'state' => state }, bump: false)
          { listing: row, changed: true }
        end
        # Refresh the cards already displayed, after the commit, silently.
        DistributionWorker.perform_async(result[:listing].status_id, { 'update' => true, 'skip_notifications' => true }) if result[:changed]
        result
      end
    end
  end
end
