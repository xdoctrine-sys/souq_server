# frozen_string_literal: true

require_relative '../souq/bench'

namespace :souq do
  namespace :bench do
    desc 'Fill a LOCAL database with N fake listings for the search benchmark. Usage: rake "souq:bench:seed[1000000]"'
    task :seed, [:count] => :environment do |_task, args|
      Souq::Bench.seed!(Integer(args[:count] || 100_000))
    rescue ArgumentError => e
      abort "[souq:bench:seed] #{e.message}"
    end

    desc 'Measure the typical searches and print the EXPLAIN (ANALYZE, BUFFERS) report. Usage: rake "souq:bench:explain[path]"'
    task :explain, [:path] => :environment do |_task, args|
      report = Souq::Bench.explain
      if args[:path].present?
        File.write(args[:path], report)
        puts "[souq:bench:explain] wrote #{args[:path]}"
      else
        puts report
      end
    rescue ArgumentError => e
      abort "[souq:bench:explain] #{e.message}"
    end
  end
end
