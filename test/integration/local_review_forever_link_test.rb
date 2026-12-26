# frozen_string_literal: true

require "bundler/setup"

ENV["RAILS_ENV"] ||= "test"
require_relative "../dummy/config/environment"

require "minitest/autorun"
require "active_support/test_case"
require "active_support/testing/time_helpers"
require "action_dispatch"
require "action_dispatch/testing/integration"

ActionDispatch::IntegrationTest.app = Rails.application

# [unit] The FOREVER local review link (task task-magic-link-forever): kind
# local_review, minted by GET /_studio/local_review.json?forever=1. It never
# expires and signs in on every click, so the task board's Local URL card is one
# click in, every time. It is development-only: production refuses to mint it
# AND refuses to redeem it, and a non-loopback request cannot redeem it either.
# Email magic links are untouched: still single-use, still on their TTL.
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table :studio_links, force: true do |t|
    t.string   :token, null: false
    t.string   :kind, null: false
    t.string   :linkable_type
    t.bigint   :linkable_id
    t.json     :metadata
    t.datetime :expires_at
    t.datetime :consumed_at
    t.timestamps
  end
  add_index :studio_links, :token, unique: true

  create_table :users, force: true do |t|
    t.string   :email, null: false
    t.string   :name
    t.string   :role
    t.string   :session_token
    t.datetime :email_verified_at
    t.string   :provider
    t.string   :uid
    t.timestamps
  end
  add_index :users, :email, unique: true

  create_table :error_logs, force: true do |t|
    t.string :slug
    t.text   :message
    t.text   :inspect
    t.text   :backtrace
    t.string :target_type
    t.bigint :target_id
    t.string :parent_type
    t.bigint :parent_id
    t.timestamps
  end
end

class ApplicationController < ActionController::Base
  include Studio::ErrorHandling

  before_action :verify_session_token
end unless defined?(ApplicationController)

unless defined?(User)
  class User < ApplicationRecord
    def admin? = role == "admin"

    def display_name
      name.presence || email.split("@").first
    end
  end
end

