# frozen_string_literal: true

# Semi-static list of SUQ country servers (F2, design section 10.2). A peer is
# added once its server exists and both sides follow each other through a
# relay; nothing is discovered automatically.
#
#   bin/rails souq:peers:list
#   bin/rails 'souq:peers:add[kw.suq.example,KW,KWD]'
#   bin/rails 'souq:peers:disable[kw.suq.example]'
#   bin/rails 'souq:peers:refetch[kw.suq.example]'   # read back recent statuses
namespace :souq do
  namespace :peers do
    desc 'List the SUQ peer servers'
    task list: :environment do
      Souq::Peer.order(:domain).each do |peer|
        puts [peer.domain, peer.country_code, peer.currency, peer.active ? 'active' : 'inactive', peer.listings.count].join("\t")
      end
    end

    desc 'Add or reactivate a SUQ peer server'
    task :add, [:domain, :country_code, :currency] => :environment do |_task, args|
      peer = Souq::Peer.find_or_initialize_by(domain: args[:domain].to_s.strip.downcase)
      peer.assign_attributes(country_code: args[:country_code], currency: args[:currency], active: true)
      peer.save!
      puts "#{peer.domain} active (#{peer.country_code}, #{peer.currency})"
    end

    desc 'Stop reading a SUQ peer server (its listings leave scope=gulf)'
    task :disable, [:domain] => :environment do |_task, args|
      peer = Souq::Peer.find_by!(domain: args[:domain].to_s.strip.downcase)
      peer.update!(active: false)
      puts "#{peer.domain} inactive"
    end

    desc 'Read back the public statuses of a peer from the last DAYS days (default 60)'
    task :refetch, [:domain] => :environment do |_task, args|
      peer = Souq::Peer.find_by!(domain: args[:domain].to_s.strip.downcase, active: true)
      since = Integer(ENV.fetch('DAYS', '60')).days.ago
      count = 0
      Status.joins(:account).where(accounts: { domain: peer.domain }, reblog_of_id: nil, visibility: %i(public unlisted))
        .where(created_at: since..).find_each do |status|
        Souq::Federation::FetchRemoteListingWorker.perform_async(status.id)
        count += 1
      end
      puts "#{count} statuses queued"
    end
  end
end
