# frozen_string_literal: true

require 'test_helper'

# Tests for Services::AvatarCache
module AvatarCacheTests
  # Minimal stand-in for Api::Users exposing only #photo, so these tests don't depend on
  # the real HTTP stack
  class FakeUsersApi
    attr_reader :calls

    def initialize(photo)
      @photo = photo
      @calls = 0
    end

    def photo(_user_id, **)
      @calls += 1
      @photo
    end
  end

  JPEG_BYTES = "\xFF\xD8\xFFjpgbytes".b.freeze
  PNG_BYTES = "\x89PNGpngbytes".b.freeze
  JPEG_PHOTO = { bytes: JPEG_BYTES, content_type: 'image/jpeg' }.freeze
  PNG_PHOTO = { bytes: PNG_BYTES, content_type: 'image/png' }.freeze

  # Tests for cache hits, misses, and --refresh
  class FetchTest < Minitest::Test
    def test_fetch_downloads_and_caches_on_miss
      with_temp_config do
        cache = Teems::Services::AvatarCache.new
        users_api = FakeUsersApi.new(JPEG_PHOTO)

        path = cache.fetch(users_api, 'me')

        assert path
        assert_equal JPEG_BYTES, File.binread(path)
        assert_equal 1, users_api.calls
      end
    end

    def test_fetch_is_a_cache_hit_on_second_call
      with_temp_config do
        cache = Teems::Services::AvatarCache.new
        users_api = FakeUsersApi.new(JPEG_PHOTO)

        first = cache.fetch(users_api, 'me')
        second = cache.fetch(users_api, 'me')

        assert_equal first, second
        assert_equal 1, users_api.calls
      end
    end

    def test_fetch_with_refresh_bypasses_cache
      with_temp_config do
        cache = Teems::Services::AvatarCache.new
        users_api = FakeUsersApi.new(JPEG_PHOTO)
        cache.fetch(users_api, 'me')

        cache.fetch(users_api, 'me', refresh: true)

        assert_equal 2, users_api.calls
      end
    end

    def test_fetch_returns_nil_when_no_photo
      with_temp_config do
        cache = Teems::Services::AvatarCache.new

        assert_nil cache.fetch(FakeUsersApi.new(nil), 'me')
      end
    end

    def test_fetch_replaces_stale_file_with_different_extension
      with_temp_config do
        cache = Teems::Services::AvatarCache.new
        cache.fetch(FakeUsersApi.new(JPEG_PHOTO), 'me')
        jpg_path = cache.cached_path('me')

        cache.fetch(FakeUsersApi.new(PNG_PHOTO), 'me', refresh: true)

        refute File.exist?(jpg_path)
        assert_equal PNG_BYTES, File.binread(cache.cached_path('me'))
      end
    end
  end

  # Tests for rejecting unsafe or invalid photo payloads
  class ValidationTest < Minitest::Test
    def test_fetch_rejects_invalid_content_type
      with_temp_config do
        cache = Teems::Services::AvatarCache.new
        users_api = FakeUsersApi.new({ bytes: '<svg></svg>', content_type: 'image/svg+xml' })

        assert_nil cache.fetch(users_api, 'me')
        assert_nil cache.cached_path('me')
      end
    end

    def test_fetch_accepts_a_content_type_with_parameters
      with_temp_config do
        cache = Teems::Services::AvatarCache.new
        users_api = FakeUsersApi.new({ bytes: JPEG_BYTES, content_type: 'image/jpeg; charset=utf-8' })

        path = cache.fetch(users_api, 'me')

        assert path
        assert_equal JPEG_BYTES, File.binread(path)
      end
    end

    def test_fetch_rejects_bytes_whose_magic_number_does_not_match_the_content_type
      with_temp_config do
        cache = Teems::Services::AvatarCache.new
        users_api = FakeUsersApi.new({ bytes: 'not actually a jpeg', content_type: 'image/jpeg' })

        assert_nil cache.fetch(users_api, 'me')
        assert_nil cache.cached_path('me')
      end
    end

    def test_fetch_rejects_oversized_photo
      with_temp_config do
        cache = Teems::Services::AvatarCache.new
        oversized = ("\xFF\xD8\xFF".b + ('x' * Teems::Services::AvatarCache::MAX_BYTES))
        users_api = FakeUsersApi.new({ bytes: oversized, content_type: 'image/jpeg' })

        assert_nil cache.fetch(users_api, 'me')
      end
    end

    def test_cached_path_refuses_dot_dot_and_blank_keys
      with_temp_config do
        cache = Teems::Services::AvatarCache.new

        assert_nil cache.cached_path('..')
        assert_nil cache.cached_path('')
      end
    end

    def test_fetch_refuses_dot_dot_key
      with_temp_config do
        cache = Teems::Services::AvatarCache.new

        assert_nil cache.fetch(FakeUsersApi.new(JPEG_PHOTO), '..')
      end
    end

    def test_fetch_never_escapes_the_avatars_directory
      with_temp_config do
        cache = Teems::Services::AvatarCache.new
        avatars_dir = File.join(Teems::Support::XdgPaths.new.cache_dir, 'avatars')

        path = cache.fetch(FakeUsersApi.new(JPEG_PHOTO), '../../etc/passwd')

        assert path
        assert_equal File.realpath(avatars_dir), File.dirname(File.realpath(path))
      end
    end

    def test_safe_key_sanitizes_email_and_uuid
      with_temp_config do
        cache = Teems::Services::AvatarCache.new
        cache.fetch(FakeUsersApi.new(PNG_PHOTO), 'John.Doe@Example.com')

        path = cache.cached_path('John.Doe@Example.com')

        assert_match(/avatar-john\.doe_example\.com\.png\z/, path)
      end
    end
  end

  # Tests for on-disk permissions and atomic writes
  class StorageTest < Minitest::Test
    def test_written_file_is_not_a_symlink_and_is_non_empty
      with_temp_config do
        path = Teems::Services::AvatarCache.new.fetch(FakeUsersApi.new(JPEG_PHOTO), 'me')

        assert File.file?(path)
        refute File.symlink?(path)
        assert File.size(path).positive?
      end
    end

    def test_written_file_and_directory_are_owner_only
      with_temp_config do
        path = Teems::Services::AvatarCache.new.fetch(FakeUsersApi.new(JPEG_PHOTO), 'me')

        assert_equal 0o600, File.stat(path).mode & 0o777
        assert_equal 0o700, File.stat(File.dirname(path)).mode & 0o700
      end
    end

    def test_refuses_a_symlinked_avatars_directory
      with_temp_config do
        cache_dir = Teems::Support::XdgPaths.new.cache_dir
        FileUtils.mkdir_p(cache_dir)
        elsewhere = File.join(Dir.mktmpdir, 'elsewhere')
        FileUtils.mkdir_p(elsewhere)
        File.symlink(elsewhere, File.join(cache_dir, 'avatars'))

        error = assert_raises(Teems::Error) { Teems::Services::AvatarCache.new.fetch(FakeUsersApi.new(JPEG_PHOTO), 'me') }

        assert_includes error.message, 'symlinked avatars directory'
      end
    end

    def test_default_size_cache_file_has_no_size_suffix
      with_temp_config do
        path = Teems::Services::AvatarCache.new.fetch(FakeUsersApi.new(JPEG_PHOTO), 'me', size: '48x48')

        assert_match(/avatar-me\.jpg\z/, path)
      end
    end

    def test_non_default_size_adds_a_suffix_and_keeps_the_default_file_separate
      with_temp_config do
        cache = Teems::Services::AvatarCache.new
        default_path = cache.fetch(FakeUsersApi.new(JPEG_PHOTO), 'me')
        big_path = cache.fetch(FakeUsersApi.new(JPEG_PHOTO), 'me', size: '96x96')

        assert_match(/avatar-me\.jpg\z/, default_path)
        assert_match(/avatar-me-96x96\.jpg\z/, big_path)
        assert File.exist?(default_path)
        assert File.exist?(big_path)
      end
    end
  end

  # Tests for data_uri
  class DataUriTest < Minitest::Test
    def test_data_uri_encodes_file_contents
      with_temp_config do
        cache = Teems::Services::AvatarCache.new
        path = cache.fetch(FakeUsersApi.new(JPEG_PHOTO), 'me')

        uri = cache.data_uri(path)

        assert_equal "data:image/jpeg;base64,#{[JPEG_BYTES].pack('m0')}", uri
      end
    end
  end

  # Tests for the miss marker that deck avatar lookups leave after a 404
  class MissMarkerTest < Minitest::Test
    USER = '00000000-0000-4000-8000-000000000002'

    def lookup(users_api)
      Teems::Services::DeckAvatars.new(Teems::Services::AvatarCache.new, users_api).data_uri(USER)
    end

    def marker = File.join(Teems::Support::XdgPaths.new.cache_dir, 'avatars', "avatar-#{USER}.none")

    def too_large_api
      users_api = FakeUsersApi.new(nil)
      users_api.define_singleton_method(:photo) do |*, **|
        @calls += 1
        raise Teems::ApiError.new('Response too large (max 262144 bytes)', error_code: 'responseTooLarge')
      end
      users_api
    end

    def test_a_second_lookup_after_a_miss_makes_no_request
      with_temp_config do
        users_api = FakeUsersApi.new(nil)

        assert_nil lookup(users_api)
        assert_nil lookup(users_api)
        assert_equal 1, users_api.calls
        assert_equal 0o600, File.stat(marker).mode & 0o777
        assert_equal 0, File.size(marker)
      end
    end

    def test_a_miss_older_than_a_day_is_asked_again
      with_temp_config do
        users_api = FakeUsersApi.new(nil)
        lookup(users_api)
        day_ago = Time.now - (24 * 60 * 60) - 1
        File.utime(day_ago, day_ago, marker)

        lookup(users_api)

        assert_equal 2, users_api.calls
      end
    end

    def test_a_miss_dated_in_the_future_is_asked_again
      with_temp_config do
        users_api = FakeUsersApi.new(nil)
        lookup(users_api)
        ahead = Time.now + (2 * 24 * 60 * 60)
        File.utime(ahead, ahead, marker)

        lookup(users_api)

        assert_equal 2, users_api.calls
      end
    end

    def test_a_photo_found_later_clears_the_marker
      with_temp_config do
        lookup(FakeUsersApi.new(nil))
        Teems::Services::AvatarCache.new.fetch(FakeUsersApi.new(JPEG_PHOTO), USER, refresh: true)

        refute File.exist?(marker)
        assert_match(%r{\Adata:image/jpeg;base64,}, lookup(FakeUsersApi.new(nil)))
      end
    end

    def test_an_api_error_leaves_no_marker
      with_temp_config do
        users_api = FakeUsersApi.new(nil)
        users_api.define_singleton_method(:photo) { |*, **| raise Teems::ApiError, 'down' }

        assert_nil lookup(users_api)
        refute File.exist?(marker)
      end
    end

    def test_a_photo_too_large_to_download_leaves_a_marker
      with_temp_config do
        users_api = too_large_api

        assert_nil lookup(users_api)
        assert_nil Teems::Services::DeckAvatars.new(Teems::Services::AvatarCache.new, users_api).data_uri(USER)
        assert_equal 1, users_api.calls
        assert_equal 0, File.size(marker)
      end
    end
  end
end
