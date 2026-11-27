# frozen_string_literal: true

# Public, read-only whole-taxonomy call (design section 6.1): markets, the
# active category tree, the location tree and the taxonomy version in one
# response. It is the call the client caches, so it carries an ETag built on
# the taxonomy version and the number of SQL queries does not depend on the
# size of any tree.
class Souq::Api::V1::TaxonomyController < Souq::Api::V1::TaxonomyBaseController
  def show
    return unless public_read(['taxonomy'])

    render json: envelope(reader.taxonomy), serializer: Souq::REST::TaxonomySerializer
  end
end
