# frozen_string_literal: true

require "bundler/setup"

ENV["RAILS_ENV"] ||= "test"
require_relative "../dummy/config/environment"

require "minitest/autorun"
require "active_support/test_case"
require "action_dispatch"
require "action_dispatch/testing/integration"

ActionDispatch::IntegrationTest.app = Rails.application

# The same schema the redirect suite declares (local_review_endpoint_test.rb):
# the mint writes a Studio::Link row and provisions the reviewer first.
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
    t.string :email, null: false
    t.string :name
    t.string :role
    t.timestamps
  end
  add_index :users, :email, unique: true
end

class ApplicationController < ActionController::Base
end unless defined?(ApplicationController)

unless defined?(User)
  class User < ApplicationRecord
    def admin? = role == "admin"
  end
end

# [unit] GET /_studio/local_review.json (task local-review-json-mint): the task
# board's Magic Link card mints from the operator's local server and SHOWS the
# link. Asserted through the full stack: the JSON carries a REAL consumable
# token, only an allowed origin may read it, and the floor (loopback only) holds.
class LocalReviewJsonMintTest < ActionDispatch::IntegrationTest
  REVIEWER = "reviewer@example.test"
  BOARD = "https://mcritchie.studio"

  def setup
    Studio::Link.delete_all
    User.delete_all
    @original_origins = Studio.local_review_board_origins
    @original_ttl = Studio.local_review_ttl
    Studio.local_review_board_origins = [ BOARD ]
    Rails.application.routes.url_helpers.login_path # pin the route draw (see the redirect suite)
  end

  def teardown
    Studio.local_review_board_origins = @original_origins
    Studio.local_review_ttl = @original_ttl
  end

  test "[unit] the JSON mint lives for Studio.local_review_ttl, in the row and in the answer" do
    mint

    expires_at = Time.iso8601(JSON.parse(response.body)["expires_at"])
    assert_in_delta 24.hours.from_now.to_f, expires_at.to_f, 5
    assert_in_delta 24.hours.from_now.to_f, Studio::Link.last.expires_at.to_f, 5
  end

  test "[unit] the JSON mint honors a configured Studio.local_review_ttl" do
    Studio.local_review_ttl = 2.hours
    mint

    assert_in_delta 2.hours.from_now.to_f, Time.iso8601(JSON.parse(response.body)["expires_at"]).to_f, 5
  end

  def mint(origin: BOARD, env: {})
    headers = origin ? { "Origin" => origin } : {}
    get "/_studio/local_review.json", params: { email: REVIEWER, return_to: "/admin/style" },
                                      headers: headers, env: env
  end

  test "[unit] the JSON mint answers the consumable link and its expiry instead of redirecting" do
    mint

    assert_response :success
    body = JSON.parse(response.body)
    path = URI.parse(body["url"]).path
    assert_match %r{\A/l/[A-Za-z0-9_-]{16}\z}, path
    link = Studio::Link.consume!(path.split("/").last)
    assert_equal REVIEWER, link.email, "the token in the JSON is live, not merely well shaped"
    assert_equal "/admin/style", link.return_to
    assert Time.iso8601(body["expires_at"]) > Time.current
    assert_equal "no-store", response.headers["Cache-Control"]
  end

  test "[unit] the board's origin may read the answer" do
    mint

    assert_equal BOARD, response.headers["Access-Control-Allow-Origin"]
    assert_equal "true", response.headers["Access-Control-Allow-Private-Network"]
    assert_includes response.headers["Vary"].to_s, "Origin"
  end

  test "[unit] a loopback origin on another port may read the answer" do
    mint(origin: "http://localhost:3000")

    assert_equal "http://localhost:3000", response.headers["Access-Control-Allow-Origin"]
  end

  test "[unit] any other origin gets no CORS header, so its page cannot read the token" do
    [ "https://evil.test", "https://mcritchie.studio.evil.test", "null" ].each do |origin|
      mint(origin: origin)

      assert_response :success
      assert_nil response.headers["Access-Control-Allow-Origin"], "#{origin} must not read the token"
    end
    mint(origin: nil)
    assert_nil response.headers["Access-Control-Allow-Origin"], "no Origin, no CORS grant"
  end

  test "[unit] the JSON mint keeps the loopback floor" do
    mint(env: { "REMOTE_ADDR" => "203.0.113.7" })

    assert_response :not_found
    assert_equal 0, Studio::Link.count
  end

  test "[unit] the redirect answer is unchanged and carries no CORS header" do
    get "/_studio/local_review", params: { email: REVIEWER }, headers: { "Origin" => BOARD }

    assert_response :redirect
    assert_nil response.headers["Access-Control-Allow-Origin"]
  end
end
