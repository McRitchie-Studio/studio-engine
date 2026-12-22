# frozen_string_literal: true

require_relative "../test_helper"
require "fileutils"
require "tmpdir"
require_relative "../support/deprecation_ledger"

# [unit] DeprecationLedger: an expired row with a caller still in the tree fails;
# a live row, or an expired row with no caller, passes. The last two tests read the
# engine's own config/deprecations.yml, so an expired shim turns the engine's CI red.
class DeprecationLedgerTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  TODAY = Date.new(2026, 12, 20)

  def row(**overrides)
    { "name" => "old_helper", "owner" => "carl", "replacement" => "new_helper",
      "since" => Date.new(2026, 11, 1), "expires_on" => Date.new(2026, 11, 15),
      "callers" => '\bold_helper\b' }.merge(overrides.transform_keys(&:to_s))
  end

  def with_tree(files)
    Dir.mktmpdir do |root|
      files.each do |path, body|
        FileUtils.mkdir_p(File.dirname(File.join(root, path)))
        File.write(File.join(root, path), body)
      end
      yield root, files.keys
    end
  end

  def test_a_seeded_expired_row_with_a_caller_is_red_and_green_once_the_caller_is_gone
    with_tree("app/helpers/a.rb" => "def x = old_helper\n", "app/helpers/b.rb" => "new_helper\n") do |root, files|
      ledger = DeprecationLedger.new([row], root: root)
      failing = ledger.expired_with_callers(today: TODAY, files: files)

      assert_equal ["old_helper"], failing.keys.map(&:name)
      assert_equal ["app/helpers/a.rb:1"], failing.values.first

      File.write(File.join(root, "app/helpers/a.rb"), "def x = new_helper\n")
      assert_empty ledger.expired_with_callers(today: TODAY, files: files)
    end
  end

  def test_a_row_passes_with_callers_until_the_day_after_its_expiry
    with_tree("lib/a.rb" => "old_helper\n") do |root, files|
      ledger = DeprecationLedger.new([row(expires_on: TODAY)], root: root)

      assert_empty ledger.expired_with_callers(today: TODAY, files: files)
      refute_empty ledger.expired_with_callers(today: TODAY + 1, files: files)
    end
  end

  # A CI runner keeps UTC and a laptop keeps Denver. Between 17:00 and midnight
  # Denver time (winter) UTC is already tomorrow; the ledger reads Denver's day.
  def test_today_is_the_denver_date_whatever_the_machine_zone
    evening_in_denver = Time.utc(2027, 1, 4, 3, 0, 0) # 2027-01-03 20:00 MST
    assert_equal Date.new(2027, 1, 3), DeprecationLedger.today(now: evening_in_denver)
    assert_equal Date.new(2027, 1, 4), DeprecationLedger.today(now: Time.utc(2027, 1, 4, 7, 0, 0))
    summer = Time.utc(2027, 7, 1, 5, 30, 0) # 2027-06-30 23:30 MDT
    assert_equal Date.new(2027, 6, 30), DeprecationLedger.today(now: summer)
  end

  def test_paths_narrows_the_scan_to_its_prefixes
    with_tree("app/a.rb" => "old_helper\n", "test/a_test.rb" => "old_helper\n") do |root, files|
      ledger = DeprecationLedger.new([row(paths: ["test/"])], root: root)

      assert_equal ["test/a_test.rb:1"], ledger.expired_with_callers(today: TODAY, files: files).values.first
    end
  end

  def test_the_scan_skips_history_migrations_changelogs_fragments_and_the_ledger
    history = { "db/migrate/1_x.rb" => "old_helper", "CHANGELOG.md" => "old_helper",
                "changelog.d/x.removed.md" => "old_helper", "config/deprecations.yml" => "old_helper",
                "app/a.rb" => "old_helper" }
    with_tree(history) do |root, _|
      system("git", "init", "-q", root, exception: true)
      system("git", "-C", root, "add", ".", exception: true)

      assert_equal ["app/a.rb"], DeprecationLedger.new([], root: root).tracked_files
    end
  end

  def test_a_malformed_row_is_a_problem
    ledger = DeprecationLedger.new([row(owner: nil), row(name: "bad", callers: "("),
                                    row(name: "short", expires_on: Date.new(2026, 11, 14))], root: ROOT)

    assert_equal 3, ledger.problems.size, ledger.problems.inspect
    assert_match(/missing owner/, ledger.problems[0])
    assert_match(/does not compile/, ledger.problems[1])
    assert_match(/lives 13 days; the floor is 14/, ledger.problems[2])
  end

  def test_the_engine_ledger_is_well_formed
    ledger = DeprecationLedger.load(ROOT)

    assert_operator ledger.entries.size, :>=, 3, "the ledger read too few rows to be the real file"
    assert_empty ledger.problems
  end

  def test_no_expired_row_in_the_engine_ledger_has_a_caller_left
    failing = DeprecationLedger.load(ROOT).expired_with_callers

    message = failing.map do |entry, hits|
      "#{entry.name} expired #{entry.expires_on} (owner #{entry.owner}); move to #{entry.replacement}:\n  " \
        "#{hits.first(10).join("\n  ")}"
    end
    assert failing.empty?, "expired deprecations still have callers (config/deprecations.yml):\n#{message.join("\n")}"
  end
end
