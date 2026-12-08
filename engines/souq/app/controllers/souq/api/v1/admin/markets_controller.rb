# frozen_string_literal: true

# Admin markets and their curated category lists (design section 6.4).
class Souq::Api::V1::Admin::MarketsController < Souq::Api::V1::Admin::BaseController
  def index
    rows = Souq::Market.includes(market_categories: :category).order(:position, :id)
    render json: { taxonomy_version: taxonomy_version, markets: rows.map { |row| Souq::Admin::Presenter.market(row) } }
  end

  def create
    render_result(Souq::Admin::SaveMarket.call(account: current_account, attributes: body), status: 201)
  end

  def update
    render_result(Souq::Admin::SaveMarket.call(account: current_account, market: params[:id], attributes: body))
  end

  def categories
    render_result(Souq::Admin::SetMarketCategories.call(account: current_account, market: params[:id], categories: body['categories']))
  end

  private

  def render_result(result, status: 200)
    market = Souq::Market.includes(market_categories: :category).find(result[:market].id)
    render json: {
      changed: result[:changed],
      taxonomy_version: result[:taxonomy_version] || taxonomy_version,
      market: Souq::Admin::Presenter.market(market),
    }, status: status
  end
end
