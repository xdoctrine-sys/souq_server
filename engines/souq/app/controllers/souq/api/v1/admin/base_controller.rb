# frozen_string_literal: true

# Shared behaviour of the SOUQ admin API (design section 6.4).
#
# Authentication is Mastodon's: an OAuth token with `admin:read` or
# `admin:write`, or the signed-in web session. Authorization is the existing
# `manage_taxonomies` permission through Souq::TaxonomyPolicy. Controllers only
# translate HTTP to the SOUQ services; no tree or rule logic lives here.
class Souq::Api::V1::Admin::BaseController < Api::BaseController
  include Authorization

  wrap_parameters false

  before_action -> { authorize_if_got_token! :'admin:read' }, if: -> { request.get? || request.head? }
  before_action -> { authorize_if_got_token! :'admin:write' }, unless: -> { request.get? || request.head? }
  before_action :require_user!
  before_action :require_taxonomy_manager!

  rescue_from Souq::Categories::ValidationError, Souq::Taxonomy::ValidationError, Souq::Admin::ValidationError,
              Souq::Schema::ValidationError, Souq::Taxonomy::InvalidDocumentError do |error|
    render json: { error: error.message, details: error.details }, status: 422
  end
  rescue_from Souq::Categories::CycleError, Souq::Categories::DepthError do |error|
    render json: { error: error.message }, status: 422
  end
  rescue_from Souq::Schema::RuleError do |error|
    render json: { error: error.message, details: error.details }, status: 422
  end
  rescue_from Souq::Categories::ConflictError, Souq::Admin::ConflictError, ActiveRecord::StaleObjectError do |error|
    render json: { error: error.message }, status: 409
  end
  rescue_from Souq::Categories::NotFoundError, Souq::Schema::NotFoundError do |error|
    render json: { error: error.message }, status: 404
  end

  private

  def require_taxonomy_manager!
    raise Mastodon::NotPermittedError unless Souq::TaxonomyPolicy.new(current_account, :taxonomy).manage?
  end

  # The JSON body as plain Ruby objects (string keys), so services never see
  # ActionController::Parameters and nested config hashes stay intact.
  def body
    @body ||= request.request_parameters.except('controller', 'action', 'format', 'id')
  end

  def taxonomy_version
    Souq::Setting.uncached { Souq::Setting.where(id: 1).pick(:taxonomy_version) } || Souq::TaxonomyCache::BOOTSTRAP_VERSION
  end
end
