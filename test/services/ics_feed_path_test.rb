# frozen_string_literal: true

require 'test_helper'

# Tests IcsFeedPath's route naming and the --token gate. See ics_feed_server_security_test.rb
# for the gate exercised end to end over a real socket.
class IcsFeedPathTest < Minitest::Test
  def test_no_token_names_the_plain_route_and_accepts_any_path
    path = Teems::Services::IcsFeedPath.new(nil)

    assert_equal 'calendar', path.to_s
    assert path.valid?('/calendar.ics')
    assert path.valid?('/anything.ics')
  end

  def test_token_names_the_secret_route_and_restricts_to_it
    path = Teems::Services::IcsFeedPath.new('secret123')

    assert_equal 'calendar-secret123', path.to_s
    assert path.valid?('/calendar-secret123.ics')
    refute path.valid?('/calendar.ics')
    refute path.valid?('/calendar-wrong.ics')
    refute path.valid?('/calendar-secret1234.ics')
  end

  # A plain `request_path == expected` compare is not constant time: a digest compare via
  # OpenSSL.fixed_length_secure_compare avoids leaking how many leading characters of a
  # guessed token matched through response timing
  def test_the_compare_is_a_constant_time_digest_compare
    path = Teems::Services::IcsFeedPath.new('secret123')
    called = false
    OpenSSL.stub(:fixed_length_secure_compare, lambda { |a, b|
      called = true
      a == b
    }) do
      assert path.valid?('/calendar-secret123.ics')
    end

    assert called, 'expected OpenSSL.fixed_length_secure_compare to be used for the token compare'
  end
end
