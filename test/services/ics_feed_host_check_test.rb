# frozen_string_literal: true

require 'test_helper'

# Tests IcsFeedHostCheck directly: wildcard-host mode, case-insensitivity, and the missing-
# port-on-80 allowance. Exercised end to end over real sockets (rebinding, loopback forms,
# --token) in ics_feed_server_security_test.rb.
class IcsFeedHostCheckTest < Minitest::Test
  def check(host) = Teems::Services::IcsFeedHostCheck.new(host)

  def test_non_wildcard_host_header_is_case_insensitive
    assert check('127.0.0.1').valid?('LOCALHOST:8842', 8842)
    assert check('192.168.1.20').valid?('192.168.1.20:8842', 8842)
  end

  def test_non_wildcard_missing_port_is_accepted_only_on_the_default_http_port
    refute check('127.0.0.1').valid?('127.0.0.1', 8842)
    assert check('127.0.0.1').valid?('127.0.0.1', 80)
    assert check('127.0.0.1').valid?('localhost', 80)
  end

  def test_wildcard_host_rejects_a_dns_name
    refute check('0.0.0.0').valid?('evil.example:8842', 8842)
  end

  def test_wildcard_host_accepts_an_ip_literal
    assert check('0.0.0.0').valid?('203.0.113.9:8842', 8842)
    assert check('::').valid?('[2001:db8::1]:8842', 8842)
  end

  def test_wildcard_host_accepts_localhost_case_insensitively
    assert check('0.0.0.0').valid?('LOCALHOST:8842', 8842)
  end

  def test_wildcard_host_requires_the_right_port
    refute check('0.0.0.0').valid?('203.0.113.9:1', 8842)
  end

  def test_wildcard_host_accepts_a_missing_port_on_the_default_http_port
    assert check('0.0.0.0').valid?('localhost', 80)
  end

  def test_missing_host_header_is_refused_in_every_mode
    refute check('127.0.0.1').valid?(nil, 8842)
    refute check('0.0.0.0').valid?(nil, 8842)
  end
end
