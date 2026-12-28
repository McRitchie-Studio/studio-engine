# frozen_string_literal: true

require "bundler/setup"

ENV["RAILS_ENV"] ||= "test"
require_relative "../dummy/config/environment"

require "minitest/autorun"
require "active_support/test_case"
require "action_mailer"
require_relative "../../db/migrate/20261228120000_add_provider_message_id_to_studio_email_deliveries"

# [unit] Studio::EmailDelivery#deliver_now! keeps the sent message's provider id
# (task email-delivery-keeps-provider-id). Resend's mailer sets
# mail.message_id = resp[:id], the id its webhooks name as data.email_id;
# FakeResend below does exactly that, so no call leaves the process. Other
# transports' ids are generated locally and are not stored.
#
# A host that has not run the install migration has no column. It must still
# deliver and mark the row sent, or an engine release breaks every app's email
# until each one migrates.
#
# The migration itself: adds a nullable, indexed column, a second run changes
# nothing, the down removes it, and a host without the table is skipped.
class ProviderIdTestMailer < ActionMailer::Base
  default from: "team@example.com"

  def hello(to)
    mail(to: to, subject: "Hello") { |format| format.text { render plain: "hi" } }
  end
end

require "resend"

# Resend's own delivery method, minus the HTTP call and the API-key check.
class FakeResend < Resend::Mailer
  ID = "4ef9a417-02e9-4d39-ad75-9611e0fcc33c"

  def initialize(_config = {})
    @settings = { return_response: true }
  end

  def deliver!(mail)
    mail.message_id = ID
    { id: ID }
  end
end

class NoMessageMailer
  def self.hello(_to) = Struct.new(:deliver_now).new(nil)
end

ActionMailer::Base.add_delivery_method :fake_resend, FakeResend
ActionMailer::Base.perform_deliveries = true

class EmailDeliveryProviderMessageIdTest < ActiveSupport::TestCase
  TABLE = :studio_email_deliveries

  setup do
    @saved_method = ProviderIdTestMailer.delivery_method
    ProviderIdTestMailer.delivery_method = :fake_resend
  end

  teardown do
    ProviderIdTestMailer.delivery_method = @saved_method
    connection.drop_table(TABLE, if_exists: true)
    Studio::EmailDelivery.reset_column_information
  end

  test "deliver_now! stores message_id from the delivered mail" do
    build_table(provider_column: true)
    row = queue_row

    row.deliver_now!

    row.reload
    assert row.sent?
    assert_not_nil row.sent_at
    assert_equal FakeResend::ID, row.provider_message_id
  end

  test "deliver_now! stores nil for a locally generated Message-ID (:test transport)" do
    build_table(provider_column: true)
    ProviderIdTestMailer.delivery_method = :test
    row = queue_row

    row.deliver_now!

    row.reload
    assert row.sent?
    assert_not_nil ActionMailer::Base.deliveries.last&.message_id, "Mail still generated its own id"
    assert_nil row.provider_message_id
  end

  test "deliver_now! stores nil when the mailer gives back no message" do
    build_table(provider_column: true)
    row = queue_row(mailer: "NoMessageMailer")

    row.deliver_now!

    row.reload
    assert row.sent?
    assert_nil row.provider_message_id
  end

  test "deliver_now! still marks the row sent on a host without the column" do
    build_table(provider_column: false)
    row = queue_row

    assert_not Studio::EmailDelivery.provider_message_id?
    row.deliver_now!

    assert row.reload.sent?
    assert_nil row.error
  end

  test "the migration adds a nullable indexed column, once, and the down removes it" do
    build_table(provider_column: false)
    migration = AddProviderMessageIdToStudioEmailDeliveries.new
    migration.verbose = false

    2.times { migration.migrate(:up) }

    column = connection.columns(TABLE).find { |c| c.name == "provider_message_id" }
    assert_equal :string, column.type
    assert column.null
    assert connection.index_exists?(TABLE, :provider_message_id)

    migration.migrate(:down)

    assert_not connection.column_exists?(TABLE, :provider_message_id)
    assert_not connection.index_exists?(TABLE, :provider_message_id)
  end

  test "the migration skips a host without the table" do
    connection.drop_table(TABLE, if_exists: true)
    migration = AddProviderMessageIdToStudioEmailDeliveries.new
    migration.verbose = false

    migration.migrate(:up)
    migration.migrate(:down)

    assert_not connection.table_exists?(TABLE)
  end

  private

  def connection = ActiveRecord::Base.connection

  def build_table(provider_column:)
    connection.create_table(TABLE, force: true) do |t|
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
      t.string :provider_message_id if provider_column
      t.timestamps
    end
    Studio::EmailDelivery.reset_column_information
  end

  def queue_row(mailer: "ProviderIdTestMailer")
    Studio::EmailDelivery.create!(
      mailer: mailer, action: "hello", email_key: "#{mailer}#hello", to: "ann@example.com",
      args: ActiveJob::Arguments.serialize(["ann@example.com"]),
      kwargs: ActiveJob::Arguments.serialize([{}]).first
    )
  end
end
