# frozen_string_literal: true

# Admin export and import of the whole taxonomy document (design 6.4, 7.3).
# The import body is the document itself; `dry_run=true` returns the same
# difference report without writing anything.
class Souq::Api::V1::Admin::TaxonomyController < Souq::Api::V1::Admin::BaseController
  def export
    render json: Souq::Taxonomy::Exporter.call
  end

  def import
    raw = JSON.parse(request.raw_post)
    report = Souq::Taxonomy::Importer.call(
      document: Souq::Taxonomy::Document.new(raw), account: current_account,
      dry_run: ActiveModel::Type::Boolean.new.cast(params[:dry_run]) || false
    )
    render json: report.to_h
  rescue JSON::ParserError => e
    render json: { error: 'invalid SOUQ taxonomy document', details: { format: ["is not valid JSON (#{e.message})"] } }, status: 422
  end
end
