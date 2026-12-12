# frozen_string_literal: true

module Souq
  module Stories
    # Publishes a story: a public status with exactly one vertical video of at
    # most a minute, plus its Souq::Story row.
    #
    # Same pattern as Souq::Listings::Create: the request is checked before
    # touching the database, then PostStatusService runs with a draft in
    # Souq::Current and the `Status.after_create` callback declared in
    # Souq::StatusExtension inserts the row inside the status transaction, so
    # a rejected story never leaves a bare status behind.
    class Create
      def self.attach!(status)
        Souq::Story.create!(status: status, account_id: status.account_id)
      end

      def self.call(account, status:, application: nil, idempotency: nil)
        new(account, status: status, application: application, idempotency: idempotency).call
      end

      def initialize(account, status:, application: nil, idempotency: nil)
        @account = account
        @params = (status || {}).to_h.symbolize_keys
        @application = application
        @idempotency = idempotency
      end

      def call
        validate!
        Souq::Current.story_draft = true

        PostStatusService.new.call(@account, post_options)
      ensure
        Souq::Current.story_draft = nil
      end

      private

      def validate!
        details = {}
        details['status.scheduled_at'] = ['is not supported for stories'] if @params[:scheduled_at].present?
        details['status.poll'] = ['is not supported for stories'] if @params[:poll].present?
        details['status.visibility'] = ['must be public'] if @params[:visibility].present? && @params[:visibility].to_s != 'public'

        problem = media_problem
        details['status.media_ids'] = [problem] if problem

        raise ValidationError, details unless details.empty?
      end

      # Checked here rather than left to PostStatusService so the client gets
      # one precise message per rule.
      def media_problem
        ids = Array(@params[:media_ids]).compact_blank
        return 'must contain exactly one video' unless ids.size == 1

        media = @account.media_attachments.where(status_id: nil).find_by(id: ids.first.to_i)
        return 'must be one of your unattached uploads' if media.nil?
        return 'must be a video' unless Souq::Story::VIDEO_TYPES.include?(media.type)
        return 'is still processing' if media.not_processed?

        original = (media.file.meta || {}).with_indifferent_access[:original] || {}
        width = original[:width].to_i
        height = original[:height].to_i
        duration = original[:duration].to_f
        return 'must be a vertical video' unless width.positive? && height > width
        return "must last at most #{Souq::Story::MAX_DURATION_SECONDS} seconds" if duration > Souq::Story::MAX_DURATION_SECONDS

        nil
      end

      def post_options
        {
          text: @params[:text],
          visibility: 'public',
          language: @params[:language],
          sensitive: @params[:sensitive],
          spoiler_text: @params[:spoiler_text],
          media_ids: @params[:media_ids],
          application: @application,
          idempotency: @idempotency,
          with_rate_limit: true,
        }
      end
    end
  end
end
