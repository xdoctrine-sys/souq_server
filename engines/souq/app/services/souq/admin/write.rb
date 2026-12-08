# frozen_string_literal: true

module Souq
  module Admin
    # Write discipline shared by the admin services that have no tree logic
    # (markets, attribute definitions and options, listing moderation): one
    # transaction under the taxonomy advisory lock, one audit line per write
    # and, for a taxonomy change, one taxonomy_version increment (design 3.7,
    # 3.8, 6.4). The request snapshot is dropped after the commit so the next
    # read sees the change.
    class Write
      def self.call(...)
        new.call(...)
      end

      private

      def write(account:)
        raise ValidationError, { account: ['must be a persisted account'] } unless account.is_a?(::Account) && account.persisted?

        ApplicationRecord.transaction do |transaction|
          ApplicationRecord.connection.execute("SELECT pg_advisory_xact_lock(hashtext('souq_categories_tree'))")
          @account = account
          @transaction = transaction
          yield
        end
      rescue ActiveRecord::RecordInvalid => e
        raise ValidationError, e.record.errors.to_hash
      rescue ActiveRecord::StatementInvalid => e
        raise ValidationError, { base: ['database constraint rejected the operation'] } if e.cause.is_a?(PG::IntegrityConstraintViolation)

        raise
      end

      # Records one audited taxonomy change and returns the new version.
      def record!(action:, target:, before:, after:, bump: true)
        version = bump ? bump_version : nil
        AuditLog.create!(
          account: @account, action: action, target_type: target.class.name, target_id: target.id,
          recorded_changes: { before: before, after: after }
        )
        @transaction.after_commit { Current.taxonomy_snapshot = nil } if bump
        version
      end

      def bump_version
        raw = ApplicationRecord.connection.select_value(<<~SQL.squish)
          UPDATE souq_settings SET taxonomy_version = taxonomy_version + 1,
            updated_at = CURRENT_TIMESTAMP
          WHERE id = 1 RETURNING taxonomy_version
        SQL
        return Integer(raw) unless raw.nil?

        Setting.create!(id: 1, taxonomy_version: TaxonomyCache::BOOTSTRAP_VERSION + 1).taxonomy_version
      end

      def unknown_keys!(attributes, allowed)
        unknown = attributes.keys.map(&:to_s) - allowed.map(&:to_s)
        raise(ValidationError, unknown.index_with { ['cannot be supplied'] }) if unknown.any?
      end
    end
  end
end
