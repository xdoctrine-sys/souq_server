# frozen_string_literal: true

# Admin options of one attribute definition (design section 6.4).
class Souq::Api::V1::Admin::AttributeOptionsController < Souq::Api::V1::Admin::BaseController
  def create
    render_result(Souq::Admin::SaveOption.call(account: current_account, definition: params[:attribute_definition_id], attributes: body), status: 201)
  end

  def update
    render_result(Souq::Admin::SaveOption.call(account: current_account, definition: params[:attribute_definition_id], option: params[:id], attributes: body))
  end

  private

  def render_result(result, status: 200)
    render json: {
      changed: result[:changed],
      taxonomy_version: result[:taxonomy_version] || taxonomy_version,
      option: Souq::Admin::Presenter.option(result[:option].reload),
    }, status: status
  end
end
