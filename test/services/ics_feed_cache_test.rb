# frozen_string_literal: true

require 'test_helper'

# Tests IcsFeedCache expiry, per-key entries and failed generations
class IcsFeedCacheTest < Minitest::Test
  def setup
    @now = 100.0
    @cache = Teems::Services::IcsFeedCache.new(ttl: 300, clock: -> { @now })
    @calls = 0
  end

  def generate(key = :week) = @cache.fetch(key) { "body #{@calls += 1}" }

  def test_reuses_body_within_ttl
    assert_equal 'body 1', generate
    @now += 299

    assert_equal 'body 1', generate
    assert_equal 1, @calls
  end

  def test_regenerates_after_ttl
    generate
    @now += 300

    assert_equal 'body 2', generate
  end

  def test_keys_are_separate
    assert_equal 'body 1', generate(:week)
    assert_equal 'body 2', generate(:month)
  end

  def test_failed_generation_is_not_cached
    assert_raises(RuntimeError) { @cache.fetch(:week) { raise 'Graph is down' } }

    assert_equal 'body 1', generate
  end

  def test_default_clock_is_monotonic
    cache = Teems::Services::IcsFeedCache.new(ttl: 60)

    assert_equal 'body 1', cache.fetch(:k) { "body #{@calls += 1}" }
    assert_equal 'body 1', cache.fetch(:k) { "body #{@calls += 1}" }
  end

  def test_expired_entries_are_evicted_not_just_ignored
    generate(:week)
    @now += 300
    generate(:month)

    assert_equal 1, @cache.instance_variable_get(:@entries).size
  end

  def test_key_count_is_capped
    (Teems::Services::IcsFeedCache::MAX_KEYS + 5).times { |i| generate(i) }

    assert_operator @cache.instance_variable_get(:@entries).size, :<=, Teems::Services::IcsFeedCache::MAX_KEYS
  end

  def test_oldest_entry_is_evicted_to_make_room
    Teems::Services::IcsFeedCache::MAX_KEYS.times { |i| generate(i) }
    @now += 1
    generate(:newcomer)

    refute_includes @cache.instance_variable_get(:@entries).keys, 0
    assert_includes @cache.instance_variable_get(:@entries).keys, :newcomer
  end
end
