# frozen_string_literal: true

require 'fileutils'

load File.expand_path('../bin/release', __dir__) unless defined?(TeemsRelease)

# A recording shell and a fake repo for bin/release's step tests: no git, gh, gem or op runs
module ReleaseTestDoubles
  # Records what the release runs and writes; answers the one query it makes (the OTP). A
  # command whose prefix matches fail_on raises, as a real failing git/gem/gh call would
  class RecordingShell
    attr_reader :commands, :envs, :writes, :lines, :notes

    def initialize(otp: '424242', fail_on: nil)
      @otp = otp
      @fail_on = fail_on
      @commands = []
      @envs = []
      @writes = {}
      @lines = []
    end

    def dry_run? = false

    def run(*cmd, secret: nil, env: {}, chdir: nil)
      record(cmd, secret, env)
      raise TeemsRelease::Error, "Failed: #{cmd.join(' ')}" if failing?(cmd)

      side_effects(cmd)
      @chdir = chdir
    end

    def capture(*cmd) = cmd.first == 'op' ? @otp : nil

    def write(path, content) = @writes[path] = content

    def say(line) = @lines << line

    private

    def record(cmd, secret, env)
      redact = ->(arg) { secret && arg == secret ? '[otp]' : arg }
      @commands << cmd.map(&redact)
      @envs << env.transform_values(&redact)
    end

    def failing?(cmd) = @fail_on && cmd.first(@fail_on.size) == @fail_on

    def side_effects(cmd)
      @notes = File.read(cmd.last) if cmd[0..1] == %w[gh release]
      FileUtils.mkdir_p(cmd[-2]) if cmd[0..2] == %w[git worktree add] # so the release cleans it up
    end
  end

  # The repo's state, settable per test; files read back what the release wrote, as on disk
  class FakeRepo
    FILES = {
      'lib/teems/version.rb' => "  VERSION = '0.9.0'\n",
      'Gemfile.lock' => "    teems (0.9.0)\n",
      'CHANGELOG.md' => "# Changelog\n\n## [Unreleased]\n\n- New.\n\n## [0.9.0] - 2026-12-17\n\n- Old.\n"
    }.freeze

    attr_accessor :branch, :clean, :head, :origin_main, :tag_commit_value, :tag_subject_value,
                  :tag_pushed, :release, :published, :current_version, :head_subject, :head_parent

    def initialize(shell)
      @shell = shell
      @branch = 'main'
      @clean = true
      @head = 'abc'
      @origin_main = 'abc'
      @tag_commit_value = nil
      @published = false
      @current_version = '0.9.0'
      @head_subject = ''
      @head_parent = 'abc'
    end

    def fetch = nil
    def clean? = @clean
    def read(path) = @shell.writes.fetch(path) { FILES.fetch(path) }
    def tag_commit(_tag) = @tag_commit_value
    def tag_subject(_tag) = @tag_subject_value
    def tag_pushed?(_tag) = @tag_pushed
    def github_release?(_tag) = @release
    def gem_published?(_version) = @published
  end
end
