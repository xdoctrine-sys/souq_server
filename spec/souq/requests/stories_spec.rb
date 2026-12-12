# frozen_string_literal: true

require 'rails_helper'

# Stories (ben, 2026-12-12): a public status with one vertical video of at
# most a minute, in the Stories feed for an admin-set number of hours, then on
# the author's profile only. Accounts pin up to 6 statuses.
RSpec.describe 'SUQ stories', type: :request do
  include_context 'with API authentication', oauth_scopes: 'read read:statuses write write:statuses'

  # A processed upload with the given geometry, without running ffmpeg.
  def upload(account, type: :video, width: 720, height: 1280, duration: 15, processing: :complete)
    Fabricate(:media_attachment, account:).tap do |media|
      media.update_columns(
        type: MediaAttachment.types[type],
        processing: MediaAttachment.processings[processing],
        file_meta: { original: { width:, height:, duration: } }
      )
    end
  end

  def story_for(account, at: Time.current, **media_options)
    status = Fabricate(:status, account:, visibility: :public, id: Mastodon::Snowflake.id_at(at))
    upload(account, **media_options).update!(status:)
    Souq::Story.create!(status:, account:)
    status
  end

  def stories_ids(request_headers = headers)
    get '/api/v1/souq/stories', headers: request_headers
    expect(response).to have_http_status(200)
    response.parsed_body.pluck('id').map(&:to_i)
  end

  describe 'POST /api/v1/souq/stories' do
    let(:media) { upload(user.account) }

    it 'publishes a public status with its story and answers the status' do
      post '/api/v1/souq/stories', params: { status: 'First light on the quay', media_ids: [media.id.to_s] }, headers: headers

      expect(response).to have_http_status(200)
      body = response.parsed_body
      status = Status.find(body['id'])
      expect(status).to have_attributes(visibility: 'public', text: 'First light on the quay')
      expect(status.souq_story).to be_present
      expect(Time.zone.parse(body.dig('souq_story', 'expires_at'))).to be_within(2.seconds).of(status.created_at + 24.hours)
      expect(body['media_attachments'].pluck('id')).to eq([media.id.to_s])
    end

    it 'accepts a silent video (stored as gifv)' do
      silent = upload(user.account, type: :gifv)

      post '/api/v1/souq/stories', params: { media_ids: [silent.id.to_s] }, headers: headers

      expect(response).to have_http_status(200)
    end

    {
      'no media' => [-> { [] }, {}, 'exactly one video'],
      'an image' => [-> { [upload(user.account, type: :image).id] }, {}, 'must be a video'],
      'a horizontal video' => [-> { [upload(user.account, width: 1280, height: 720).id] }, {}, 'vertical'],
      'a video longer than a minute' => [-> { [upload(user.account, duration: 61).id] }, {}, 'at most 60 seconds'],
      'a video still processing' => [-> { [upload(user.account, processing: :in_progress).id] }, {}, 'still processing'],
      'two videos' => [-> { [upload(user.account).id, upload(user.account).id] }, {}, 'exactly one video'],
      "someone else's upload" => [-> { [upload(Fabricate(:account)).id] }, {}, 'your unattached uploads'],
    }.each do |label, (ids, extra, message)|
      it "rejects #{label} and creates nothing" do
        post '/api/v1/souq/stories', params: { status: 'x', media_ids: instance_exec(&ids).map(&:to_s), **extra }, headers: headers

        expect(response).to have_http_status(422)
        expect(response.parsed_body.dig('details', 'status.media_ids')).to include(a_string_including(message))
        expect(Status.count).to eq(0)
        expect(Souq::Story.count).to eq(0)
      end
    end

    it 'rejects a visibility other than public' do
      post '/api/v1/souq/stories', params: { media_ids: [media.id.to_s], visibility: 'unlisted' }, headers: headers

      expect(response).to have_http_status(422)
      expect(response.parsed_body['details']).to include('status.visibility' => ['must be public'])
      expect(Souq::Story.count).to eq(0)
    end

    it 'cancels the status when the story row is refused' do
      allow(Souq::Story).to receive(:create!).and_raise(ActiveRecord::RecordInvalid.new(Souq::Story.new))

      expect { post '/api/v1/souq/stories', params: { media_ids: [media.id.to_s] }, headers: headers }.to_not change(Status, :count)
    end

    it 'leaves ordinary statuses without a story' do
      post '/api/v1/statuses', params: { status: 'Hello', media_ids: [media.id.to_s] }, headers: headers

      expect(response).to have_http_status(200)
      expect(response.parsed_body).to_not have_key('souq_story')
      expect(Souq::Story.count).to eq(0)
    end

    it 'requires a token with write access' do
      post '/api/v1/souq/stories', params: { media_ids: [media.id.to_s] }

      expect(response).to have_http_status(401)
    end
  end

  describe 'GET /api/v1/souq/stories' do
    let(:author) { Fabricate(:account) }

    it 'lists recent stories, newest first, and nothing else' do
      older = story_for(author, at: 3.hours.ago)
      newer = story_for(author, at: 1.hour.ago)
      Fabricate(:status, account: author, visibility: :public)
      story_for(author, at: 25.hours.ago)

      expect(stories_ids).to eq([newer.id, older.id])
      expect(response.parsed_body.first).to include('souq_story')
    end

    it 'follows the admin duration at once' do
      kept = story_for(author, at: 30.hours.ago)
      Souq::Setting.find_or_initialize_by(id: 1).update!(story_ttl_hours: 48)

      expect(stories_ids).to eq([kept.id])
    end

    it 'leaves out a story whose video was removed by an edit' do
      story = story_for(author)
      story.media_attachments.update_all(status_id: nil)

      expect(stories_ids).to eq([])
    end

    it "leaves out the stories of blocked accounts and other servers'" do
      story_for(author)
      user.account.block!(author)
      remote = Fabricate(:account, domain: 'example.org')
      remote_status = Fabricate(:status, account: remote, visibility: :public)
      upload(remote).update!(status: remote_status)
      Souq::Story.insert!({ status_id: remote_status.id, account_id: remote.id })

      expect(stories_ids).to eq([])
    end

    it 'stays open when the live feeds are restricted, and ignores the language filter' do
      story = story_for(author)
      story.update!(language: 'fr')
      user.update!(chosen_languages: ['ar'])
      Form::AdminSettings.new(local_live_feed_access: 'disabled', remote_live_feed_access: 'disabled').save

      expect(stories_ids).to eq([story.id])
      expect(stories_ids({})).to eq([story.id])
    end

    it 'paginates like a Mastodon timeline' do
      first = story_for(author, at: 2.hours.ago)
      second = story_for(author, at: 1.hour.ago)

      get '/api/v1/souq/stories', params: { limit: 1 }, headers: headers

      expect(response.parsed_body.pluck('id')).to eq([second.id.to_s])
      expect(response.headers['Link'].to_s).to include("max_id=#{second.id}")

      get '/api/v1/souq/stories', params: { limit: 1, max_id: second.id }, headers: headers
      expect(response.parsed_body.pluck('id')).to eq([first.id.to_s])
    end
  end

  describe 'pins' do
    it 'lets an account pin 6 statuses, not 7' do
      statuses = Array.new(7) { Fabricate(:status, account: user.account, visibility: :public) }

      statuses.first(6).each do |status|
        post "/api/v1/statuses/#{status.id}/pin", headers: headers
        expect(response).to have_http_status(200)
      end

      post "/api/v1/statuses/#{statuses.last.id}/pin", headers: headers
      expect(response).to have_http_status(422)
      expect(StatusPin.where(account: user.account).count).to eq(6)
    end

    it 'announces the limit to clients through the constant the instance serializer reads' do
      expect(StatusPinValidator::PIN_LIMIT).to eq(6)
      expect(Rails.root.join('app', 'serializers', 'rest', 'instance_serializer.rb').read).to include('max_pinned_statuses: StatusPinValidator::PIN_LIMIT')
    end
  end

  describe 'contract' do
    it 'keeps the PublicFeed hooks the Stories feed overrides' do
      private_methods = PublicFeed.private_instance_methods(false)

      expect(private_methods).to include(:public_scope, :incompatible_feed_settings?, :local_only?, :remote_only?, :language_scope)
      expect(PublicFeed.instance_method(:initialize).parameters).to eq([[:req, :account], [:opt, :options]])
      expect(PublicFeed.instance_method(:get).parameters).to eq([[:req, :limit], [:opt, :max_id], [:opt, :since_id], [:opt, :min_id]])
    end

    it 'adds souq_story to both status serializers, once' do
      2.times { Souq::StatusExtension.apply! }

      [REST::StatusSerializer, REST::ShallowStatusSerializer].each do |serializer|
        expect(serializer._attributes_data.keys.count(:souq_story)).to eq(1)
      end
    end
  end
end
