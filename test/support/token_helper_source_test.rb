# frozen_string_literal: true

require 'test_helper'

# Static checks of support/token_helper.swift. The helper is never compiled or run by the
# suite (it reaches Microsoft); `swiftc -typecheck` is a separate gate. These pin the
# behaviour the Ruby side relies on.
class TokenHelperSourceTest < Minitest::Test
  SOURCE = File.read(File.expand_path('../../support/token_helper.swift', __dir__))

  def test_uses_a_fixed_named_data_store
    assert_includes SOURCE, 'WKWebsiteDataStore(forIdentifier: HELPER_STORE_ID)'
    assert_includes SOURCE, 'let HELPER_STORE_ID = UUID(uuidString: "3B0C1F7A-6E2D-4C8B-9A51-7E35D2B4C0A1")!'
    assert_includes SOURCE, 'config.websiteDataStore = helperDataStore()'
  end

  def test_parses_both_new_modes
    assert_includes SOURCE, "case \"--interactive\":\n        mode = .interactive"
    assert_includes SOURCE, "case \"--silent\":\n        mode = .silent"
  end

  def test_silent_mode_sends_prompt_none_and_exits_four
    assert_includes SOURCE,
                    "if mode == .silent {\n            items.append(URLQueryItem(name: \"prompt\", value: \"none\"))"
    assert_includes SOURCE, 'printJSON(["error": "login_required", "aadsts": aadsts ?? ""])'
    assert_match(/"login_required", "aadsts": aadsts \?\? ""\]\)\n\s+exit\(4\)/, SOURCE)
    assert_includes SOURCE, '["login_required", "interaction_required", "consent_required"]'
  end

  def test_interactive_window_and_cancel
    assert_includes SOURCE, 'window.title = "teems sign-in"'
    assert_includes SOURCE, 'app.setActivationPolicy(.regular)'
    assert_match(/func windowWillClose.*?printJSON\(\["error": "cancelled"\]\)\n\s+exit\(1\)/m, SOURCE)
    assert_match(/case \.interactive:\n.*\n\s+autoClickKMSI\(onlyOnKMSIPage: true\)/, SOURCE)
    assert_includes SOURCE, "if (\\(onlyOnKMSIPage) && !kmsi) { return null; }"
  end

  def test_timeouts_match_the_ruby_side
    assert_includes SOURCE, 'self == .interactive ? max(seconds, 300) : seconds'
    assert_includes SOURCE, 'case .interactive: return 600'
    assert_includes SOURCE, 'case .silent: return 20'
    assert_equal({ silent: 20, interactive: 600 }, Teems::Services::TokenExtractor::HELPER_MODE_TIMEOUTS)
  end
end
