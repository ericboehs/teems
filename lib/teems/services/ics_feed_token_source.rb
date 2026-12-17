# frozen_string_literal: true

module Teems
  module Services
    # Where `cal serve`'s --token can come from besides a literal --token VALUE argument
    # (visible to anyone who can run `ps` or read a launchd plist): a file, or this
    # environment variable, used only when neither --token nor --token-file is given.
    module IcsFeedTokenSource
      ENV_VAR = 'TEEMS_ICS_TOKEN'

      # The first line, trimmed; an empty one is an error, not the guessable /calendar-.ics
      def self.from_file(path)
        token = File.foreach(path.to_s).first.to_s.strip
        raise ArgumentError, "#{path} is empty" if token.empty?

        token
      end

      def self.from_env
        value = ENV.fetch(ENV_VAR, '').strip
        value.empty? ? nil : value
      end
    end
  end
end
