# frozen_string_literal: true

# Admin moderation of a listing (design 5.3, 6.4): hide it, or restore a
# hidden one.
class Souq::Api::V1::Admin::ListingsController < Souq::Api::V1::Admin::BaseController
  def update
    result = Souq::Admin::ModerateListing.call(account: current_account, listing: params[:id], state: body['state'])
    render json: { changed: result[:changed], id: result[:listing].id.to_s, state: result[:listing].reload.state }
  end
end
