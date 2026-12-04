# frozen_string_literal: true

require 'json'
require 'fileutils'
require 'time'

module Teems
  module Services
    # Records whether the token helper's own Microsoft session worked on its last
    # --interactive or --silent run, so `auth status --json` can report it offline.
    # Holds no tokens: only the outcome, the AADSTS code of a refusal and a timestamp.
    class HelperSessionMarker
      FILENAME = 'helper_session.json'

      def initialize(paths: Support::XdgPaths.new)
        @path = paths.data_file(FILENAME)
      end

      # true after a successful run, false after a login_required refusal, nil when the
      # helper has never run in these modes (or the marker is unreadable)
      def state
        value = JSON.parse(File.read(@path))['ok']
        [true, false].include?(value) ? value : nil
      rescue SystemCallError, JSON::ParserError, TypeError
        nil
      end

      def record(succeeded, aadsts: nil)
        FileUtils.mkdir_p(File.dirname(@path))
        File.write(@path, JSON.generate(ok: succeeded, aadsts: aadsts, at: Time.now.utc.iso8601))
      rescue SystemCallError
        nil
      end
    end
  end
end
