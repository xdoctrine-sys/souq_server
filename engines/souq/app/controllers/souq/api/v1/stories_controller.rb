# frozen_string_literal: true

# Stories API (ben, 2026-12-12).
#
# `GET /api/v1/souq/stories` is the Stories feed (Souq::StoryFeed), with the
# pagination of the Mastodon timelines (`max_id`, `since_id`, `min_id`,
# `Link`). `POST /api/v1/souq/stories` publishes a story and answers the full
# Mastodon status, `souq_story` included.
class Souq::Api::V1::StoriesController < Api::BaseController
  before_action -> { authorize_if_got_token! :read, :'read:statuses' }, only: [:index]
  before_action -> { doorkeeper_authorize! :write, :'write:statuses' }, only: [:create]
  before_action :require_user!, only: [:create]
  after_action :insert_pagination_headers, only: [:index], unless: -> { @statuses.blank? }

  override_rate_limit_headers :create, family: :statuses

  rescue_from Souq::Stories::ValidationError do |error|
    render json: { error: error.message, details: error.details }, status: 422
  end

  def index
    cache_if_unauthenticated!
    @statuses = preload_collection(Souq::StoryFeed.new(current_account).get(limit_param(DEFAULT_STATUSES_LIMIT), params[:max_id], params[:since_id], params[:min_id]), Status)

    render json: @statuses, each_serializer: REST::StatusSerializer, relationships: StatusRelationshipsPresenter.new(@statuses, current_user&.account_id)
  end

  def create
    @status = Souq::Stories::Create.call(
      current_user.account,
      status: status_params,
      application: doorkeeper_token&.application,
      idempotency: request.headers['Idempotency-Key']
    )

    render json: @status, serializer: REST::StatusSerializer
  end

  private

  # Same fields as Api::V1::StatusesController#status_params, minus threads
  # and quotes, with the `status` -> `text` rename of the SOUQ services.
  def status_params
    params.permit(:status, :sensitive, :spoiler_text, :visibility, :language, :scheduled_at, media_ids: [], poll: {}).to_h.symbolize_keys.tap do |attributes|
      attributes[:text] = attributes.delete(:status)
    end
  end

  def pagination_collection
    @statuses
  end

  def next_path
    stories_url(max_id: pagination_max_id)
  end

  def prev_path
    stories_url(min_id: pagination_since_id)
  end

  def stories_url(cursor)
    query = params.slice(:limit).permit(:limit).to_h.merge(cursor)
    "#{Rails.configuration.x.use_https ? 'https' : 'http'}://#{Rails.configuration.x.web_domain}#{request.path}?#{query.to_query}"
  end
end
