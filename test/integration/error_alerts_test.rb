# frozen_string_literal: true

require "bundler/setup"

ENV["RAILS_ENV"] ||= "test"
require_relative "../dummy/config/environment"

require "minitest/autorun"
require "active_support/test_case"
require "action_dispatch"
require "action_dispatch/testing/integration"

# [integration] ErrorLog.capture! raises a front-door alert through the real
# dummy host: a failed magic-link send in POST /magic_link reaches the alert
# sink with the request's path and controller and writes no row of its own,
# and a Studio::EmailDeliveryJob that cannot send (the commercial-welding
# incident: ECONNREFUSED localhost:25) is now an ErrorLog row and a
# magic_link_delivery alert instead of nothing at all. The sink stands in for
# the hub, so no call leaves the process. Its own file: it arms raises.
ActionDispatch::IntegrationTest.app = Rails.application

require "active_job"
ActiveJob::Base.queue_adapter = :inline
ActionMailer::Base.delivery_method = :test
ActionMailer::Base.perform_deliveries = true
ActionMailer::Base.default_url_options = { host: "example.com" }
Rails.application.routes.default_url_options[:host] = "example.com"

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

  create_table :studio_email_deliveries, force: true do |t|
    t.string :email_key, null: false
    t.string :to
    t.string :mailer, null: false
    t.string :action, null: false
    t.json :args, null: false, default: []
    t.json :kwargs, null: false, default: {}
    t.boolean :sent, null: false, default: false
    t.datetime :sent_at
    t.text :error
    t.bigint :user_id
    t.timestamps
  end
end

class ApplicationController < ActionController::Base
  include Studio::ErrorHandling
end

class User < ApplicationRecord
  def display_name = name.presence || email.split("@").first
end

class ErrorAlertsIntegrationTest < ActionDispatch::IntegrationTest
  def setup
    @saved = { enabled: Studio.error_alerts_enabled, sink: Studio.error_alerts_sink, app: Studio.app_name }
    @saved_token = Studio.class_variable_get(:@@health_report_token)
    @sent = []
    Studio.health_report_token = "hub-pull-token-0123456789"
    Studio.error_alerts_enabled = true
    Studio.error_alerts_sink = ->(payload) { @sent << payload }
    Studio.app_name = "Commercial Welding"
    Studio::ErrorAlerts.throttle.reset!
    [Studio::Link, User, ErrorLog, Studio::EmailDelivery].each(&:delete_all)
  end

  def teardown
    Studio.error_alerts_enabled = @saved[:enabled]
    Studio.error_alerts_sink = @saved[:sink]
    Studio.app_name = @saved[:app]
    Studio.health_report_token = @saved_token
    Studio::ErrorAlerts.throttle.reset!
  end

  test "a failed magic-link send in the request is one row and one front-door alert naming the request" do
    with_failing_delivery { post "/magic_link", params: { email: "ann@example.com" } }

    assert_redirected_to "/login"
    assert_equal 1, ErrorLog.count, "the alert writes no row of its own"
    alert = @sent.sole
    assert_equal "commercial-welding", alert[:app]
    assert_equal "front_door", alert[:kind]
    assert_equal "sign_in", alert[:category]
    assert_equal "/magic_link", alert.dig(:context, "path")
    assert_equal "MagicLinksController", alert.dig(:context, "controller")
    assert_equal ErrorLog.sole.slug, alert[:error_log_slug]
    refute_includes alert.to_s, "ann@example.com", "no address leaves the app"
  end

  test "the same failure again inside the hour is held back by the throttle" do
    2.times { with_failing_delivery { post "/magic_link", params: { email: "ann@example.com" } } }

    assert_equal 2, ErrorLog.count
    assert_equal 1, @sent.size
  end

  test "an email job that cannot reach the mail server is now a row and a magic_link_delivery alert" do
    delivery = Studio::EmailDelivery.create!(mailer: "UserMailer", action: "magic_link", email_key: "UserMailer#magic_link",
                                             to: "ann@example.com", args: ActiveJob::Arguments.serialize(["ann@example.com", "t"]),
                                             kwargs: {})
    refused = Errno::ECONNREFUSED.new("connect(2) for \"localhost\" port 25")
    with_refusing_delivery(refused) do
      assert_raises(Errno::ECONNREFUSED) { Studio::EmailDeliveryJob.perform_now(delivery.id) }
    end

    assert_equal 1, ErrorLog.count
    alert = @sent.sole
    assert_equal "magic_link_delivery", alert[:category]
    assert_equal "front_door", alert[:kind]
    assert_equal "Studio::EmailDeliveryJob", alert.dig(:context, "job")
    assert_equal "UserMailer#magic_link", alert.dig(:context, "mailer_action")
  end

  test "with alerts off nothing is sent and the row is still written" do
    Studio.error_alerts_enabled = false
    with_failing_delivery { post "/magic_link", params: { email: "ann@example.com" } }

    assert_equal 1, ErrorLog.count
    assert_empty @sent
  end

  private

  def with_failing_delivery
    Studio::Email.singleton_class.alias_method(:__lab_deliver, :deliver)
    Studio::Email.define_singleton_method(:deliver) { |*, **| raise IOError, "lab: the mail transport refused the message" }
    yield
  ensure
    Studio::Email.singleton_class.alias_method(:deliver, :__lab_deliver)
    Studio::Email.singleton_class.remove_method(:__lab_deliver)
  end

  def with_refusing_delivery(error)
    Studio::EmailDelivery.alias_method(:__lab_deliver_now!, :deliver_now!)
    Studio::EmailDelivery.define_method(:deliver_now!) { raise error }
    yield
  ensure
    Studio::EmailDelivery.alias_method(:deliver_now!, :__lab_deliver_now!)
    Studio::EmailDelivery.remove_method(:__lab_deliver_now!)
  end
end
