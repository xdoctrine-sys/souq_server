# frozen_string_literal: true

module Souq
  # Renders one page of a listing search as a list of Mastodon statuses, with
  # `souq_listing` inlined, so Elk can reuse its status list as is. The next
  # page is announced in the `Link` header, like Mastodon timelines, and Elk
  # only has to follow it: the URL repeats the filters with the signed cursor.
  module ListingPage
    extend ActiveSupport::Concern

    included do
      rescue_from Souq::Search::InvalidQuery do |error|
        render json: { error: error.message, details: error.details }, status: 422
      end
    end

    private

    def render_listing_page(page)
      statuses = load_page_statuses(page.status_ids)
      add_listing_page_link(page.next_cursor)

      render json: statuses, each_serializer: ::REST::StatusSerializer, relationships: ::StatusRelationshipsPresenter.new(statuses, current_account&.id)
    end

    def load_page_statuses(status_ids)
      return [] if status_ids.empty?

      by_id = preload_collection(::Status.where(id: status_ids), ::Status).index_by(&:id)
      status_ids.filter_map { |id| by_id[id] }
    end

    def add_listing_page_link(cursor)
      return if cursor.nil?

      query = search_params.except('cursor', 'max_id').merge('cursor' => cursor)
      response.headers['Link'] = ::LinkHeader.new([["#{listing_page_origin}#{request.path}?#{query.to_query}", [%w(rel next)]]]).to_s
    end

    def listing_page_origin
      "#{Rails.configuration.x.use_https ? 'https' : 'http'}://#{Rails.configuration.x.web_domain}"
    end

    # Query string parameters only: the filters are all in the URL, which is
    # what makes a search page shareable and its next link reproducible.
    def search_params
      request.query_parameters.except('account_id').to_h
    end
  end
end
