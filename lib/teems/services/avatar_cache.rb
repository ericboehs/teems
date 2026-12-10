# frozen_string_literal: true

require 'securerandom'

module Teems
  module Services
    # Local on-disk cache of user avatar photos (~/.cache/teems/avatars/). Fetches
    # via a Users API wrapper, writes atomically, and keeps at most one file per user.
    class AvatarCache
      MAX_BYTES = 256 * 1024
      DEFAULT_SIZE = '48x48'
      MISS_TTL = 24 * 60 * 60

      EXTENSIONS = {
        'image/jpeg' => 'jpg', 'image/png' => 'png',
        'image/webp' => 'webp', 'image/gif' => 'gif'
      }.freeze

      MIME_TYPES = EXTENSIONS.invert.freeze

      def initialize(paths: Support::XdgPaths.new)
        @paths = paths
      end

      # Local path to a user's cached photo, fetching it first unless already cached.
      # nil if the user cannot be found or has no photo.
      # :reek:BooleanParameter :reek:ControlParameter :reek:LongParameterList
      def fetch(users_api, user_id, refresh: false, size: DEFAULT_SIZE)
        unless refresh
          existing = cached_path(user_id, size: size)
          return existing if existing
        end

        photo = users_api.photo(user_id, size: size)
        photo && store(user_id, photo[:bytes], photo[:content_type], size: size)
      end

      # Existing, non-empty, non-symlink cache file for key, or nil. size matches the default
      # (48x48) cache key so external callers that never pass a size keep finding files that
      # were written before --size existed.
      def cached_path(key, size: DEFAULT_SIZE)
        safe = safe_key(key)
        return nil unless safe

        EXTENSIONS.each_value do |ext|
          path = avatar_path(safe, ext, size: size)
          return path if valid_cached_file?(path)
        end
        nil
      end

      # Like fetch, but a user with no photo, or one too large to download, leaves an
      # avatar-<key>.none marker and is not asked again until it is MISS_TTL old
      def fetch_unless_missing(users_api, key, size: DEFAULT_SIZE)
        safe = safe_key(key)
        marker = safe && avatar_path(safe, 'none', size: size)
        return nil if !marker || recent_marker?(marker)

        path = fetch_or_nil_if_too_large(users_api, key, size)
        write_atomic(marker, '') unless path
        path
      end

      # :reek:UtilityFunction (pure and easy to test standalone)
      def data_uri(path)
        mime = MIME_TYPES[File.extname(path).delete_prefix('.')] || 'application/octet-stream'
        "data:#{mime};base64,#{[File.binread(path)].pack('m0')}"
      end

      private

      def fetch_or_nil_if_too_large(users_api, key, size)
        fetch(users_api, key, size: size)
      rescue ApiError => e
        raise unless e.too_large?
      end

      # :reek:LongParameterList
      def store(user_id, bytes, content_type, size:)
        mime = content_type.to_s.split(';', 2).first.to_s.strip.downcase
        ext = EXTENSIONS[mime]
        return nil unless ext && bytes.bytesize <= MAX_BYTES && ImageSignature.extension_for(bytes) == ext

        safe = safe_key(user_id)
        return nil unless safe

        path = avatar_path(safe, ext, size: size)
        write_atomic(path, bytes)
        remove_stale(safe, ext, size: size)
        FileUtils.rm_f(avatar_path(safe, 'none', size: size))
        path
      end

      def remove_stale(safe, keep_ext, size:)
        (EXTENSIONS.values - [keep_ext]).each { |ext| FileUtils.rm_f(avatar_path(safe, ext, size: size)) }
      end

      def write_atomic(path, bytes)
        prepare_avatars_dir
        temp = File.join(avatars_dir, "avatar.tmp.#{SecureRandom.hex(6)}")
        File.open(temp, temp_file_flags, 0o600) { |file| file.write(bytes) }
        File.rename(temp, path)
        File.chmod(0o600, path)
      ensure
        File.delete(temp) if temp && File.exist?(temp)
      end

      def prepare_avatars_dir
        FileUtils.mkdir_p(avatars_dir, mode: 0o700)
        raise Error, "Refusing to use a symlinked avatars directory: #{avatars_dir}" if File.symlink?(avatars_dir)

        File.chmod(0o700, avatars_dir)
      end

      def temp_file_flags
        flags = File::WRONLY | File::CREAT | File::EXCL
        defined?(File::NOFOLLOW) ? flags | File::NOFOLLOW : flags
      end

      def valid_cached_file?(path)
        File.file?(path) && !File.symlink?(path) && File.size(path).positive?
      end

      def avatar_path(safe, ext, size: DEFAULT_SIZE)
        suffix = size == DEFAULT_SIZE ? '' : "-#{size}"
        File.join(avatars_dir, "avatar-#{safe}#{suffix}.#{ext}")
      end

      def recent_marker?(path)
        File.file?(path) && !File.symlink?(path) && (0...MISS_TTL).cover?(Time.now - File.mtime(path))
      end

      def avatars_dir = File.join(@paths.cache_dir, 'avatars')

      # Azure AD UUIDs, emails/UPNs, or 'me' -> a safe deterministic filename fragment.
      # Any character that is not [a-z0-9._-] (notably '/' and '@') becomes '_', which also
      # rules out path traversal; '..' and blank keys are refused outright.
      def safe_key(key)
        normalized = key.to_s.downcase.gsub(/[^a-z0-9._-]/, '_')
        return nil if normalized.empty? || normalized == '..'

        normalized
      end
    end
  end
end
