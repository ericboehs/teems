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
            allow_list: Teems::Services::IcsFeedAllowList.parse(nil), token: nil, host: '127.0.0.1')
    @server = Teems::Services::IcsFeedServer.new(settings(token, host), feed: feed, allow_list: allow_list).start
    @thread = Thread.new { @server.serve }
  end

  def settings(token = nil, host = '127.0.0.1')
    Teems::Services::IcsFeedServer::Settings.new(host: host, port: 0, days: 60, days_back: 7,
                                                 log: ->(line) { @log << line }, token: token)
  end

  def http = Net::HTTP.new('127.0.0.1', @server.port)

  def get(path) = http.get(path)

  # Sends a request with an arbitrary Host header, which Net::HTTP always sets from the
  # connection address, to exercise the DNS-rebinding guard
  def raw_request(request_line, headers = {})
    socket = TCPSocket.new('127.0.0.1', @server.port)
    socket.write("#{request_line}\r\n")
    headers.each { |name, value| socket.write("#{name}: #{value}\r\n") }
    socket.write("\r\n")
    response = socket.read
    socket.close
    response
  end

  # Makes the next accepted connection report address as its remote address, so a test can
  # exercise the real IcsFeedAllowList without a second machine
  def stub_remote_address(address)
    listener = @server.instance_variable_get(:@listener)
    original = listener.method(:accept)
    listener.define_singleton_method(:accept) do
      socket = original.call
      socket.define_singleton_method(:remote_address) { Addrinfo.tcp(address, 0) }
      socket
    end
  end
end
