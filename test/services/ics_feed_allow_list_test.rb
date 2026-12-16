# frozen_string_literal: true

require 'test_helper'

# Tests IcsFeedAllowList parsing, matching, refusal reporting and description
class IcsFeedAllowListTest < Minitest::Test
  def allow(spec) = Teems::Services::IcsFeedAllowList.parse(spec)

  def test_empty_spec_lets_anyone_in
    list = allow(nil)

    assert_predicate list, :open?
    assert list.allowed?('203.0.113.9')
    assert_equal 'anyone', list.to_s
  end

  def test_addresses_and_networks
    list = allow('10.0.1.195, 192.168.2.0/24;fd00::1')

    assert list.allowed?('10.0.1.195')
    assert list.allowed?('192.168.2.77')
    assert list.allowed?('fd00::1')
    refute list.allowed?('10.0.1.196')
    refute list.allowed?('192.168.3.1')
  end

  def test_loopback_always_allowed
    list = allow('10.0.1.195')

    assert list.allowed?('127.0.0.1')
    assert list.allowed?('::1')
  end

  def test_ipv4_mapped_clients_match_ipv4_entries
    assert allow('10.0.1.195').allowed?('::ffff:10.0.1.195')
  end

  def test_unparseable_client_address_is_refused
    refute allow('10.0.1.195').allowed?('not-an-ip')
  end

  def test_bad_entry_raises
    error = assert_raises(ArgumentError) { allow('10.0.1.195, 10.0.1.300') }

    assert_includes error.message, '"10.0.1.300" is not an IP address or CIDR network'
  end

  def test_first_refusal_only_once_per_address
    list = allow('10.0.1.195')

    assert list.first_refusal?('10.0.1.9')
    refute list.first_refusal?('10.0.1.9')
    assert list.first_refusal?('10.0.1.10')
  end

  def test_to_s_lists_loopback_and_networks
    assert_equal 'loopback, 10.0.1.195/32, 192.168.2.0/24', allow('10.0.1.195 192.168.2.0/24').to_s
  end
end
