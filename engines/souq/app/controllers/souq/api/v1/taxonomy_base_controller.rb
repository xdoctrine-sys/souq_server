# frozen_string_literal: true

# Shared read-only behaviour of the public taxonomy API (design section 6.1).
# Every response carries a public cache header and an ETag built on the
# taxonomy version plus the variant of the request, so a client sending the
# same If-None-Match gets a 304 without rendering the body again.
class Souq::Api::V1::TaxonomyBaseController < Api::BaseController
  around_action :read_in_one_snapshot

  private

  # One public response is assembled from two sources read at different times:
  # the in-memory snapshot (the taxonomy version and the category tree) and
  # fresh SQL reads (markets, market links, locations). A write committed
  # between them used to make the version label, the content and the ETag
  # describe different states. Reading the whole action inside one REPEATABLE
  # READ transaction makes every SELECT — the version read included — observe
  # the same database state, so the response always describes a single state
  # and the ETag matches its content. The version is still read once per
  # render, so the number of queries per node is unchanged; the cost is one
  # read-only transaction per public request.
  def read_in_one_snapshot(&block)
    ApplicationRecord.transaction(isolation: :repeatable_read, &block)
  end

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
