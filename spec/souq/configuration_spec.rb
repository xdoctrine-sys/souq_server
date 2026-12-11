# frozen_string_literal: true

require 'rails_helper'
require 'open3'

RSpec.describe Souq::Configuration do
  it 'provides immutable Qatar defaults without writing data' do
    configuration = described_class.new({})
    expect(configuration.country_code).to eq('QA')
    expect(configuration.default_currency).to eq('QAR')
    expect(configuration.allowed_currencies).to eq(['QAR'])
    expect(configuration).to be_frozen
    expect(configuration.allowed_currencies).to be_frozen
  end

  it 'accepts a trimmed configurable supported currency list' do
    configuration = described_class.new('SOUQ_COUNTRY_CODE' => 'KW', 'SOUQ_DEFAULT_CURRENCY' => 'KWD', 'SOUQ_ALLOWED_CURRENCIES' => 'KWD, QAR,KWD')
    expect(configuration.allowed_currencies).to eq(%w(KWD QAR))
  end

  [
    { 'SOUQ_COUNTRY_CODE' => 'qa' },
    { 'SOUQ_COUNTRY_CODE' => 'QAT' },
    { 'SOUQ_ALLOWED_CURRENCIES' => '' },
    { 'SOUQ_ALLOWED_CURRENCIES' => 'QAR,' },
    { 'SOUQ_ALLOWED_CURRENCIES' => 'USD' },
    { 'SOUQ_DEFAULT_CURRENCY' => 'KWD' },
    { 'SOUQ_SOCIAL_FEED_ENABLED' => 'yes' },
    { 'SOUQ_FEDERATION_ENABLED' => 'no' },
    { 'SOUQ_FEDERATION_NAMESPACE' => 'http://suq.example/ns#' },
    { 'SOUQ_FEDERATION_NAMESPACE' => 'https://suq.example/ns' },
    { 'SOUQ_LISTING_TTL_DAYS' => '0' },
    { 'SOUQ_LISTING_TTL_DAYS' => '1.5' },
    { 'SOUQ_LISTING_TTL_DAYS' => '3651' },
  ].each do |environment|
    it "refuses invalid configuration #{environment}" do
      expect { described_class.new(environment) }.to raise_error(ArgumentError)
    end
  end

  it 'turns the Discussions feed on by default and off with SOUQ_SOCIAL_FEED_ENABLED=false' do
    expect(described_class.new({}).social_feed_enabled).to be(true)
    expect(described_class.new('SOUQ_SOCIAL_FEED_ENABLED' => 'false').social_feed_enabled).to be(false)
  end

  it 'turns federation on by default with an optional fixed namespace' do
    expect(described_class.new({})).to have_attributes(federation_enabled: true, federation_namespace: nil)
    expect(described_class.new('SOUQ_FEDERATION_ENABLED' => 'false').federation_enabled).to be(false)
    expect(described_class.new('SOUQ_FEDERATION_NAMESPACE' => 'https://suq.example/ns/souq#').federation_namespace).to eq('https://suq.example/ns/souq#')
  end

  it 'keeps a listing on sale for 60 days unless SOUQ_LISTING_TTL_DAYS says otherwise' do
    expect(described_class.new({}).listing_ttl_days).to eq(60)
    expect(described_class.new('SOUQ_LISTING_TTL_DAYS' => '30').listing_ttl_days).to eq(30)
  end

  it 'keeps the same configuration object after boot' do
    expect(Souq.configuration).to equal(Souq.configuration)
  end

  it 'aborts a real Rails boot with invalid configuration' do
    output, errors, status = Open3.capture3({ 'SOUQ_ALLOWED_CURRENCIES' => 'INVALID' }, 'bundle', 'exec', 'rails', 'runner', 'puts "UNREACHABLE"')
    expect(status.success?).to be(false)
    expect(errors).to include('SOUQ_ALLOWED_CURRENCIES must contain supported currency codes')
    expect(output).to_not include('UNREACHABLE')
  end
end
