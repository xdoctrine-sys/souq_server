# frozen_string_literal: true

module Souq
  module Auth
    # The SUQ identity server (Keycloak), used behind the SUQ sign-in and
    # sign-up forms. People never see it: the SUQ backend talks to it on
    # their behalf.
    #
    # Configuration (souq-web):
    #   SOUQ_KEYCLOAK_URL            https://auth.example (no trailing /realms)
    #   SOUQ_KEYCLOAK_REALM          suq (default)
    #   SOUQ_KEYCLOAK_CLIENT_ID      suq-qa
    #   SOUQ_KEYCLOAK_CLIENT_SECRET  the client's secret
    #
    # The client needs "Direct access grants" (password sign-in) and a service
    # account with the realm-management roles manage-users and view-users
    # (account creation), and the optional client scope kc-admin-api (since
    # Keycloak 26.8 the admin API wants its audience in the token).
    class Keycloak
      class Unavailable < StandardError; end

      SCOPE = 'openid profile email phone'
      TIMEOUT = 10

      def self.configured?(environment = ENV)
        %w(SOUQ_KEYCLOAK_URL SOUQ_KEYCLOAK_CLIENT_ID SOUQ_KEYCLOAK_CLIENT_SECRET).all? { |key| environment[key].present? }
      end

      def initialize(environment = ENV)
        raise Unavailable, 'SUQ identity server is not configured' unless self.class.configured?(environment)

        @base_url = environment['SOUQ_KEYCLOAK_URL'].chomp('/')
        @realm = environment.fetch('SOUQ_KEYCLOAK_REALM', 'suq')
        @client_id = environment['SOUQ_KEYCLOAK_CLIENT_ID']
        @client_secret = environment['SOUQ_KEYCLOAK_CLIENT_SECRET']
      end

      # Checks a username or e-mail address and its password. Answers the
      # person's claims (`preferred_username`, `email`, `phone_number`...),
      # or nil when the pair is wrong. Raises Souq::Auth::Error when the
      # account exists but cannot sign in yet (for example an e-mail address
      # still to verify).
      def authenticate(login, password)
        response = post_form(token_url, grant_type: 'password', username: login, password: password, scope: SCOPE)
        return userinfo(response.parse['access_token']) if response.status.success?

        body = parse(response)
        return nil if body['error'] == 'invalid_grant' && !body['error_description'].to_s.include?('not fully set up')
        raise Error.new(:account_not_ready, status: 403) if body['error'] == 'invalid_grant'

        raise Unavailable, "token endpoint answered #{response.status}"
      end

      # Creates an account. Answers its Keycloak id. Raises Souq::Auth::Error
      # with field details when Keycloak refuses the data.
      def create_user(username:, email:, password:, phone_number: nil, locale: nil, email_verified: false)
        attributes = {}
        attributes[:phoneNumber] = [phone_number] if phone_number.present?
        attributes[:locale] = [locale] if locale.present?

        response = admin_http.post(admin_url('users'), json: {
          username: username,
          email: email,
          enabled: true,
          emailVerified: email_verified,
          attributes: attributes,
          credentials: [{ type: 'password', value: password, temporary: false }],
        })

        case response.status.code
        when 201
          response.headers['Location'].to_s.split('/').last
        when 409
          raise Error.new(:validation_failed, details: conflict_details(parse(response)))
        when 400
          raise Error.new(:validation_failed, details: profile_details(parse(response)))
        else
          raise Unavailable, "user creation answered #{response.status}"
        end
      end

      def delete_user(id)
        admin_http.delete(admin_url("users/#{id}"))
      end

      private

      def userinfo(access_token)
        response = http.auth("Bearer #{access_token}").get("#{realm_url}/protocol/openid-connect/userinfo")
        raise Unavailable, "userinfo answered #{response.status}" unless response.status.success?

        response.parse
      end

      def admin_http
        response = post_form(token_url, grant_type: 'client_credentials', scope: 'kc-admin-api')
        raise Unavailable, "service account token answered #{response.status}" unless response.status.success?

        http.auth("Bearer #{response.parse['access_token']}")
      end

      def post_form(url, form)
        http.post(url, form: form.merge(client_id: @client_id, client_secret: @client_secret))
      end

      def http
        HTTP.timeout(TIMEOUT).headers(accept: 'application/json')
      rescue HTTP::Error => e
        raise Unavailable, e.message
      end

      def parse(response)
        JSON.parse(response.body.to_s)
      rescue JSON::ParserError
        {}
      end

      def realm_url
        "#{@base_url}/realms/#{@realm}"
      end

      def token_url
        "#{realm_url}/protocol/openid-connect/token"
      end

      def admin_url(path)
        "#{@base_url}/admin/realms/#{@realm}/#{path}"
      end

      def conflict_details(body)
        message = body['errorMessage'].to_s
        return { email: ['taken'] } if message.include?('email')

        { username: ['taken'] }
      end

      # Keycloak answers either one error or a list of user-profile errors.
      def profile_details(body)
        errors = body['errors'].presence || [body]
        errors.each_with_object({}) do |error, details|
          field = case error['field'].to_s
                  when 'username' then :username
                  when 'email' then :email
                  when 'phoneNumber' then :phone_number
                  else
                    error['errorMessage'].to_s.start_with?('invalidPassword') ? :password : :base
                  end
          (details[field] ||= []) << 'invalid'
        end
      end
    end
  end
end