class LocalReviewForeverLinkTest < ActionDispatch::IntegrationTest
  include ActiveSupport::Testing::TimeHelpers

  REVIEWER = "reviewer@example.test"
  TARGET = "/dashboard"

  def setup
    Studio::Link.delete_all
    User.delete_all
    @original_role = Studio.local_review_role
    Studio.local_review_role = "admin"
    # Pin the lazy route draw under the test env before any Rails.env flip (see
    # local_review_endpoint_test.rb for the incident).
    Rails.application.routes.url_helpers.login_path
  end

  def teardown
    Studio.local_review_role = @original_role
  end

  # --- minting ---------------------------------------------------------------

  test "[unit] ?forever=1 mints a local_review link with no expiry, and says so" do
    body = mint_forever

    assert_nil body["expires_at"]
    assert_equal "local_review", body["kind"]
    assert_equal true, body["forever"]
    link = Studio::Link.find_by!(token: token_of(body))
    assert_nil link.expires_at
    assert_equal TARGET, link.return_to
    assert_equal REVIEWER, link.email
  end

  test "[unit] the 24-hour answer is unchanged without ?forever, and reads as not forever" do
    get "/_studio/local_review.json", params: { email: REVIEWER, return_to: TARGET }
    body = JSON.parse(response.body)

    assert_equal "magic_link", body["kind"]
    assert_equal false, body["forever"]
    refute_nil body["expires_at"]
  end

  test "[unit] a second forever mint for the same page answers the same link" do
    first = mint_forever["url"]
    second = mint_forever["url"]

    assert_equal first, second, "re-minting a desk's link must not pile up bearer rows"
    assert_equal 1, Studio::Link.where(kind: "local_review").count
  end

  test "[unit] the forever mint keeps the loopback floor" do
    get "/_studio/local_review.json", params: { email: REVIEWER, return_to: TARGET, forever: "1" },
                                      env: { "REMOTE_ADDR" => "203.0.113.7" }

    assert_response :not_found
    assert_equal 0, Studio::Link.count
  end

  test "[unit] a database whose CHECK predates the kind falls back to the 24-hour link" do
    original = Studio::Link.method(:create_local_review_link)
    Studio::Link.define_singleton_method(:create_local_review_link) do |**|
      raise ActiveRecord::CheckViolation, "studio_links_kind_known"
    end
    begin
      body = mint_forever
    ensure
      Studio::Link.define_singleton_method(:create_local_review_link, original)
    end

    assert_equal false, body["forever"]
    assert_equal "magic_link", body["kind"]
    refute_nil body["expires_at"], "the fallback is labelled with its expiry"
  end

  # --- every click signs in ----------------------------------------------------

  test "[unit] the forever link signs in on the first click and again after a sign-out" do
    token = token_of(mint_forever)
    reviewer = User.find_by!(email: REVIEWER)

    get "/l/#{token}"
    assert_response :success, "the GET keeps the Signing you in interstitial"
    assert_nil session[:user_id], "the GET signs no one in (chat previews stay harmless)"

    post "/l/#{token}"
    assert_redirected_to TARGET
    assert_equal reviewer.id, session[:user_id]

    reset! # a new browser, or a sign-out: no session at all

    get "/l/#{token}"
    assert_response :success, "a used forever link still shows the interstitial, not a dead-link bounce"
    post "/l/#{token}"
    assert_redirected_to TARGET
    assert_equal reviewer.id, session[:user_id], "the second click signs in too"
    assert_nil Studio::Link.find_by!(token: token).consumed_at, "the forever link never burns"
  end

  test "[unit] the forever link never expires" do
    token = token_of(mint_forever)

    travel_to(5.years.from_now) do
      post "/l/#{token}"
      assert_redirected_to TARGET
      assert_equal User.find_by!(email: REVIEWER).id, session[:user_id]
    end
  end

  test "[unit] a forever link reached off loopback signs no one in" do
    token = token_of(mint_forever)

    post "/l/#{token}", env: { "REMOTE_ADDR" => "203.0.113.7" }

    assert_nil session[:user_id]
    assert_equal "/login", URI.parse(response.location.to_s).path
  end

  # --- production refuses it ---------------------------------------------------

  test "[unit] production refuses to mint a forever link" do
    in_production do
      assert_raises(Studio::Link::ProductionRefused) do
        Studio::Link.create_local_review_link(email: REVIEWER, return_to: TARGET)
      end
    end
    assert_equal 0, Studio::Link.count
  end

  test "[unit] production refuses to redeem a forever link that reached its database" do
    link = Studio::Link.create_local_review_link(email: REVIEWER, return_to: TARGET)

    in_production do
      refute link.reload.live?, "a forever row is never live in production"
      assert_equal :unknown, link.dead_status
      assert_raises(Studio::Link::InvalidToken) { Studio::Link.consume!(link.token) }
      refute link.burn
      refute Studio.local_tool_enabled?(request_local: true), "the redeem gate is closed too"
    end
    assert link.reload.live?, "and the same row is live again outside production"
  end

  # --- email magic links are unchanged ------------------------------------------

  test "[unit] an email magic link stays single-use on its TTL" do
    link = Studio::Link.create_magic_link(email: REVIEWER, return_to: TARGET)
    User.create!(email: REVIEWER)

    assert_in_delta Studio.magic_link_ttl.from_now.to_f, link.expires_at.to_f, 5
    post "/l/#{link.token}"
    assert_redirected_to TARGET
    refute_nil link.reload.consumed_at

    reset!
    post "/l/#{link.token}"
    assert_nil session[:user_id], "a spent email link signs no one in"
  end

  private

  def mint_forever
    get "/_studio/local_review.json", params: { email: REVIEWER, return_to: TARGET, forever: "1" }
    assert_response :success
    JSON.parse(response.body)
  end

  def token_of(body)
    URI.parse(body["url"]).path.split("/").last
  end

  # Model-level only: a REQUEST under a flipped Rails.env poisons the lazily
  # drawn route set (see local_review_endpoint_test.rb).
  def in_production
    original = Rails.env
    Rails.env = "production"
    yield
  ensure
    Rails.env = original
  end
end
