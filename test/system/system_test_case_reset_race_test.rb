# frozen_string_literal: true

# [system] A request still in flight when a test ends must not set its cookie
# in the next test. Capybara's reset! leaves the page for about:blank, clears
# the cookies, then waits for the server to answer what is pending. With
# Chrome's back/forward cache on, the page it left is kept alive with its
# request, and the late answer sets the cookie again AFTER the clear: the next
# test starts with the last test's session (commercial-welding CI run
# 52827736399, 2026-12-30). Studio::SystemTestCase launches Chrome with the
# cache off, so the page is destroyed at the reset and its request is cancelled.
#
# The held endpoint is a Rack app in front of the dummy: it answers a second
# after it is asked, with a Set-Cookie. Its own process, like every file in
# bin/release-check.
require "bundler/setup"

ENV["RAILS_ENV"] ||= "test"
require_relative "../dummy/config/environment"

require "minitest/autorun"
require "studio/system_test_case"

Studio::SystemTestCase.start_application
Capybara.raise_server_errors = false

module HeldRequest
  PATH = "/held-past-reset"
  COOKIE = "studio_held"
  SECONDS = 1
  ARRIVED = Queue.new

  APP = lambda do |_env|
    ARRIVED << true
    sleep SECONDS
    [200, { "content-type" => "text/plain", "set-cookie" => "#{COOKIE}=1; path=/" }, ["held"]]
  end
end

dummy = Capybara.app
Capybara.app = Rack::Builder.new do
  map(HeldRequest::PATH) { run HeldRequest::APP }
  run dummy
end

class SystemTestCaseResetRaceTest < Studio::SystemTestCase
  def cookie_names = page.driver.browser.manage.all_cookies.map { |cookie| cookie[:name] }

  def test_the_held_endpoint_sets_its_cookie_when_nothing_resets
    visit "/"
    execute_script("fetch('#{HeldRequest::PATH}')")
    assert HeldRequest::ARRIVED.pop(timeout: 5)

    assert_includes wait_for_cookie, HeldRequest::COOKIE, "the control: an answered request does set the cookie"
  end

  def test_a_request_in_flight_at_the_reset_sets_no_cookie_in_the_next_test
    visit "/"
    execute_script("fetch('#{HeldRequest::PATH}')")
    assert HeldRequest::ARRIVED.pop(timeout: 5), "the request reached the server and is held there"

    # What runs between two tests. It returns once the server has answered the
    # held request (Capybara waits for pending requests).
    Capybara.current_session.reset!

    visit "/"
    sleep 0.5 # an answer that outlived the reset has had time to set its cookie
    refute_includes cookie_names, HeldRequest::COOKIE, "the reset left the last test's cookie behind"
  end

  private

  def wait_for_cookie
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + HeldRequest::SECONDS + 3
    sleep 0.05 until cookie_names.include?(HeldRequest::COOKIE) || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    cookie_names
  end
end
