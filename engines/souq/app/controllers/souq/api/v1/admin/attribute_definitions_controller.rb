# frozen_string_literal: true

# Admin attribute catalog: definitions and their options (design section 6.4).
class Souq::Api::V1::Admin::AttributeDefinitionsController < Souq::Api::V1::Admin::BaseController
  def index
    rows = Souq::AttributeDefinition.includes(:depends_on, options: :parent_option).order(:position, :code)
    render json: { taxonomy_version: taxonomy_version, attribute_definitions: rows.map { |row| Souq::Admin::Presenter.definition(row) } }
  end

  def create
    render_result(Souq::Admin::SaveDefinition.call(account: current_account, attributes: body), status: 201)
  end

  def update
    render_result(Souq::Admin::SaveDefinition.call(account: current_account, definition: params[:id], attributes: body))
  end

  private

  def render_result(result, status: 200)
    render json: {
      changed: result[:changed],
      taxonomy_version: result[:taxonomy_version] || taxonomy_version,
      attribute_definition: Souq::Admin::Presenter.definition(result[:definition].reload),
    }, status: status
  end
end
