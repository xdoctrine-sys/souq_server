# frozen_string_literal: true

require 'rails_helper'
require_relative '../support/taxonomy'
require_relative '../support/taxonomy_cache'

# T8 acceptance (headless browser): dragging a category under another one
# moves it in the database through the admin API, and the tree shows the new
# place after a reload. The Arabic interface is laid out right to left. The
# browser console must stay free of errors (CSP included), which the shared
# `:js` hook of spec/support/browser_errors.rb enforces after each example.
RSpec.describe 'SOUQ admin category tree', :js, type: :system do
  let(:admin) { Fabricate(:admin_user) }
  let!(:vehicles) { Fabricate(:souq_category, code: 'vehicles', name_en: 'Vehicles', name_ar: 'مركبات', position: 0) }
  let!(:cars) { Fabricate(:souq_category, code: 'cars', name_en: 'Cars', name_ar: 'سيارات', parent: vehicles, position: 0) }
  let!(:boats) { Fabricate(:souq_category, code: 'boats', name_en: 'Boats', name_ar: 'قوارب', position: 1) }

  def node(code)
    first("li.souq-node[data-code='#{code}']")
  end

  def screenshot(name)
    directory = Rails.root.join('tmp', 'souq-admin-screenshots')
    FileUtils.mkdir_p(directory)
    page.save_screenshot(directory.join("#{name}.png").to_s) # rubocop:disable Lint/Debugger
  end

  it 'moves a category under another by drag and drop' do
    sign_in admin
    visit '/admin/souq/categories'

    expect(page).to have_css("li.souq-node[data-code='boats']")
    screenshot('categories-en')

    # Drop `boats` on the (empty) child list of `cars`.
    source = node('boats').find('.souq-handle')
    target = node('cars').find('ul.souq-tree', visible: :all)
    source.drag_to(target)

    expect(page).to have_css('.souq-admin-notice--success')
    expect(boats.reload).to have_attributes(parent_id: cars.id, depth: 2)

    visit '/admin/souq/categories'
    expect(page).to have_css("li.souq-node[data-code='cars'] li.souq-node[data-code='boats']")
  end

  it 'reloads the tree and warns when the version is stale' do
    # The 409 itself is the expected answer; Chromium logs every non-2xx fetch.
    ignore_js_error(/status of 409 \(Conflict\)/)
    sign_in admin
    visit '/admin/souq/categories'
    expect(page).to have_css("li.souq-node[data-code='boats']")

    # Another admin edits `boats` meanwhile, so the page holds a stale version.
    Souq::Categories::Update.call(account: Fabricate(:admin_user).account, category: boats.id, name_en: 'Ships')

    node('boats').find('.souq-label').click
    fill_in 'name_en', with: 'Boats and ships'
    click_on 'Save'

    expect(page).to have_css('.souq-admin-notice--warning')
    expect(page).to have_css("li.souq-node[data-code='boats']", text: 'Ships')
    expect(boats.reload.name_en).to eq('Ships')
  end

  it 'shows the Arabic interface right to left' do
    admin.update!(locale: 'ar')
    sign_in admin
    visit '/admin/souq/categories'

    expect(page).to have_css("#souq-admin[dir='rtl'] li.souq-node[data-code='cars']", text: 'سيارات')
    node('cars').find('.souq-label').click
    expect(page).to have_field('name_ar', with: 'سيارات')
    expect(find_field('name_ar')['dir']).to eq('rtl')
    screenshot('categories-ar')
  end
end
