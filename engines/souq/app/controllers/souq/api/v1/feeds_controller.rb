# frozen_string_literal: true

# Discussions feed of a category or a market (T16, design section 7.4): the
# public posts tagged with a hashtag of the subtree, without a listing. Local
# posts only unless `local=false`, to keep spam from other servers out. Same
# access rules and pagination (`max_id`, `since_id`, `min_id`, `Link`) as
# `GET /api/v1/timelines/tag/:hashtag`. Off when SOUQ_SOCIAL_FEED_ENABLED=false.
class Souq::Api::V1::FeedsController < Api::BaseController
  PERMITTED_PARAMS = %i(local limit only_media).freeze

  before_action :require_enabled!
  before_action -> { authorize_if_got_token! :read, :'read:statuses' }
  before_action :require_user!, if: :require_auth?
  after_action :insert_pagination_headers, unless: -> { @statuses.blank? }

  def category
    entry = active_category(params[:code])
    return not_found if entry.nil?

    render_feed(hashtags_of(subtree(entry)))
  end

  def market
    market = Souq::Market.find_by(code: params[:code].to_s, active: true)
    return not_found if market.nil?

    entries = market.market_categories.pluck(:category_id).filter_map { |id| snapshot.category_by_id(id) }.select { |entry| entry[:active] }
    render_feed(hashtags_of(entries.flat_map { |entry| subtree(entry) }))
  end

  private

  def require_enabled!
    not_found unless Souq.configuration.social_feed_enabled
  end

  def render_feed(names)
    cache_if_unauthenticated!
    feed = Souq::CategoryFeed.build(names, current_account, local: local?, remote: false, only_media: truthy_param?(:only_media))
    @statuses = feed.nil? ? [] : preload_collection(feed.get(limit_param(DEFAULT_STATUSES_LIMIT), params[:max_id], params[:since_id], params[:min_id]), Status)

    render json: @statuses, each_serializer: REST::StatusSerializer, relationships: StatusRelationshipsPresenter.new(@statuses, current_user&.account_id)
  end

  # Local by default (design section 7.4); `local=false` adds remote posts.
  def local?
    params[:local].nil? || truthy_param?(:local)
  end

  # Same rule as Api::V1::Timelines::TopicController.
  def require_auth?
    local? ? Setting.local_topic_feed_access != 'public' : Setting.local_topic_feed_access != 'public' || Setting.remote_topic_feed_access != 'public'
  end

  def snapshot
    @snapshot ||= Souq::TaxonomyCache.snapshot
  end

  def active_category(code)
    entry = snapshot.category(code.to_s)
    entry if entry && entry[:active]
  end

  def subtree(entry)
    [entry, *snapshot.descendants(entry[:code]).select { |child| child[:active] }]
  end

  def hashtags_of(entries)
    entries.flat_map { |entry| [entry[:hashtag], entry[:hashtag_ar]] }
  end

  def pagination_collection
    @statuses
  end

  def next_path
    feed_url(max_id: pagination_max_id)
  end

  def prev_path
    feed_url(min_id: pagination_since_id)
  end

  def feed_url(cursor)
    query = params.slice(*PERMITTED_PARAMS).permit(*PERMITTED_PARAMS).to_h.merge(cursor)
    "#{Rails.configuration.x.use_https ? 'https' : 'http'}://#{Rails.configuration.x.web_domain}#{request.path}?#{query.to_query}"
  end
end
