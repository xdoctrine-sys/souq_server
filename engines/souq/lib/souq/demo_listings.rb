# frozen_string_literal: true

require 'yaml'

module Souq
  # Demo listings to see how SUQ looks with content (rake souq:demo:*).
  #
  # Everything it creates can be found again, and only that:
  # - each status is posted through the APPLICATION_NAME OAuth application;
  # - each demo seller has an e-mail address on DEMO_EMAIL_DOMAIN.
  # `purge!` deletes the demo sellers with their content, then every other
  # status posted through the application (the ones on the OWNER account).
  module DemoListings
    APPLICATION_NAME = 'SUQ demo data'
    DEMO_EMAIL_DOMAIN = 'demo.suq.invalid'
    ROOT = Souq::Engine.root.join('db', 'demo')

    Result = Struct.new(:created, :skipped, :lines, keyword_init: true)

    module_function

    def data
      YAML.safe_load_file(ROOT.join('listings.yml'))
    end

    def application
      Doorkeeper::Application.find_by(name: APPLICATION_NAME)
    end

    def demo_accounts
      Account.local.joins(:user).where('users.email LIKE ?', "%@#{DEMO_EMAIL_DOMAIN}")
    end

    def demo_statuses
      app = application
      app ? Status.where(application_id: app.id) : Status.none
    end

    # Creates the sellers and the listings. Listings already present (same
    # seller, same title, posted by the demo application) are skipped, so the
    # task can be run again after a partial failure.
    def create!(owner:, dry_run: false, log: ->(_line) {})
      document = data
      result = Result.new(created: 0, skipped: 0, lines: [])
      app = dry_run ? application : find_or_create_application!
      sellers = document.fetch('sellers').to_h { |key, spec| [key, dry_run ? Account.find_local(spec['username']) : find_or_create_seller!(spec)] }
      sellers['owner'] = owner

      document.fetch('listings').each do |spec|
        account = sellers.fetch(spec['seller']) { raise ArgumentError, "unknown seller #{spec['seller']}" }
        if account.nil? && spec['seller'] == 'owner'
          log.call("skip (no OWNER) #{spec['title']}")
          result.skipped += 1
          next
        end

        if account && app && Souq::Listing.joins(:status).exists?(account_id: account.id, title: spec['title'], statuses: { application_id: app.id })
          log.call("exists  #{spec['title']}")
          result.skipped += 1
          next
        end

        if dry_run
          Souq::Listings::Input.new(listing_params(spec)).validate!
          log.call("valid   #{spec['category']} — #{spec['title']}")
        else
          create_listing!(account, spec, app)
          log.call("created #{spec['category']} — #{spec['title']}")
        end
        result.created += 1
      rescue Souq::Listings::ValidationError => e
        raise ArgumentError, "#{spec['title']}: #{e.message}"
      end

      result
    end

    def purge!(dry_run: false, log: ->(_line) {})
      accounts = demo_accounts.to_a
      statuses = demo_statuses.where.not(account_id: accounts.map(&:id)).to_a
      log.call("#{accounts.size} demo seller(s): #{accounts.map(&:username).join(', ')}")
      log.call("#{statuses.size} demo status(es) on other accounts")
      return if dry_run

      accounts.each { |account| DeleteAccountService.new.call(account, reserve_email: false, reserve_username: false) }
      statuses.each { |status| RemoveStatusService.new.call(status) }
      application&.destroy!
    end

    def find_or_create_application!
      Doorkeeper::Application.find_or_create_by!(name: APPLICATION_NAME) do |app|
        app.redirect_uri = Doorkeeper.configuration.native_redirect_uri
        app.scopes = 'read write'
      end
    end

    def find_or_create_seller!(spec)
      account = Account.find_local(spec['username'])
      if account
        raise ArgumentError, "@#{spec['username']} exists and is not a demo account" unless account.user&.email&.end_with?("@#{DEMO_EMAIL_DOMAIN}")

        return account
      end

      user = User.new(
        email: "#{spec['username']}@#{DEMO_EMAIL_DOMAIN}",
        password: SecureRandom.hex(32),
        agreement: true,
        confirmed_at: Time.now.utc,
        approved: true,
        bypass_registration_checks: true,
        account_attributes: { username: spec['username'], display_name: spec['display_name'], note: spec['note'] }
      )
      # demo.suq.invalid has no MX record on purpose: production checks the
      # e-mail domain (EmailMxValidator), so skip that check for this user only.
      user.define_singleton_method(:validate_email_dns?) { false }
      user.save!
      account = user.account
      if spec['avatar']
        File.open(ROOT.join('photos', spec['avatar'])) do |file|
          account.avatar = file
          account.save!
        end
      end
      account
    end

    def create_listing!(account, spec, app)
      media_ids = Array(spec['photos']).map do |name|
        File.open(ROOT.join('photos', name)) do |file|
          MediaAttachment.create!(account: account, file: file, description: spec['title']).id
        end
      end

      status = Souq::Listings::Create.call(
        account,
        status: { text: spec['text'], visibility: 'public', language: spec['language'], media_ids: media_ids },
        listing: listing_params(spec),
        application: app
      )
      listing = Souq::Listing.find_by!(status_id: status.id)

      Souq::Listings::ChangeState.call(listing, spec['state']) if spec['state']
      listing.update_columns(expires_at: Time.current + spec['expires_in_days'].to_i.days) if spec.key?('expires_in_days')
      listing
    end

    def listing_params(spec)
      {
        category: spec['category'],
        title: spec['title'],
        price_mode: spec['price_mode'],
        price: spec['price'],
        price_period: spec['price_period'],
        location: spec['location'],
        attributes: (spec['attributes'] || {}).map { |code, value| { 'code' => code, 'value' => value } },
      }.compact
    end
  end
end
