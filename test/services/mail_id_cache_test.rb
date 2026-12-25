# frozen_string_literal: true

require 'test_helper'

class MailIdCacheTest < Minitest::Test
  def mail_message(id) = Teems::Models::MailMessage.from_api(sample_mail_message('id' => id))

  def test_remember_and_resolve
    with_temp_config do
      cache = Teems::Services::MailIdCache.new
      cache.remember([mail_message('id-one'), mail_message('id-two')])
      short = mail_message('id-one').short_id

      assert_equal 'id-one', cache.resolve(short)
      assert_equal 'id-one', cache.resolve(short[0, 5].upcase)
      assert_nil cache.resolve('0000')
    end
  end

  def test_full_ids_pass_through_and_empty_remember_is_harmless
    with_temp_config do
      cache = Teems::Services::MailIdCache.new
      cache.remember([])

      assert_equal 'AAkALfull', cache.resolve(' AAkALfull ')
    end
  end

  def test_ambiguous_prefix_is_nil
    with_temp_config do
      cache = Teems::Services::MailIdCache.new
      write_cache(JSON.generate('abcd1111' => 'x', 'abcd2222' => 'y'))

      assert_nil cache.resolve('abcd')
      assert_equal 'x', cache.resolve('abcd1')
    end
  end

  FakeMessage = Data.define(:short_id, :id)

  def test_same_listing_collision_stays_ambiguous_after_relisting
    with_temp_config do
      cache = Teems::Services::MailIdCache.new
      first = FakeMessage.new('abcd1111', 'one')
      cache.remember([first, FakeMessage.new('abcd1111', 'two')])
      assert_nil cache.resolve('abcd1111')

      cache.remember([first])
      assert_nil Teems::Services::MailIdCache.new.resolve('abcd1111')
    end
  end

  def test_collision_with_previous_listing_also_blocks_shared_prefix
    with_temp_config do
      cache = Teems::Services::MailIdCache.new
      write_cache(JSON.generate('abcd1111' => 'one', 'abcd2222' => 'other'))
      cache.remember([FakeMessage.new('abcd1111', 'two')])

      assert_nil cache.resolve('abcd')
      assert_nil cache.resolve('abcd1111')
      assert_equal 'other', cache.resolve('abcd2222')
    end
  end

  def test_relisted_ids_are_evicted_last
    with_temp_config do
      one = mail_message('id-one')
      filler = (1...Teems::Services::MailIdCache::MAX_ENTRIES).to_h { |n| [format('%08x', n), "id-#{n}"] }
      write_cache(JSON.generate({ one.short_id => 'id-one' }.merge(filler)))
      cache = Teems::Services::MailIdCache.new
      cache.remember([one, mail_message('id-two')])

      assert_equal 'id-one', cache.resolve(one.short_id)
      assert_nil cache.resolve('00000001')
    end
  end

  def test_corrupt_or_non_hash_cache
    with_temp_config do
      write_cache('{oops')

      assert_nil Teems::Services::MailIdCache.new.resolve('abcd')
      write_cache('[1]')

      assert_nil Teems::Services::MailIdCache.new.resolve('abcd')
    end
  end

  def test_remember_writes_an_owner_only_file_and_leaves_no_temp_file
    with_temp_config do
      Teems::Services::MailIdCache.new.remember([mail_message('id-one')])
      path = Teems::Support::XdgPaths.new.cache_file('mail-ids.json')

      assert_equal 0o600, File.stat(path).mode & 0o777
      assert_equal ['mail-ids.json'], Dir.children(File.dirname(path)).grep(/mail-ids/)
    end
  end

  def test_remember_replaces_the_file_so_a_reader_never_sees_it_half_written
    with_temp_config do
      old = JSON.generate('abcd1111' => 'x')
      write_cache(old)
      File.open(Teems::Support::XdgPaths.new.cache_file('mail-ids.json')) do |reader|
        Teems::Services::MailIdCache.new.remember([mail_message('id-one')])

        assert_equal old, reader.read
      end
      assert_equal 'id-one', Teems::Services::MailIdCache.new.resolve(mail_message('id-one').short_id)
    end
  end

  private

  def write_cache(contents)
    path = Teems::Support::XdgPaths.new.cache_file('mail-ids.json')
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, contents)
  end
end
