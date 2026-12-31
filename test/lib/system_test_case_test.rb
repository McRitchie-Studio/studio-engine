# frozen_string_literal: true

require "bundler/setup"
require "minitest/autorun"
require "active_support"
require "active_support/test_case"
require_relative "../../lib/studio/system_test_case"

# [unit] Studio::SystemTestCase's hooks and its customization API, with no
# browser: a fake page records what each hook asks of the browser. The real
# Chrome run is test/system/system_test_case_browser_test.rb.
class SystemTestCaseTest < Minitest::Test
  # A stand-in for Selenium's browser: it records every call a hook makes.
  class FakeBrowser
    attr_reader :calls

    def initialize(calls)
      @calls = calls
    end

    def manage = self
    def window = self
    def resize_to(*size) = calls << [:resize_to, size]
    def execute_cdp(command, **params) = calls << [:execute_cdp, command, params]
  end

  FakeDriver = Struct.new(:browser)
  FakePage = Struct.new(:driver)

  # A host's base: the fake page in place of Capybara's. Each test builds its own
  # subclass so a class-level setting never leaks between tests.
  def host_class(&body)
    klass = Class.new(Studio::SystemTestCase) do
      attr_accessor :calls

      def page = FakePage.new(FakeDriver.new(FakeBrowser.new(calls)))
      def evaluate_script(_script) = 390
      def test_nothing; end
    end
    klass.class_eval(&body) if body
    klass
  end

  # Runs one test's setup and teardown callbacks and returns the browser calls.
  def run_hooks(klass)
    test = klass.new("test_nothing")
    test.calls = []
    test.run_callbacks(:setup)
    yield test if block_given?
    test.run_callbacks(:teardown)
    test.calls
  end

  RESET = [:resize_to, [1400, 1000]].freeze
  CLEAR_METRICS = [:execute_cdp, "Emulation.clearDeviceMetricsOverride", {}].freeze
  CLEAR_MEDIA = [:execute_cdp, "Emulation.setEmulatedMedia", { media: "", features: [] }].freeze

  def test_each_hook_runs_by_default
    calls = run_hooks(host_class)

    assert_equal [RESET, CLEAR_METRICS, CLEAR_MEDIA], calls
  end

  def test_skipping_reset_window_disables_only_that_hook
    klass = nil
    assert_output(nil, /skips the reset_window hook: this suite sizes its own window/) do
      klass = host_class { skip_harness_hook :reset_window, reason: "this suite sizes its own window" }
    end

    assert_equal [CLEAR_METRICS, CLEAR_MEDIA], run_hooks(klass)
    assert_restores_script_timeout klass, true
  end

  def test_skipping_clear_emulation_disables_only_that_hook
    klass = nil
    assert_output(nil, /skips the clear_emulation hook/) do
      klass = host_class { skip_harness_hook :clear_emulation, reason: "no phone tests" }
    end

    assert_equal [RESET], run_hooks(klass)
    assert_restores_script_timeout klass, true
  end

  def test_skipping_restore_script_timeout_disables_only_that_hook
    klass = nil
    assert_output(nil, /skips the restore_script_timeout hook/) do
      klass = host_class { skip_harness_hook :restore_script_timeout, reason: "measuring the raw driver" }
    end

    assert_restores_script_timeout klass, false
    assert_equal [RESET, CLEAR_METRICS, CLEAR_MEDIA], run_hooks(klass)
  end

  def test_an_opt_out_stays_on_its_own_class
    klass = nil
    assert_output(nil, /skips/) { klass = host_class { skip_harness_hook :reset_window, reason: "own size" } }

    assert klass.harness_hook?(:clear_emulation)
    refute klass.harness_hook?(:reset_window)
    refute Class.new(klass).harness_hook?(:reset_window), "a subclass inherits the opt-out"
    assert Studio::SystemTestCase.harness_hook?(:reset_window), "the base keeps the hook"
    assert host_class.harness_hook?(:reset_window), "a sibling keeps the hook"
  end

  def test_an_unknown_hook_name_is_refused
    error = assert_raises(ArgumentError) { host_class { skip_harness_hook :reset_windows, reason: "typo" } }

    assert_match(/unknown harness hook :reset_windows/, error.message)
    assert_match(/:reset_window, :restore_script_timeout, :clear_emulation/, error.message)
  end

  def test_an_opt_out_needs_a_reason
    assert_raises(ArgumentError) { host_class { skip_harness_hook :reset_window, reason: " " } }
  end

  def test_the_app_setup_runs_after_the_base_and_its_teardown_before
    klass = host_class do
      setup { calls << :app_setup }
      teardown { calls << :app_teardown }
    end

    assert_equal [RESET, :app_setup, :app_teardown, CLEAR_METRICS, CLEAR_MEDIA], run_hooks(klass)
  end

  def test_app_helpers_mix_in_beside_the_base_helpers
    helpers = Module.new { def sign_in_as(name) = calls << [:sign_in, name] }
    klass = host_class { include helpers }

    calls = run_hooks(klass) { |test| test.sign_in_as("pat") }

    assert_equal [RESET, [:sign_in, "pat"], CLEAR_METRICS, CLEAR_MEDIA], calls
  end

  def test_driven_by_sets_the_reset_size_and_the_read_timeout
    klass = host_class { driven_by :selenium, using: :headless_chrome, screen_size: [1280, 900] }

    assert_equal [1280, 900], klass.desktop_size
    assert_equal [[:resize_to, [1280, 900]], CLEAR_METRICS, CLEAR_MEDIA], run_hooks(klass)
    assert_equal({ timeout: 180 }, klass.driver.instance_variable_get(:@options))
    assert_equal [1400, 1000], Studio::SystemTestCase.desktop_size, "the base keeps its size"
  end

  def test_the_base_driver_has_the_long_read_timeout
    assert_equal({ timeout: Studio::SystemTestCase::DEFAULT_READ_TIMEOUT },
                 Studio::SystemTestCase.driver.instance_variable_get(:@options))
    assert_equal 180, Studio::SystemTestCase::DEFAULT_READ_TIMEOUT
  end

  def test_an_app_may_name_its_own_read_timeout
    klass = host_class { driven_by :selenium, options: { timeout: 240, url: "http://grid:4444" } }

    assert_equal({ timeout: 240, url: "http://grid:4444" }, klass.driver.instance_variable_get(:@options))
  end

  def chrome_args(klass)
    browser = klass.driver.instance_variable_get(:@browser)
    browser.configure(&klass.driver.instance_variable_get(:@capabilities))
    browser.options.args
  end

  def test_the_base_chrome_launches_with_the_back_forward_cache_off
    assert_includes chrome_args(Studio::SystemTestCase), "--disable-features=BackForwardCache"
    assert_equal "--disable-features=BackForwardCache", Studio::SystemTestCase::NO_BACK_FORWARD_CACHE
  end

  # Chrome honours only its last --disable-features switch: an app's own list
  # must not switch the cache back on, nor ours drop the app's.
  def test_an_apps_own_disabled_features_are_folded_into_one_switch
    klass = host_class do
      driven_by(:selenium, using: :headless_chrome) do |options|
        options.add_argument("--disable-features=Translate,BackForwardCache")
        options.add_argument("--lang=en")
      end
    end

    args = chrome_args(klass)
    assert_equal ["--disable-features=Translate,BackForwardCache"], args.grep(/\A--disable-features=/)
    assert_includes args, "--lang=en", "the app's own arguments are kept"
  end

  def test_a_browser_that_is_not_chrome_gets_no_chrome_switch
    klass = host_class { driven_by :selenium, using: :headless_firefox }

    assert_nil klass.driver.instance_variable_get(:@capabilities)
  end

  def test_a_non_selenium_driver_gets_no_selenium_options
    klass = host_class { driven_by :rack_test }

    assert_equal({}, klass.driver.instance_variable_get(:@options))
  end

  def test_phone_viewport_uses_the_class_phone_width
    calls = run_hooks(host_class) { |test| test.phone_viewport! }
    narrow = run_hooks(host_class { self.phone_width = 375 }) { |test| test.phone_viewport! }

    assert_includes calls, [:execute_cdp, "Emulation.setDeviceMetricsOverride",
                            { width: 390, height: 844, deviceScaleFactor: 1, mobile: true }]
    assert_includes narrow, [:execute_cdp, "Emulation.setDeviceMetricsOverride",
                             { width: 375, height: 844, deviceScaleFactor: 1, mobile: true }]
    assert_equal 390, Studio::SystemTestCase.phone_width, "the base keeps its width"
  end

  def test_assert_viewport_width_reads_client_width
    test = host_class.new("test_nothing")

    test.assert_viewport_width
    assert_raises(Minitest::Assertion) { test.assert_viewport_width(375) }
  end

  def test_the_browser_hooks_stand_down_without_a_browser_window
    klass = host_class { def page = FakePage.new(FakeDriver.new(Object.new)) }

    assert_equal [], run_hooks(klass)
  end

  # The driver prepend: a fake driver whose evaluate_async_script lowers the
  # script timeout to 2s the way Capybara 3.40.0 does.
  class LoweringDriver
    Timeouts = Struct.new(:script_timeout)

    def initialize = @timeouts = Timeouts.new(30)
    def browser = self
    def manage = self
    def timeouts = @timeouts

    def evaluate_async_script(_script, *_args)
      @timeouts.script_timeout = 2
      :result
    end

    prepend Studio::SystemTestCase::RestoresScriptTimeout
  end

  def test_the_prepend_sits_on_capybaras_selenium_driver
    assert_includes Capybara::Selenium::Driver.ancestors, Studio::SystemTestCase::RestoresScriptTimeout
  end

  def test_the_restore_is_on_outside_a_studio_test
    Thread.current[Studio::SystemTestCase::SCRIPT_TIMEOUT_KEY] = nil
    driver = LoweringDriver.new

    assert_equal :result, driver.evaluate_async_script("x")
    assert_equal 30, driver.timeouts.script_timeout
  end

  # The reset prepend: a real Capybara Selenium driver extended with Capybara's
  # Chrome specialization, on a stub browser that records each CDP command.
  # Capybara 3.40.0's reset! ends with clearDataForOrigin origin: "*", which
  # Chrome 158 refuses; the prepend must name the app's origin instead.
  class StubChrome
    Navigate = Struct.new(:browser) do
      def to(url) = browser.url = url
    end

    attr_accessor :url
    attr_reader :cdp

    def initialize = (@cdp = []) && (@url = "about:blank")
    def navigate = Navigate.new(self)
    def current_url = url
    def window_handles = ["main"]
    def window_handle = "main"
    def switch_to = self
    def window(_handle) = nil
    def capabilities = { "chrome" => { "chromedriverVersion" => "158.0.8127.37 (x)" } }
    def find_element(*) = Struct.new(:text).new("")
    def execute_cdp(command, **params) = cdp << [command, params]
    # The specialization's extended hook reads the bridge; this one already
    # has both features it would patch in.
    def bridge = self
    def log(*) = []
    def commands(*) = true
  end

  def chrome_driver(browser = StubChrome.new)
    driver = Capybara::Selenium::Driver.new(nil, browser: :chrome)
    driver.instance_variable_set(:@browser, browser)
    driver.extend(Capybara::Selenium::Driver::ChromeDriver)
    def driver.wait_for_empty_page(_timer) = nil
    [driver, browser]
  end

  def storage_clears(browser)
    browser.cdp.select { |command, _| command == "Storage.clearDataForOrigin" }.map { |_, params| params }
  end

  def test_the_reset_prepend_sits_on_the_chrome_and_edge_specializations
    [Capybara::Selenium::Driver::ChromeDriver, Capybara::Selenium::Driver::EdgeDriver].each do |spec|
      assert_includes spec.ancestors, Studio::SystemTestCase::ClearsStorageByOrigin
    end
  end

  def test_reset_clears_storage_for_the_app_origin_never_star
    driver, browser = chrome_driver
    driver.visit("http://127.0.0.1:51427/")
    browser.url = "data:text/html,<p>left the app</p>"

    driver.reset!

    clears = storage_clears(browser)
    assert_equal [{ origin: "http://127.0.0.1:51427", storageTypes: "cookies,local_storage" }], clears
    refute(clears.any? { |params| params[:origin] == "*" }, "Chrome 158 refuses origin '*'")
    assert_includes browser.cdp, ["Network.clearBrowserCookies", {}], "cookies still clear for every origin"
  end

  def test_reset_names_each_origin_once_and_forgets_them_after
    driver, browser = chrome_driver
    driver.visit("http://127.0.0.1:51427/a")
    driver.visit("http://127.0.0.1:51427/b")
    driver.visit("https://pay.example.test/checkout")

    driver.reset!
    assert_equal %w[http://127.0.0.1:51427 https://pay.example.test], storage_clears(browser).map { |p| p[:origin] }

    browser.cdp.clear
    driver.reset!
    assert_equal [], storage_clears(browser), "the next reset starts from no origins"
  end

  def test_reset_names_the_page_it_is_on_and_the_app_host
    previous = Capybara.app_host
    Capybara.app_host = "http://app.lvh.me:3100"
    driver, browser = chrome_driver
    browser.url = "http://127.0.0.1:60000/landed?after=redirect"

    driver.reset!

    assert_equal %w[http://127.0.0.1:60000 http://app.lvh.me:3100], storage_clears(browser).map { |p| p[:origin] }
  ensure
    Capybara.app_host = previous
  end

  def test_other_cdp_commands_pass_through_untouched
    driver, browser = chrome_driver
    driver.send(:execute_cdp, "Storage.clearDataForOrigin", origin: "http://x.test", storageTypes: "cookies")
    driver.send(:execute_cdp, "Emulation.clearDeviceMetricsOverride")

    assert_equal [["Storage.clearDataForOrigin", { origin: "http://x.test", storageTypes: "cookies" }],
                  ["Emulation.clearDeviceMetricsOverride", {}]], browser.cdp
  end

  def test_origin_of_keeps_only_http_origins
    origin_of = Studio::SystemTestCase::ClearsStorageByOrigin.method(:origin_of)

    assert_equal "http://127.0.0.1:4567", origin_of.call("http://127.0.0.1:4567/path?q=1")
    assert_equal "https://example.test", origin_of.call("https://example.test:443/")
    assert_nil origin_of.call("about:blank")
    assert_nil origin_of.call("data:text/html,<p>x</p>")
    assert_nil origin_of.call("/relative")
    assert_nil origin_of.call(nil)
    assert_nil origin_of.call("http://bad host/")
  end

  private

  # Runs setup, then an async script on the lowering driver, and reports
  # whether the 30s timeout came back.
  def assert_restores_script_timeout(klass, expected)
    test = klass.new("test_nothing")
    test.calls = []
    test.run_callbacks(:setup)
    driver = LoweringDriver.new
    driver.evaluate_async_script("x")

    assert_equal(expected ? 30 : 2, driver.timeouts.script_timeout)
  ensure
    test.run_callbacks(:teardown)
    assert_nil Thread.current[Studio::SystemTestCase::SCRIPT_TIMEOUT_KEY], "teardown clears the switch"
  end
end
