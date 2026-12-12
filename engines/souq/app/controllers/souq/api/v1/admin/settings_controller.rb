# frozen_string_literal: true

# SUQ settings outside the taxonomy (Stories duration), behind the same
# `manage_taxonomies` permission as the rest of the admin API.
class Souq::Api::V1::Admin::SettingsController < Souq::Api::V1::Admin::BaseController
  def show
    render json: { settings: Souq::Admin::SaveSettings.present(Souq::Setting.find_by(id: 1)) }
  end

  def update
    result = Souq::Admin::SaveSettings.call(account: current_account, attributes: body)
    render json: { changed: result[:changed], settings: Souq::Admin::SaveSettings.present(result[:setting]) }
  end
end
