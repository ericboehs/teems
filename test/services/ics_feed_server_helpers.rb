# frozen_string_literal: true

require 'net/http'
require 'socket'

# Starts an IcsFeedServer on a loopback port with a fake feed and a recording log
module IcsFeedServerTestHelpers
  # Stands in for an allow list that refuses everyone
  class RefuseAll
    def initialize = @seen = 0
    def allowed?(_address) = false
    def first_refusal?(_address) = (@seen += 1) == 1
  end

  def setup
    @calls = []
    @log = []
  end

  def teardown
    @server&.stop
    @thread&.join(2)
  end

  def start(feed: ->(days, back) { (@calls << [days, back]) && "BEGIN:VCALENDAR #{days}/#{back}" },
            allow_list: Teems::Services::IcsFeedAllowList.parse(nil))
    @server = Teems::Services::IcsFeedServer.new(settings, feed: feed, allow_list: allow_list).start
    @thread = Thread.new { @server.serve }
  end

  def settings
    Teems::Services::IcsFeedServer::Settings.new(host: '127.0.0.1', port: 0, days: 60, days_back: 7,
                                                 log: ->(line) { @log << line })
  end

  def http = Net::HTTP.new('127.0.0.1', @server.port)

  def get(path) = http.get(path)
end
