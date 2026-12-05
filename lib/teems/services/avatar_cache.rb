# frozen_string_literal: true

module Teems
  module Services
    # Local on-disk cache of user avatar photos (~/.cache/teems/avatars/). Fetches
    # via a Users API wrapper, writes atomically, and keeps at most one file per user.
    class AvatarCache
      MAX_BYTES = 256 * 1024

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
      def fetch(users_api, user_id, refresh: false, size: '48x48')
        unless refresh
          existing = cached_path(user_id)
          return existing if existing
        end

        photo = users_api.photo(user_id, size: size)
        photo && store(user_id, photo[:bytes], photo[:content_type])
      end

      # Existing, non-empty, non-symlink cache file for key, or nil
      def cached_path(key)
        safe = safe_key(key)
        return nil unless safe

        EXTENSIONS.each_value do |ext|
          path = avatar_path(safe, ext)
          return path if valid_cached_file?(path)
        end
        nil
      end

      # :reek:UtilityFunction (pure and easy to test standalone)
      def data_uri(path)
        mime = MIME_TYPES[File.extname(path).delete_prefix('.')] || 'application/octet-stream'
        "data:#{mime};base64,#{[File.binread(path)].pack('m0')}"
      end

      private

      def store(user_id, bytes, content_type)
        ext = EXTENSIONS[content_type]
        return nil unless ext && bytes.bytesize <= MAX_BYTES

        safe = safe_key(user_id)
        return nil unless safe

        remove_stale(safe, ext)
        path = avatar_path(safe, ext)
        write_atomic(path, bytes)
        path
      end

      def remove_stale(safe, keep_ext)
        (EXTENSIONS.values - [keep_ext]).each { |ext| FileUtils.rm_f(avatar_path(safe, ext)) }
      end

      def write_atomic(path, bytes)
        FileUtils.mkdir_p(avatars_dir, mode: 0o700)
        temp = "#{path}.tmp.#{Process.pid}"
        File.open(temp, File::WRONLY | File::CREAT | File::TRUNC, 0o600) { |file| file.write(bytes) }
        File.rename(temp, path)
        File.chmod(0o600, path)
      ensure
        File.delete(temp) if temp && File.exist?(temp)
      end

      def valid_cached_file?(path)
        File.file?(path) && !File.symlink?(path) && File.size(path).positive?
      end

      def avatar_path(safe, ext) = File.join(avatars_dir, "avatar-#{safe}.#{ext}")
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
