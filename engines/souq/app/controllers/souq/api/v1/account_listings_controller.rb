# frozen_string_literal: true

# Listings of one seller (design section 6.2), newest first by default, with
# the same filters and cursor as the search. Same reading rules as
# `GET /api/v1/accounts/:id/statuses`: an unavailable account has no
# listings, and an account that blocks the viewer shows none to them.
class Souq::Api::V1::AccountListingsController < Api::BaseController
  include Souq::ListingPage

  before_action -> { authorize_if_got_token! :read, :'read:statuses' }
  before_action :set_account

  def index
    cache_if_unauthenticated!
    return render(json: []) if hidden_from_viewer?

    render_listing_page(Souq::Search::Listings.call(search_params, viewer: current_account, account: @account))
  end

  private

  def set_account
    @account = Account.find(params[:account_id])
  rescue ActiveRecord::RecordNotFound
    not_found
  end

  def hidden_from_viewer?
    return true if @account.unavailable?
    return false if current_account.nil? || current_account.id == @account.id

    @account.blocking?(current_account) || (current_account.domain.present? && @account.domain_blocking?(current_account.domain))
  end
end
