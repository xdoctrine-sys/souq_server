# frozen_string_literal: true

# Public, read-only list of the active markets and their ordered categories
# (design section 6.1).
class Souq::Api::V1::MarketsController < Souq::Api::V1::TaxonomyBaseController
  def index
    return unless public_read(['markets'])

    render json: envelope(reader.markets_view), serializer: Souq::REST::MarketsSerializer
  end
end
