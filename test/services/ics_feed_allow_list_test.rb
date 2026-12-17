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

  def test_any_spec_lets_anyone_in_explicitly
    list = allow('any')

    assert_predicate list, :open?
    assert list.allowed?('203.0.113.9')
  end

  def test_any_spec_is_case_insensitive
    assert_predicate allow('ANY'), :open?
  end

  def test_addresses_and_networks
    list = allow('192.0.2.195, 198.51.100.0/24;fd00::1')

    assert list.allowed?('192.0.2.195')
    assert list.allowed?('198.51.100.77')
    assert list.allowed?('fd00::1')
    refute list.allowed?('192.0.2.196')
    refute list.allowed?('203.0.113.1')
  end

  def test_loopback_always_allowed
    list = allow('192.0.2.195')

    assert list.allowed?('127.0.0.1')
    assert list.allowed?('::1')
  end

  def test_ipv4_mapped_clients_match_ipv4_entries
    assert allow('192.0.2.195').allowed?('::ffff:192.0.2.195')
  end

  def test_unparseable_client_address_is_refused
    refute allow('192.0.2.195').allowed?('not-an-ip')
  end

  def test_bad_entry_raises
    error = assert_raises(ArgumentError) { allow('192.0.2.195, 192.0.2.300') }

    assert_includes error.message, '"192.0.2.300" is not an IP address or CIDR network'
  end

  def test_first_refusal_only_once_per_address
    list = allow('192.0.2.195')

    assert list.first_refusal?('203.0.113.9')
    refute list.first_refusal?('203.0.113.9')
    assert list.first_refusal?('203.0.113.10')
  end

  def test_to_s_lists_loopback_and_networks
    assert_equal 'loopback, 192.0.2.195/32, 198.51.100.0/24', allow('192.0.2.195 198.51.100.0/24').to_s
  end
end
