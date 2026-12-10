# frozen_string_literal: true

module Teems
  module Formatters
    # The pi-boehsline canvas triage-deck widget spec that `--deck` prints, and the field rules
    # its validator enforces
    module TriageDeck
      MAX_ITEMS = 25
      LIMITS = { title: 300, from: 120, summary: 280, body: 8000, placeholder: 80, avatar: 32_768, url: 2000 }.freeze
      PATTERNS = {
        workspace: /\A[A-Za-z0-9 ._-]{1,40}\z/,
        avatar: %r{\Adata:image/(?:png|jpeg|gif|webp);base64,[A-Za-z0-9+/=]+\z},
        https: %r{\Ahttps://\S+\z}
      }.freeze
      # Quote classes, ditto marks and ornament quotes, fullwidth and small backtick and angles
      QUOTE_LIKE = Regexp.union(
        /[\p{Pi}\p{Pf}\p{Ps}\p{Pe}"\uFF02\uFF07<>`\\]/,
        /[\u2033\u2036\u05F4\u3003\u02DD\u275D\u275E\u{1F676}-\u{1F678}\uFF40\uFF1C\uFF1E\uFE64\uFE65]/
      )
      BREAKS = /[[:space:]\p{Cc}\u202A-\u202E\u2066-\u2069\u2028\u2029]+/

      module_function

      def spec(title, items) = { type: 'triage-deck', title: title, items: items.first(MAX_ITEMS) }

      def item_id(source, *native_ids) = "#{source}-#{Digest::SHA256.hexdigest(native_ids.join("\n"))[0, 12]}"

      def workspace(name) = checked(name.to_s.strip, :workspace)

      def one_line(text, max) = text.to_s.gsub(BREAKS, ' ').strip[0, max].rstrip

      def title(text) = one_line(text, LIMITS[:title])

      def from(name) = one_line(name, LIMITS[:from])

      # A sender-controlled title for a prompt: one line, at most max characters inside double
      # quotes, with no quote-like characters, brackets, backticks or braces to break out of the
      # quotes or the {text} slot
      def quoted(text, max = 80) = %("#{one_line(text.to_s.gsub(QUOTE_LIKE, '').gsub(/\p{Cf}/, ' '), max)}")

      def summary(text) = one_line(text, LIMITS[:summary])

      def body(lines) = lines.join("\n")[0, LIMITS[:body]]

      def avatar(data) = checked(data.to_s, :avatar)

      def https(url) = checked(url.to_s, :https, :url)

      def checked(value, pattern, limit = pattern)
        size = value.length
        value if size <= LIMITS.fetch(limit, size) && PATTERNS[pattern].match?(value)
      end

      def reply(title, draft_prompt, send_prompt)
        { placeholder: "Reply to #{quoted(title, LIMITS[:placeholder] - 11)}",
          draftPrompt: draft_prompt, sendPrompt: send_prompt }
      end

      def compact(item) = item.reject { |_key, value| value.to_s.empty? }
    end
  end
end
