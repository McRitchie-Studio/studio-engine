# frozen_string_literal: true

# Guard: NO CI STEP FETCHES FROM AN APT MIRROR. The jobs that need system packages
# (consumer-tests, hub-browser, the engine's playwright lane) run inside the hub's
# lane image, ghcr.io/mcritchie-studio/ci-rails, built weekly by the hub's
# mirror-ci-images.yml from its .github/ci-image/Dockerfile with every package
# pre-installed.
#
# WHY. The apt mirror stalling in "Install system packages" was this repo's top
# red-then-green cause: 35 job-steps in two weeks (refactor-review-2026-11-06,
# lane-health 2f). The cache, inline timeouts and three bounded attempts made it
# rarer, never absent, and a red a re-run turns green is a defect with a cause (Alex
# McRitchie, 2026-11-06), not something to retry. This guard replaced
# test/lib/ci_apt_install_hardening_test.rb. Task: deterministic-ci.
require "bundler/setup"
require "minitest/autorun"
require "yaml"

class CiLaneImageTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  WORKFLOWS = Dir[File.join(ROOT, ".github/workflows/*.yml")].sort
  IMAGE = "ghcr.io/mcritchie-studio/ci-rails:24.04"
  IMAGE_JOBS = { "consumer-ci.yml" => %w[consumer-tests hub-browser], "engine-ci.yml" => %w[playwright] }.freeze

  def self.apt_fetch?(run)
    r = run.to_s.gsub(/\\\n\s*/, " ")
    r.include?("--with-deps") || r.match?(/\bapt(?:-get)?\b[^\n]*\b(?:install|update|upgrade|dist-upgrade)\b/)
  end

  def load(name) = YAML.safe_load_file(File.join(ROOT, ".github/workflows", name), aliases: true)

  def test_no_workflow_step_fetches_from_apt
    refute_empty WORKFLOWS
    offenders = WORKFLOWS.flat_map do |path|
      (YAML.safe_load_file(path, aliases: true)["jobs"] || {}).flat_map do |name, job|
        Array(job["steps"]).select { |s| self.class.apt_fetch?(s["run"]) }.map { |s| "#{File.basename(path)} #{name}: #{s['name']}" }
      end
    end
    assert_empty offenders, "these steps fetch from an apt mirror; the package belongs in the hub's lane image"
  end

  def test_the_package_jobs_run_in_the_lane_image_with_the_run_token
    IMAGE_JOBS.each do |file, names|
      doc = load(file)
      assert_equal "read", doc.dig("permissions", "packages"), "#{file} must let the token read ghcr.io"
      names.each do |name|
        container = doc.dig("jobs", name, "container") || flunk("#{file} #{name} runs on the bare runner")
        assert_equal IMAGE, container["image"]
        assert_equal "${{ github.token }}", container.dig("credentials", "password")
        assert_includes container["options"].to_s, "--init", "#{name} needs a PID 1 that reaps killed children"
      end
    end
  end

  # Inside a container the services answer by their labels, and `github.workspace`
  # names the HOST path, which the container cannot see.
  def test_container_jobs_reach_services_by_label_and_use_relative_paths
    IMAGE_JOBS.each_key do |file|
      text = File.read(File.join(ROOT, ".github/workflows", file))
      refute_match(/@localhost:5432|redis:\/\/localhost/, text, file)
      refute_includes text, "github.workspace", file
    end
  end

  def test_the_classifier_sees_each_apt_spelling
    assert self.class.apt_fetch?("sudo timeout 120 apt-get update")
    assert self.class.apt_fetch?("npx playwright install --with-deps chromium")
    refute self.class.apt_fetch?("npx playwright install chromium")
  end

  # Every image a workflow pulls (the job container and each service) comes from the
  # hub mirror with the run token. A bare name (`postgres:14`, `redis`) is an anonymous
  # Docker Hub pull behind a per-IP quota. Task: lock-repos-and-mail (audit A23).
  MIRROR = "ghcr.io/mcritchie-studio/"

  def self.anonymous_pulls(doc)
    (doc["jobs"] || {}).flat_map do |name, job|
      blocks = (job["services"] || {}).map { |label, service| ["#{name}.#{label}", service] }
      blocks << ["#{name}.container", job["container"]] if job["container"]
      blocks.filter_map do |where, block|
        image = block.is_a?(Hash) ? block["image"].to_s : block.to_s
        token = block.is_a?(Hash) && block.dig("credentials", "password") == "${{ github.token }}"
        "#{where} pulls #{image.inspect}" unless image.start_with?(MIRROR) && image.match?(/:\d[\d.]*\z/) && token
      end
    end
  end

  def test_every_image_comes_from_the_mirror_with_the_run_token
    seen = 0
    WORKFLOWS.each do |path|
      doc = YAML.safe_load_file(path, aliases: true)
      seen += (doc["jobs"] || {}).values.sum { |job| (job["services"] || {}).size }
      assert_empty self.class.anonymous_pulls(doc), "#{File.basename(path)}: pull from #{MIRROR} with credentials"
    end
    assert_operator seen, :>=, 3, "found #{seen} service containers: the walk is broken"
  end

  def test_the_image_guard_sees_a_bare_name_and_a_missing_login
    login = { "username" => "x", "password" => "${{ github.token }}" }
    job = ->(service) { { "jobs" => { "t" => { "services" => { "postgres" => service } } } } }
    assert_empty self.class.anonymous_pulls(job.call("image" => "#{MIRROR}postgres:17", "credentials" => login))
    assert_equal 1, self.class.anonymous_pulls(job.call("image" => "postgres:14", "credentials" => login)).size
    assert_equal 1, self.class.anonymous_pulls(job.call("image" => "#{MIRROR}postgres:17")).size
    assert_equal 1, self.class.anonymous_pulls(job.call("image" => "#{MIRROR}redis", "credentials" => login)).size
    assert_equal 1, self.class.anonymous_pulls("jobs" => { "t" => { "container" => "ubuntu:24.04" } }).size
  end

  # Every third-party action is pinned by commit SHA with its release in a comment; a
  # tag or a branch moves under us. The hub holds the same rule and its reason
  # (mcritchie-studio test/lib/workflow_action_pin_test.rb).
  USES_LINE = /^\s*(?:-\s*)?uses:\s*(?<ref>[^\s#]+)\s*(?<comment>#.*)?$/

  def self.unpinned(text)
    text.each_line.with_index(1).filter_map do |line, number|
      next unless (m = line.match(USES_LINE))
      next if m[:ref].start_with?("./")

      pinned = m[:ref].match?(%r{\A[\w.-]+/[\w.-]+(?:/[^@\s]+)?@\h{40}\z}) && m[:comment].to_s.match?(/\A#\s*v\d/)
      "line #{number}: #{m[:ref]}" unless pinned
    end
  end

  def test_every_action_is_pinned_by_sha
    total = 0
    WORKFLOWS.each do |path|
      text = File.read(path)
      total += text.scan(USES_LINE).size
      assert_empty self.class.unpinned(text), "#{File.basename(path)}: pin by commit SHA with a `# vX.Y.Z` comment"
    end
    assert_operator total, :>, 10, "found #{total} uses lines: the read is broken"
  end

  def test_the_pin_guard_sees_a_tag_and_a_bare_sha
    sha = "a" * 40
    assert_empty self.class.unpinned("      - uses: actions/checkout@#{sha} # v4.4.0\n    uses: ./.github/x.yml\n")
    assert_equal 1, self.class.unpinned("      - uses: actions/checkout@v4\n").size
    assert_equal 1, self.class.unpinned("        uses: ruby/setup-ruby@v1 # v1.353.0\n").size
    assert_equal 1, self.class.unpinned("      - uses: actions/checkout@#{sha}\n").size
  end
end
