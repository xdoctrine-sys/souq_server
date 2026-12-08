# frozen_string_literal: true

# Public, read-only location tree (design section 6.1): active regions as
# roots, with their active cities and areas nested underneath. The snapshot
# stores the location labels only, so the tree is read from the database with
# a constant number of queries, never one per node.
class Souq::Api::V1::LocationsController < Souq::Api::V1::TaxonomyBaseController
  def index
    return unless public_read(['locations'])

    render json: envelope(reader.locations_view), serializer: Souq::REST::LocationsSerializer
  end
end
