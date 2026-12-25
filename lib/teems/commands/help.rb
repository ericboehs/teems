# frozen_string_literal: true

module Teems
  module Commands
    COMMAND_DESCRIPTIONS = [
      ['activity', 'Show activity feed (mentions, reactions, calendar)'],
      ['auth', 'Authenticate with Teams'],
      ['cal', 'List calendar events and view details'],
      ['channels', 'List joined teams and channels'],
      ['chats', 'List recent chats'],
      ['meet', 'Start a Teams meeting and print its join link'],
      ['meeting', 'View meeting details, chat, transcripts, and recordings'],
      ['transcripts', 'Sync saved meeting transcripts to this machine'],
      ['messages', 'Read messages from a channel or chat'],
      ['send', 'Post a message to a chat or channel'],
      ['react', 'Add or remove a reaction on a message'],
      ['mail', 'Outlook mail: list, read, search, sync, triage, send, reply'],
      ['sync', 'Sync chat history locally'],
      ['who', "Look up a user's profile"],
      ['avatar', "Fetch and cache a user's avatar photo"],
      ['org', 'Show org chart for a user'],
      ['ooo', 'Manage out-of-office status'],
      ['status', 'View and manage your presence status']
    ].freeze

    # Displays help information for commands
    class Help < Base
      def execute
        topic = positional_args.first

        if topic
          show_command_help(topic)
        else
          show_general_help
        end

        0
      end

      private

      def show_general_help
        puts build_header
        puts build_commands_section
        puts build_options_section
        puts build_examples_section
        puts "Run #{output.cyan('teems <command> --help')} for command-specific help."
      end

      def build_header
        <<~HEADER
          #{output.bold('teems')} - Microsoft Teams CLI v#{VERSION}

          #{output.bold('USAGE:')}
            teems <command> [options]
        HEADER
      end

      def build_commands_section
        lines = command_descriptions.map { |name, desc| "    #{output.cyan(name.ljust(12))} #{desc}" }
        "#{output.bold('COMMANDS:')}\n#{lines.join("\n")}\n\n"
      end

      def command_descriptions = COMMAND_DESCRIPTIONS

      def build_options_section
        <<~OPTIONS
          #{output.bold('GLOBAL OPTIONS:')}
            -n, --limit N          Number of items to show (default: 20)
            -v, --verbose          Show debug output
            -q, --quiet            Suppress output
            --json                 Output as JSON (where supported)
            --no-interactive       Never sign in interactively (also TEEMS_NO_INTERACTIVE=1)
            -h, --help             Show help

          #{output.bold('EXIT CODES:')}
            0 success, 1 error, 3 sign-in needed (no-interactive mode only), 130 interrupted
        OPTIONS
      end

      def build_examples_section
        <<~EXAMPLES
          #{output.bold('EXAMPLES:')}
            teems auth login               Authenticate via Safari
            teems auth status              Show authentication status
            teems cal                      List today's calendar events
            teems cal tomorrow             Show tomorrow's events
            teems cal --week               Show this week's events
            teems cal show 3               View details for event #3
            teems cal accept 3             Accept event #3
            teems cal create "Standup" --start "tomorrow 09:00"
            teems cal delete 3             Delete event #3
            teems channels                 List all channels
            teems chats                    List recent chats
            teems chats --unread --deck    Unread chats as a triage-deck spec (JSON)
            teems messages <channel-id>    Read messages from a channel
            teems send "Project" "Done!"   Post to a chat (shows it and asks first)
            teems react <chat> <msg> like  React to a message
            teems transcripts sync         Download recent meeting transcripts
            teems mail list --unread       Unread messages in the Inbox
            teems mail list --unread --deck  Unread mail as a triage-deck spec (JSON)
            teems mail read 3f9a2c1b4d6e7809      Read a message from the list
            teems mail reply 3f9a2c1b4d6e7809 Hi  Reply (shows it and asks first)
            teems who                      Show your profile
            teems who john                 Search for a user
            teems avatar                   Your own avatar photo
            teems avatar john --data-uri   Avatar for "john" as a data: URI
            teems org                      Show your org chart
            teems org john --depth 1       Org chart for "john"
        EXAMPLES
      end

      def show_command_help(topic)
        command_class = CLI::COMMANDS[topic]
        command_class ? execute_help_for(command_class) : unknown_command_help(topic)
      end

      def execute_help_for(command_class)
        command_class.new(['--help'], runner: Runner.new(output: output)).execute
      end

      def unknown_command_help(topic)
        error("Unknown command: #{topic}")
        puts "\nAvailable commands: #{CLI::COMMANDS.keys.join(', ')}"
      end
    end
  end
end
