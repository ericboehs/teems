# frozen_string_literal: true

module Teems
  module Commands
    # What `teems send`, `teems react`, and the sending side of `teems mail` share: a body given
    # inline or on stdin, and the rule that anything leaving teems is previewed and confirmed
    # first (or passed --yes), while --dry-run previews it and writes nothing.
    module Composing
      include Confirmation

      private

      # The body from the command line or, with --stdin, standard input; it must not be blank
      def compose_body(inline)
        optional_body(inline).tap { |text| raise Error, 'Message body is empty' if text.strip.empty? }
      end

      # The same, but blank is allowed (a draft, or a forward without a comment)
      def optional_body(inline)
        return inline.to_s unless @options[:stdin]
        raise Error, 'Give the body inline or with --stdin, not both' if inline

        $stdin.read.to_s.chomp
      end

      # Checked before anything is resolved, previewed, or written: with nobody to ask (no
      # terminal, or stdin already used for --stdin) only --yes goes ahead
      def check_confirmable(action)
        return if @options[:yes] || @options[:dry_run]

        reason = confirm_blocker or return
        raise Error, "#{action} needs --yes #{reason} (or --dry-run to preview it)"
      end

      def confirm_blocker
        return 'in --no-interactive mode' if runner.no_interactive?
        return 'when the body comes from --stdin' if @options[:stdin]

        'without a terminal' unless $stdin.tty?
      end

      # The preview goes to stderr with the question, so stdout keeps only the result
      def previewed_and_confirmed?(lines, question)
        output.prompt("#{lines.join("\n")}\n")
        confirm?(question, refusal: "#{question} needs --yes without a terminal")
      end

      # --dry-run: the preview (or JSON) on stdout, nothing written
      def dry_run_result(lines, json)
        if @options[:json]
          output_json(json.merge(dry_run: true))
        else
          lines.each { |line| output.puts(line) }
          output.note('Dry run; nothing was sent or changed')
        end
        0
      end

      # [label, value] rows (nil values left out) as aligned lines, then the body indented below
      def preview_lines(rows, body_label:, body:)
        [*aligned(rows.select(&:last)), "#{body_label}:", *indented(body)]
      end

      def aligned(rows)
        labelled = rows.to_h
        width = labelled.keys.map(&:length).max.to_i + 2
        labelled.map { |label, value| "#{label}:".ljust(width) + value.to_s }
      end

      def indented(text)
        lines = text.to_s.lines(chomp: true)
        lines.empty? ? ['  (empty)'] : lines.map { |line| "  #{line}" }
      end
    end
  end
end
