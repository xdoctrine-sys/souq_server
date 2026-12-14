# frozen_string_literal: true

module Souq
  module Auth
    # What the SUQ sign-in and sign-up forms have in common: the Mastodon
    # account behind a SUQ identity, and the access token the SUQ app keeps.
    module Session
      # Same provider and uid as Mastodon's OpenID Connect sign-in with
      # OIDC_UID_FIELD=preferred_username, so both can meet the same accounts.
      PROVIDER = 'openid_connect'
      APP_NAME = 'SUQ'
      APP_UID = 'souq-web'
      APP_SCOPES = 'read write follow push'
      USERNAME = /\A[a-z0-9_]{3,30}\z/
      PHONE_NUMBER = /\A\+[1-9][0-9]{7,14}\z/

      module_function

      # The OAuth application that owns the tokens of the SUQ forms. People
      # see it as "SUQ" among their authorized apps.
      def application
        Doorkeeper::Application.find_or_create_by!(uid: APP_UID) do |app|
          app.name = APP_NAME
          app.redirect_uri = Doorkeeper.configuration.native_redirect_uri
          app.scopes = APP_SCOPES
          app.website = nil
        end
      end

      def identity_for(username)
        Identity.find_by(provider: PROVIDER, uid: username)
      end

      def link!(user, username)
        Identity.create!(user: user, provider: PROVIDER, uid: username)
      end

      # A Mastodon user for a SUQ identity: external (no Mastodon password),
      # confirmed (the SUQ identity server owns the e-mail address).
      def build_user(username:, email:, locale:, remote_ip:)
        User.new(
          email: email,
          external: true,
          agreement: true,
          bypass_registration_checks: true,
          locale: locale.presence_in(I18n.available_locales.map(&:to_s)),
          sign_up_ip: remote_ip,
          created_by_application: application,
          account_attributes: { username: username }
        )
      end

      def ensure_functional!(user)
        raise Error.new(:account_disabled, status: 403) if user.disabled? || user.account.unavailable? || user.account.memorial?
        raise Error.new(:account_pending, status: 403) unless user.confirmed? && user.approved?
        raise Error.new(:two_factor_unsupported, status: 403) if user.two_factor_enabled? || user.missing_2fa?
      end

      def token_for(user)
        user.update_sign_in!(new_sign_in: true)
        Doorkeeper::AccessToken.create!(
          application: application,
          resource_owner_id: user.id,
          scopes: APP_SCOPES,
          expires_in: Doorkeeper.configuration.access_token_expires_in,
          use_refresh_token: Doorkeeper.configuration.refresh_token_enabled?
        )
      end
    end
  end
end
