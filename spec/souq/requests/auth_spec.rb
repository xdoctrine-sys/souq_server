# frozen_string_literal: true

require 'rails_helper'

# SUQ sign-in and sign-up forms (ben, 2026-12-14): the SUQ app signs people in
# and up with its own forms; the SUQ identity server (Keycloak) stays hidden
# behind this server.
RSpec.describe 'SUQ sign-in and sign-up', type: :request do
  let(:base) { 'https://id.suq.test' }
  let(:realm) { "#{base}/realms/suq" }
  let(:token_url) { "#{realm}/protocol/openid-connect/token" }
  let(:userinfo_url) { "#{realm}/protocol/openid-connect/userinfo" }
  let(:users_url) { "#{base}/admin/realms/suq/users" }
  let(:environment) do
    {
      'SOUQ_KEYCLOAK_URL' => base,
      'SOUQ_KEYCLOAK_CLIENT_ID' => 'suq-qa',
      'SOUQ_KEYCLOAK_CLIENT_SECRET' => 'secret',
    }
  end

  around do |example|
    ClimateControl.modify(environment) { example.run }
  end

  def stub_service_account
    stub_request(:post, token_url).with(body: hash_including('grant_type' => 'client_credentials'))
      .to_return(status: 200, body: { access_token: 'admin-token' }.to_json, headers: { 'Content-Type' => 'application/json' })
  end

  def stub_password_grant(login, password, claims: nil, error: 'invalid_grant', description: 'Invalid user credentials')
    request = stub_request(:post, token_url).with(body: hash_including('grant_type' => 'password', 'username' => login, 'password' => password))
    if claims
      request.to_return(status: 200, body: { access_token: 'user-token' }.to_json, headers: { 'Content-Type' => 'application/json' })
      stub_request(:get, userinfo_url).with(headers: { 'Authorization' => 'Bearer user-token' })
        .to_return(status: 200, body: claims.to_json, headers: { 'Content-Type' => 'application/json' })
    else
      request.to_return(status: 401, body: { error: error, error_description: description }.to_json, headers: { 'Content-Type' => 'application/json' })
    end
  end

  def stub_user_creation(status: 201, body: '')
    stub_service_account
    stub_request(:post, users_url).to_return(status: status, body: body, headers: { 'Location' => "#{users_url}/kc-1", 'Content-Type' => 'application/json' })
  end

  def token_owner
    Doorkeeper::AccessToken.find_by(token: response.parsed_body['access_token'])&.resource_owner_id
  end

  describe 'GET /api/v1/souq/auth' do
    it 'says whether the forms are on' do
      get '/api/v1/souq/auth'

      expect(response).to have_http_status(200)
      expect(response.parsed_body).to eq('enabled' => true, 'sign_up' => true)
    end

    context 'without the identity server settings' do
      let(:environment) { { 'SOUQ_KEYCLOAK_URL' => nil } }

      it 'says they are off, and the forms answer 503' do
        get '/api/v1/souq/auth'
        expect(response.parsed_body).to eq('enabled' => false, 'sign_up' => false)

        post '/api/v1/souq/auth/sign_in', params: { login: 'someone', password: 'password' }
        expect(response).to have_http_status(503)
        expect(response.parsed_body['error']).to eq 'unavailable'
      end
    end
  end

  describe 'POST /api/v1/souq/auth/sign_up' do
    let(:params) { { username: 'Fresh_Seller', email: 'fresh@example.com', password: 'long-password', phone_number: '+974 5555 1234', locale: 'ar' } }

    it 'creates the identity, then a confirmed Mastodon account linked to it, and answers a token' do
      sent = nil
      stub_user_creation.with { |request| sent = JSON.parse(request.body) }

      post '/api/v1/souq/auth/sign_up', params: params

      expect(response).to have_http_status(200)
      user = User.find(token_owner)
      expect(user).to have_attributes(email: 'fresh@example.com', encrypted_password: '', locale: 'ar')
      expect(user).to be_confirmed
      expect(user.account.username).to eq 'fresh_seller'
      expect(Identity.find_by(provider: 'openid_connect', uid: 'fresh_seller').user).to eq user
      expect(response.parsed_body).to include('token_type' => 'Bearer', 'scope' => 'read write follow push')
      expect(Doorkeeper::AccessToken.last.application.name).to eq 'SUQ'
      expect(sent).to include(
        'username' => 'fresh_seller',
        'attributes' => { 'phoneNumber' => ['+97455551234'], 'locale' => ['ar'] },
        'credentials' => [{ 'type' => 'password', 'value' => 'long-password', 'temporary' => false }]
      )
    end

    it 'refuses a taken username before touching the identity server' do
      Fabricate(:account, username: 'fresh_seller')

      post '/api/v1/souq/auth/sign_up', params: params

      expect(response).to have_http_status(422)
      expect(response.parsed_body).to eq('error' => 'validation_failed', 'details' => { 'username' => ['taken'] })
      expect(a_request(:post, users_url)).to_not have_been_made
    end

    it 'checks the fields' do
      post '/api/v1/souq/auth/sign_up', params: { username: 'no', email: '', password: 'short', phone_number: '5555' }

      expect(response).to have_http_status(422)
      expect(response.parsed_body['details']).to include('username' => ['invalid'], 'password' => ['too_short'], 'phone_number' => ['invalid'])
      expect(response.parsed_body['details']['email']).to include('blank')
    end

    it 'reports an e-mail address the identity server already knows' do
      stub_user_creation(status: 409, body: { errorMessage: 'User exists with same email' }.to_json)

      expect { post '/api/v1/souq/auth/sign_up', params: params }.to_not change(User, :count)
      expect(response.parsed_body).to eq('error' => 'validation_failed', 'details' => { 'email' => ['taken'] })
    end

    it 'is closed when registrations are' do
      Setting.registrations_mode = 'none'

      post '/api/v1/souq/auth/sign_up', params: params

      expect(response).to have_http_status(403)
      expect(response.parsed_body['error']).to eq 'registrations_closed'
    end
  end

  describe 'POST /api/v1/souq/auth/sign_in' do
    context 'with an identity made by the sign-up form' do
      let!(:user) do
        Fabricate(:user, email: 'linked@example.com', external: true, password: nil, account_attributes: { username: 'linked' }).tap do |linked|
          Identity.create!(user: linked, provider: 'openid_connect', uid: 'linked')
        end
      end

      it 'signs in with the username or the e-mail address' do
        claims = { preferred_username: 'linked', email: 'linked@example.com' }
        stub_password_grant('linked', 'right-password', claims: claims)
        stub_password_grant('linked@example.com', 'right-password', claims: claims)

        post '/api/v1/souq/auth/sign_in', params: { login: 'linked', password: 'right-password' }
        expect(response).to have_http_status(200)
        expect(token_owner).to eq user.id

        post '/api/v1/souq/auth/sign_in', params: { login: 'linked@example.com', password: 'right-password' }
        expect(token_owner).to eq user.id
      end

      it 'refuses a wrong password' do
        stub_password_grant('linked', 'wrong-password')

        post '/api/v1/souq/auth/sign_in', params: { login: 'linked', password: 'wrong-password' }

        expect(response).to have_http_status(401)
        expect(response.parsed_body['error']).to eq 'invalid_credentials'
      end
    end

    context 'with an account made before the identity server' do
      let!(:user) { Fabricate(:user, email: 'old@example.com', password: 'old-password', account_attributes: { username: 'OldTimer' }) }

      it 'moves the account to the identity server with its current password' do
        stub_password_grant('OldTimer', 'old-password')
        creation = stub_user_creation

        post '/api/v1/souq/auth/sign_in', params: { login: 'OldTimer', password: 'old-password' }

        expect(response).to have_http_status(200)
        expect(token_owner).to eq user.id
        expect(Identity.find_by(provider: 'openid_connect', uid: 'oldtimer').user).to eq user
        expect(user.reload.valid_password?('old-password')).to be false
        expect(creation.with { |request| JSON.parse(request.body).values_at('username', 'email', 'emailVerified') == ['oldtimer', 'old@example.com', true] }).to have_been_requested
      end

      it 'does not move it with a wrong password' do
        stub_password_grant('old@example.com', 'guess')

        post '/api/v1/souq/auth/sign_in', params: { login: 'old@example.com', password: 'guess' }

        expect(response).to have_http_status(401)
        expect(a_request(:post, users_url)).to_not have_been_made
        expect(user.reload.valid_password?('old-password')).to be true
      end

      it 'still signs in when the identity server refuses the copy' do
        stub_password_grant('old@example.com', 'old-password')
        stub_user_creation(status: 409, body: { errorMessage: 'User exists with same username' }.to_json)

        post '/api/v1/souq/auth/sign_in', params: { login: 'old@example.com', password: 'old-password' }

        expect(response).to have_http_status(200)
        expect(token_owner).to eq user.id
        expect(Identity.where(user: user)).to be_empty
      end
    end

    it 'never links an identity to an existing account by e-mail address' do
      Fabricate(:user, email: 'victim@example.com', account_attributes: { username: 'victim' })
      stub_password_grant('victim', 'attacker-password', claims: { preferred_username: 'victim', email: 'victim@example.com' })

      post '/api/v1/souq/auth/sign_in', params: { login: 'victim', password: 'attacker-password' }

      expect(response).to have_http_status(409)
      expect(response.parsed_body['error']).to eq 'account_conflict'
      expect(Identity.count).to eq 0
    end

    it 'creates the account of an identity made elsewhere' do
      stub_password_grant('newcomer', 'password-1', claims: { preferred_username: 'newcomer', email: 'newcomer@example.com' })

      post '/api/v1/souq/auth/sign_in', params: { login: 'newcomer', password: 'password-1' }

      expect(response).to have_http_status(200)
      expect(User.find(token_owner).account.username).to eq 'newcomer'
    end

    it 'answers account_not_ready when the identity still has something to do' do
      stub_password_grant('pending', 'password-1', description: 'Account is not fully set up')

      post '/api/v1/souq/auth/sign_in', params: { login: 'pending', password: 'password-1' }

      expect(response).to have_http_status(403)
      expect(response.parsed_body['error']).to eq 'account_not_ready'
    end
  end
end
