# frozen_string_literal: true

require 'rails_helper'
require_relative '../support/taxonomy'

# T8: the admin pages are shells inside Mastodon's admin layout, behind the
# same `manage_taxonomies` permission as the admin API. The layout needs the
# compiled front-end assets, so these examples are tagged `:js` and run in the
# `souq-admin-ui` CI job, which builds them, instead of the `souq` job.
RSpec.describe 'SOUQ admin pages', :js, type: :request do
  it 'renders every page for an admin, with the strings of the locale' do
    sign_in Fabricate(:admin_user)

    %w(categories attributes markets settings).each do |page|
      get "/admin/souq/#{page}"

      expect(response).to have_http_status(200)
      expect(response.body).to include('id="souq-admin"', "data-page=\"#{page}\"", '/admin/souq/assets/admin.js')
    end

    # The menu line (Q9, approved by ben) shows to taxonomy managers.
    expect(Nokogiri::HTML(response.body).css('nav a[href="/admin/souq/categories"]').text).to include('SUQ')
  end

  it 'lays the page out right to left in Arabic' do
    user = Fabricate(:admin_user)
    user.update!(locale: 'ar')
    sign_in user

    get '/admin/souq/categories'

    expect(response).to have_http_status(200)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css('#souq-admin')['dir']).to eq('rtl')
    expect(page.at_css('h1').text).to include('أقسام سوق')
    expect(JSON.parse(page.at_css('#souq-admin')['data-strings'])['save']).to eq('حفظ')
  end

  it 'refuses a user without manage_taxonomies' do
    sign_in Fabricate(:user)

    get '/admin/souq/categories'

    expect(response).to have_http_status(403)
  end
end
