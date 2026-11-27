# frozen_string_literal: true

# Shared read-only behaviour of the public taxonomy API (design section 6.1).
# Every response carries a public cache header and an ETag built on the
# taxonomy version plus the variant of the request, so a client sending the
# same If-None-Match gets a 304 without rendering the body again.
class Souq::Api::V1::TaxonomyBaseController < Api::BaseController
  private

  def reader
    @reader ||= Souq::Taxonomy::Reader.new(Souq::TaxonomyCache.snapshot)
  end

  # Returns true when the body must be rendered, and lets Rails answer 304
  # otherwise. Must be called after the resource is known to exist.
  def public_read(tag)
    snapshot = Souq::TaxonomyCache.snapshot
    expires_in(15.seconds, public: true, stale_while_revalidate: 30.seconds, stale_if_error: 1.day)
    stale?(etag: [snapshot.version, *tag], public: true)
  end

  def envelope(view)
    Souq::REST::Envelope.new(**view)
  end

  def render_category_not_found
    render json: { error: 'Record not found' }, status: 404
  end
end
