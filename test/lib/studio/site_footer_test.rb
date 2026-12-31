# frozen_string_literal: true

require "test_helper"

# [unit] Studio::SiteFooter and Studio::Booking: the pure rules behind
# config.site_footer and config.booking_url. Rendering is
# test/integration/site_footer_test.rb; the scripts are the browser lane.
class SiteFooterTest < Minitest::Test
  View = Struct.new(:root_path)

  FULL = {
    name: "Example Co",
    tagline: "Everything, by example",
    email: "team@example.com",
    address: { street: "123 Example St", city_line: "Washington, DC 20024", lat: 38.8894, lng: "-77.0352" },
    social: [["LinkedIn", :linkedin, "https://www.linkedin.com/in/someone/"], ["Instagram", :instagram, nil]],
    columns: [["Company", [["Home", "/"], ["Career", nil], ["Blog", "https://blog.example.com"]]]],
    legal: [["Privacy Policy", "/privacy"]]
  }.freeze

  def resolve(declared, **options) = Studio::SiteFooter.resolve(declared, View.new("/"), **options)

  # ---- declared value ---------------------------------------------------------

  def test_nil_facts_resolve_to_no_footer
    assert_nil resolve(nil)
    assert_nil resolve(->(_view) { nil }), "a callable may decline per request"
  end

  def test_a_callable_receives_the_view
    facts = resolve(->(view) { { columns: [["Site", [["Home", view.root_path]]]] } })

    assert_equal "/", facts[:columns][0][:links][0][:href]
  end

  def test_validate_accepts_nil_false_a_hash_and_a_callable_and_refuses_anything_else
    [nil, false, {}, ->(_view) { {} }].each { |ok| assert_nil Studio::SiteFooter.validate!(ok) }

    error = assert_raises(ArgumentError) { Studio::SiteFooter.validate!("Example Co") }
    assert_match(/Hash, or a callable/, error.message)
    assert_raises(ArgumentError) { Studio::SiteFooter.validate!([]) }
  end

  # ---- the Chat entry ------------------------------------------------------------

  ChatViewer = Struct.new(:current_user)
  CONTACT = [["Contact", [["team@example.com", "mailto:team@example.com"]]], ["Company", [["Home", "/"]]]].freeze

  def chat_row(user: nil, **options) = Studio::SiteFooter.chat_row(ChatViewer.new(user), path: "/chat", **options)

  def test_no_chat_path_means_no_chat_row
    assert_nil Studio::SiteFooter.chat_row(ChatViewer.new(nil), path: nil)
    assert_nil Studio::SiteFooter.chat_row(ChatViewer.new(nil), path: "  ")
    assert_nil Studio::SiteFooter.chat_row(ChatViewer.new(nil), path: ->(_view) { nil })
  end

  def test_a_chat_path_that_raises_is_no_row_and_is_reported
    said = []
    before = Studio::SiteFooter.reporter
    Studio::SiteFooter.reporter = ->(message) { said << message }

    assert_nil Studio::SiteFooter.chat_row(ChatViewer.new(nil), path: ->(_view) { raise KeyError, "no route" })
    assert_equal ["[studio.site_footer] site_footer_chat_path raised KeyError: the Chat link is hidden"], said
  ensure
    Studio::SiteFooter.reporter = before
    Studio::SiteFooter.reset_reported!
  end

  def test_the_chat_row_defaults_its_label_and_takes_a_path_from_the_view
    assert_equal ["Chat", "/chat"], chat_row
    assert_equal ["Talk to us", "/chat"], chat_row(label: "Talk to us")
    view = ChatViewer.new(:someone)
    assert_equal ["Chat", "/someone"], Studio::SiteFooter.chat_row(view, path: ->(asked) { "/#{asked.current_user}" })
  end

  def test_the_allowed_hook_receives_the_viewer_and_can_hide_the_row
    admins = ->(user) { user == :admin }

    assert_equal ["Chat", "/chat"], chat_row(user: :admin, allowed: admins)
    assert_nil chat_row(user: :member, allowed: admins)
    assert_nil chat_row(user: nil, allowed: admins), "a signed-out viewer reaches the hook as nil"
  end

  def test_an_allowed_hook_that_raises_hides_the_row_and_is_reported
    said = []
    Studio::SiteFooter.reporter = ->(message) { said << message }

    assert_nil chat_row(allowed: ->(user) { user.admin? })
    assert_match(/site_footer_chat_allowed raised NoMethodError/, said.join)
  ensure
    Studio::SiteFooter.reporter = nil
  end

  def test_a_view_with_no_current_user_is_a_signed_out_viewer
    seen = :unset
    row = Studio::SiteFooter.chat_row(View.new("/"), path: "/chat", allowed: ->(user) { seen = user; true })

    assert_equal ["Chat", "/chat"], row
    assert_nil seen
  end

  def test_chat_joins_the_end_of_the_contact_column_with_a_plain_link
    columns = resolve({ columns: CONTACT }, chat: ["Chat", "/chat"])[:columns]

    assert_equal %w[Contact Company], columns.map { |column| column[:heading] }
    assert_equal ["team@example.com", "Chat"], columns[0][:links].map { |link| link[:label] }
    assert_equal({ label: "Chat", href: "/chat", disabled: false, unlinked: false, external: false, booking: false },
                 columns[0][:links].last)
    assert_equal ["Home"], columns[1][:links].map { |link| link[:label] }, "no other column changes"
  end

  def test_chat_finds_the_contact_column_in_any_case
    columns = resolve({ columns: [["CONTACT", [["Us", "/us"]]]] }, chat: ["Chat", "/chat"])[:columns]

    assert_equal 1, columns.size
    assert_equal %w[Us Chat], columns[0][:links].map { |link| link[:label] }
  end

  def test_chat_makes_a_contact_column_when_the_app_has_none
    columns = resolve({ columns: [["Company", [["Home", "/"]]]] }, chat: ["Chat", "/chat"])[:columns]
    assert_equal %w[Company Contact], columns.map { |column| column[:heading] }
    assert_equal ["Chat"], columns[1][:links].map { |link| link[:label] }

    assert_equal ["Contact"], resolve({}, chat: ["Chat", "/chat"])[:columns].map { |column| column[:heading] }
  end

  def test_an_app_that_already_links_the_path_keeps_its_own_row
    columns = resolve({ columns: [["Contact", [["Talk to Alex", "/chat"]]]] }, chat: ["Chat", "/chat"])[:columns]

    assert_equal ["Talk to Alex"], columns[0][:links].map { |link| link[:label] }
  end

  def test_no_chat_changes_no_column_and_a_refused_href_adds_nothing
    plain = resolve({ columns: CONTACT })[:columns]

    assert_equal ["team@example.com"], plain[0][:links].map { |link| link[:label] }
    Studio::SiteFooter.reporter = ->(_message) {}
    assert_equal plain, resolve({ columns: CONTACT }, chat: ["Chat", "javascript:alert(1)"])[:columns]
  ensure
    Studio::SiteFooter.reporter = nil
    Studio::SiteFooter.reset_reported!
  end

  # ---- the default footer, the opt-out, the one-setting location ----------------

  # A host view: it answers only the route helpers it was given.
  class HostView
    def initialize(paths) = @paths = paths

    def respond_to_missing?(name, include_private = false) = @paths.key?(name) || super

    def method_missing(name, *args)
      return super unless @paths.key?(name)

      value = @paths[name]
      value.respond_to?(:call) ? value.call(*args) : value
    end
  end

  Route = Struct.new(:verb, :required_parts)
  RouteSet = Struct.new(:named_routes)

  def default_facts(paths, routes: nil) = Studio::SiteFooter.default_facts(HostView.new(paths), routes: routes)

  def test_false_means_no_footer_and_is_a_valid_declaration
    assert_nil Studio::SiteFooter.validate!(false)
    assert_nil resolve(false)
    assert_nil resolve(->(_view) { false }), "a callable may decline with false too"
  end

  def test_the_default_footer_carries_the_name_and_logo_and_nothing_the_engine_cannot_know
    facts = Studio::SiteFooter.resolve(default_facts({}), HostView.new({}), name: "Example Co", logo: "/logo.png")

    assert_equal "Example Co", facts[:name]
    assert_equal ["Example", "Co"], facts[:wordmark]
    assert_equal "/logo.png", facts[:logo]
    assert_nil facts[:address], "no address, so no Location band and no map"
    assert_nil facts[:email]
    assert_nil facts[:tagline]
    assert_equal [], facts[:social]
    assert_equal [], facts[:columns], "no link columns: a guessed link is a dead one"
    assert_equal [], facts[:legal], "and no legal line for a host with no legal routes"
  end

  def test_the_default_legal_line_links_only_the_routes_the_host_has
    assert_equal({ legal: [] }, default_facts({}))
    assert_equal({ legal: [["Privacy Policy", "/privacy"]] }, default_facts({ privacy_path: "/privacy" }))
    assert_equal({ legal: [["Privacy Policy", "/legal/privacy"], ["Terms of Service", "/terms"]] },
                 default_facts({ privacy_path: "/legal/privacy", terms_path: "/terms" }))
  end

  def test_a_route_that_needs_arguments_or_raises_is_not_linked
    needs_an_id = ->(*args) { args.empty? ? raise(ArgumentError, "missing required keys: [:id]") : "/terms/1" }

    assert_equal({ legal: [] }, default_facts({ terms_path: needs_an_id }))
    assert_equal({ legal: [] }, default_facts({ privacy_path: "  " }), "a blank path is no link")
  end

  def test_with_the_route_set_only_a_get_route_with_no_required_parts_is_linked
    paths = { privacy_path: "/privacy", terms_path: "/terms" }
    routes = ->(privacy, terms) { RouteSet.new({ privacy: privacy, terms: terms }) }
    both = [["Privacy Policy", "/privacy"], ["Terms of Service", "/terms"]]

    assert_equal both, default_facts(paths, routes: routes.call(Route.new("GET", []), Route.new("", [])))[:legal],
                 "an empty verb is a route matched on every verb"
    assert_equal [both[0]], default_facts(paths, routes: routes.call(Route.new("GET|HEAD", []), Route.new("POST", [])))[:legal],
                 "a POST-only route is not a page"
    assert_equal [both[1]], default_facts(paths, routes: routes.call(Route.new("GET", [:id]), Route.new("GET", [])))[:legal]
    assert_equal [], default_facts(paths, routes: RouteSet.new({}))[:legal],
                 "a helper the view answers but the host's routes do not name is not linked"
  end

  ADDRESS = { street: "9 Setting Rd", city_line: "Denver, CO 80202", lat: 39.7392, lng: -104.9903 }.freeze

  def test_the_configured_address_gives_the_default_footer_its_location_and_map
    facts = resolve({ legal: [] }, name: "Example Co", address: ADDRESS)

    assert_equal "9 Setting Rd, Denver, CO 80202", facts[:address][:full]
    assert facts[:address][:map]
    assert_in_delta 39.7392, facts[:address][:lat]
    assert_nil resolve({ legal: [] }, name: "Example Co")[:address], "and without the setting there is none"
    assert_nil resolve({}, address: false)[:address]
  end

  def test_an_address_in_the_apps_own_facts_wins_over_the_configured_one
    assert_equal "123 Example St, Washington, DC 20024", resolve(FULL, address: ADDRESS)[:address][:full]
    assert_equal resolve(FULL), resolve(FULL, address: ADDRESS), "own facts with an address resolve the same either way"

    flat = resolve({ street: "1 Flat St" }, address: ADDRESS)
    assert_equal "1 Flat St", flat[:address][:full], "an address written flat is the app's own too"
    refute flat[:address][:map], "and it is used whole: no coordinates borrowed from the setting"
  end

  def test_own_facts_without_an_address_take_the_configured_one_and_can_refuse_it
    assert_equal "9 Setting Rd, Denver, CO 80202", resolve(FULL.except(:address), address: ADDRESS)[:address][:full]
    assert_nil resolve(FULL.merge(address: false), address: ADDRESS)[:address], "address: false shows none"
    assert_nil resolve(FULL.merge(address: nil), address: ADDRESS)[:address]
    assert_nil resolve(FULL.merge(address: false))[:address], "and false is accepted without the setting"
  end

  def test_the_address_setting_is_a_hash_or_nothing
    [nil, false, {}, ADDRESS].each { |ok| assert_nil Studio::SiteFooter.validate_address!(ok) }

    error = assert_raises(ArgumentError) { Studio::SiteFooter.validate_address!("9 Setting Rd") }
    assert_match(/street:, city_line:, lat:, lng:/, error.message)
    assert_raises(ArgumentError) { Studio::SiteFooter.validate_address!(->(_view) { ADDRESS }) }
  end

  # ---- every part is optional -------------------------------------------------

  def test_an_empty_hash_resolves_to_a_footer_with_no_parts
    facts = resolve({})

    assert_nil facts[:address]
    assert_nil facts[:tagline]
    assert_nil facts[:email]
    assert_nil facts[:logo]
    assert_nil facts[:wordmark]
    assert_equal [], facts[:social]
    assert_equal [], facts[:columns]
    assert_equal [], facts[:legal]
    assert_equal "/", facts[:home_path]
    assert_equal "Schedule a call", facts[:booking_label]
  end

  def test_string_keys_and_blank_values_are_tolerated
    facts = resolve({ "tagline" => "  Built here  ", "email" => "", "name" => "Acme" })

    assert_equal "Built here", facts[:tagline]
    assert_nil facts[:email]
    assert_equal "Acme", facts[:name]
  end

  # ---- name, wordmark and logo: the engine's own sources are the default -------

  def test_name_and_logo_default_to_what_the_engine_resolved
    facts = resolve({}, name: "Site Identity Title", logo: "/navbar-logo.png")

    assert_equal "Site Identity Title", facts[:name]
    assert_equal "/navbar-logo.png", facts[:logo]
    assert_equal ["Site Identity", "Title"], facts[:wordmark]
  end

  def test_declared_name_and_logo_win_and_logo_false_removes_it
    facts = resolve({ name: "Acme", logo: "mark.svg", logo_invert: true }, name: "Other", logo: "/nav.png")

    assert_equal "Acme", facts[:name]
    assert_equal "mark.svg", facts[:logo]
    assert_equal true, facts[:logo_invert]
    assert_equal ["", "Acme"], facts[:wordmark], "a one-word name has no first part"
    assert_nil resolve({ logo: false }, logo: "/nav.png")[:logo]
    assert_nil resolve({ logo: nil }, logo: "/nav.png")[:logo]
  end

  def test_a_declared_wordmark_is_taken_as_its_two_parts
    assert_equal ["Example", "Co"], resolve({ wordmark: %w[Example Co] })[:wordmark]
    assert_equal ["Big Blue", "Co"], resolve({ wordmark: "Big Blue Co" })[:wordmark]
  end

  # ---- the lockup -------------------------------------------------------------

  def test_no_lockup_is_the_default_and_leaves_logo_and_wordmark_alone
    facts = resolve({ name: "Acme Co", logo: "mark.svg" })

    assert_nil facts[:lockup]
    assert_equal "mark.svg", facts[:logo]
    assert_equal %w[Acme Co], facts[:wordmark]
    assert_nil resolve({}, name: "Site", logo: "/nav.png")[:lockup], "the default footer has none"
  end

  def test_a_lockup_resolves_both_theme_files_and_its_size
    lockup = resolve({ lockup: { light: " /brand/stacked-light.svg ", dark: "/brand/stacked-dark.svg",
                                 width: 941.71, height: "885" } })[:lockup]

    assert_equal({ light: "/brand/stacked-light.svg", dark: "/brand/stacked-dark.svg", width: 942, height: 885 }, lockup)
  end

  def test_a_lockup_takes_string_keys_and_a_missing_dark_falls_back_to_light
    lockup = resolve({ "lockup" => { "light" => "/one.svg" } })[:lockup]

    assert_equal({ light: "/one.svg", dark: "/one.svg", width: nil, height: nil }, lockup)
  end

  def test_a_lockup_without_a_light_file_is_no_lockup
    [nil, false, "", "/x.svg", [], {}, { dark: "/d.svg" }, { light: "  " }].each do |declared|
      assert_nil resolve({ lockup: declared })[:lockup], "lockup: #{declared.inspect}"
    end
  end

  def test_a_size_is_written_only_when_both_halves_are_positive_numbers
    [[nil, 885], [942, nil], [0, 885], [-1, 885], ["wide", 885], [Float::NAN, 885], [Float::INFINITY, 885]].each do |width, height|
      lockup = resolve({ lockup: { light: "/l.svg", width: width, height: height } })[:lockup]

      assert_nil lockup[:width], "width: #{width.inspect}, height: #{height.inspect}"
      assert_nil lockup[:height], "width: #{width.inspect}, height: #{height.inspect}"
    end
  end

  # ---- address ----------------------------------------------------------------

  def test_no_address_means_no_address
    assert_nil resolve(FULL.reject { |key, _| key == :address })[:address]
    assert_nil resolve({ address: { lat: 1.0, lng: 2.0 } })[:address], "coordinates alone are not an address"
  end

  def test_an_address_with_coordinates_has_a_map_and_default_directions
    address = resolve(FULL)[:address]

    assert_equal "123 Example St, Washington, DC 20024", address[:full]
    assert_equal true, address[:map]
    assert_in_delta 38.8894, address[:lat]
    assert_in_delta(-77.0352, address[:lng], 1e-9, "a string coordinate is read as a number")
    assert_equal 15, address[:zoom]
    assert_equal "https://www.google.com/maps/dir/?api=1&destination=123+Example+St%2C+Washington%2C+DC+20024",
                 address[:directions_url]
  end

  def test_an_address_without_coordinates_has_no_map
    address = resolve({ address: { street: "1 Main St", city_line: "Town, ST" } })[:address]

    assert_equal false, address[:map]
    assert_nil address[:lat]
    refute resolve({ address: { street: "1 Main St", lat: "north", lng: 2 } })[:address][:map],
           "a coordinate that is not a number is no coordinate"
    refute resolve({ address: { street: "1 Main St", lat: 1 } })[:address][:map], "one coordinate is not two"
  end

  def test_the_address_may_be_written_flat_and_carry_its_own_directions
    address = resolve({ street: "1 Main St", lat: 1, lng: 2, zoom: 12, directions_url: "https://maps.example/x" })[:address]

    assert_equal "1 Main St", address[:full]
    assert_equal true, address[:map]
    assert_equal 12, address[:zoom]
    assert_equal "https://maps.example/x", address[:directions_url]
  end

  # ---- rows -------------------------------------------------------------------

  def test_social_rows_keep_a_nil_url_as_unlinked
    social = resolve(FULL)[:social]

    assert_equal({ label: "LinkedIn", icon: :linkedin, url: "https://www.linkedin.com/in/someone/", unlinked: false }, social[0])
    assert_equal({ label: "Instagram", icon: :instagram, url: nil, unlinked: false }, social[1])
  end

  def test_social_rows_may_be_hashes_and_the_icon_defaults_to_the_label
    social = resolve({ social: [{ "label" => "YouTube", "url" => "https://youtube.com/@x" }, [nil, :x, "https://x.com"]] })[:social]

    assert_equal [{ label: "YouTube", icon: :youtube, url: "https://youtube.com/@x", unlinked: false }], social,
                 "a row with no label is dropped"
  end

  def test_links_disabled_external_and_internal
    home, career, blog = resolve(FULL)[:columns][0][:links]

    assert_equal({ label: "Home", href: "/", disabled: false, unlinked: false, external: false, booking: false }, home)
    assert_equal({ label: "Career", href: nil, disabled: true, unlinked: false, external: false, booking: false }, career)
    assert_equal({ label: "Blog", href: "https://blog.example.com", disabled: false, unlinked: false, external: true, booking: false }, blog)
  end

  def test_a_mailto_link_is_not_external
    link = Studio::SiteFooter.link(["team@example.com", "mailto:team@example.com"])

    assert_equal false, link[:external]
  end

  def test_a_booking_link_is_flagged_by_option_or_by_the_booking_page_path
    by_option = Studio::SiteFooter.link(["Schedule a call", "/contact", { booking: true }])
    by_hash = Studio::SiteFooter.link({ label: "Schedule a call", href: "/contact", booking: true })
    by_path = Studio::SiteFooter.link(["Schedule a call", "/schedule"], "/schedule")
    other = Studio::SiteFooter.link(["Contact", "/contact"], "/schedule")
    disabled = Studio::SiteFooter.link(["Schedule a call", nil, { booking: true }])

    assert by_option[:booking]
    assert by_hash[:booking]
    assert by_path[:booking]
    refute other[:booking]
    refute disabled[:booking], "a link with nowhere to go opens nothing"
  end

  def test_columns_may_be_hashes_and_an_empty_column_is_dropped
    columns = resolve({ columns: [{ heading: "Site", links: [{ label: "Home", href: "/" }] }, [nil, []], ["Empty", []]] })[:columns]

    assert_equal ["Site", "Empty"], columns.map { |column| column[:heading] }
    assert_equal "/", columns[0][:links][0][:href]
  end

  # ---- column widths ---------------------------------------------------------

  def test_a_column_may_carry_a_width_hint_as_a_tuple_or_a_hash
    columns = resolve({ columns: [["Contact", [["Home", "/"]], { width: 1.5 }],
                                  { heading: "Company", links: [["Home", "/"]], width: 2 },
                                  ["Legal", [["Home", "/"]]]] })[:columns]

    assert_equal [1.5, 2.0, nil], columns.map { |column| column[:width] }
  end

  def test_a_width_that_is_not_a_sensible_number_is_no_hint
    ["1.5", 0, -1, 0.4, 4.1, Float::NAN, Float::INFINITY, true].each do |bad|
      column = resolve({ columns: [["Contact", [["Home", "/"]], { width: bad }]] })[:columns][0]

      assert_nil column[:width], "#{bad.inspect} must not become a track width"
    end
    assert_equal 0.5, resolve({ columns: [["C", [["Home", "/"]], { width: 0.5 }]] })[:columns][0][:width]
    assert_equal 4.0, resolve({ columns: [["C", [["Home", "/"]], { width: 4 }]] })[:columns][0][:width]
  end

  def test_each_column_is_a_track_the_first_wider_unless_hinted
    plain = resolve({ columns: %w[A B C D].map { |heading| [heading, [["Home", "/"]]] } })[:columns]
    hinted = resolve({ columns: [["A", [["Home", "/"]], { width: 2.5 }], ["B", [["Home", "/"]], { width: 0.5 }], ["C", [["Home", "/"]]]] })[:columns]

    assert_equal "1.5fr 1fr 1fr 1fr", Studio::SiteFooter.tracks(plain)
    assert_equal "1.5fr 1fr", Studio::SiteFooter.tracks(plain.first(2))
    assert_equal "2.5fr 0.5fr 1fr", Studio::SiteFooter.tracks(hinted), "a hint sets its own column's track"
    refute_match(/minmax/, Studio::SiteFooter.tracks(plain), "an fr track keeps its automatic minimum, the longest word")
  end

  def test_no_columns_or_more_than_a_row_holds_have_no_tracks
    five = resolve({ columns: %w[A B C D E].map { |heading| [heading, [["Home", "/"]]] } })[:columns]

    assert_nil Studio::SiteFooter.tracks([])
    assert_nil Studio::SiteFooter.tracks(five), "five wrap four to a row as equal tracks"
    assert_equal 4, Studio::SiteFooter::MAX_ROW_COLUMNS
  end

  def test_a_label_that_is_an_address_is_solid_and_a_word_is_not
    ["team@example.com", "blog.example.com", "example.com/blog", "team@lab-studio.example"].each do |label|
      assert Studio::SiteFooter.solid_label?(label), label
    end
    ["Home", "Packages", "Privacy Policy", "Email team@example.com", "", nil].each do |label|
      refute Studio::SiteFooter.solid_label?(label), label.inspect
    end
  end

  def test_booking_copy_is_declared_under_booking
    facts = resolve({ booking: { label: "Book a call", title: "Book a call with Sam" } })

    assert_equal "Book a call", facts[:booking_label]
    assert_equal "Book a call with Sam", facts[:booking_title]
  end

  # ---- the href allow-list ----------------------------------------------------

  def capture_reports
    saved = Studio::SiteFooter.reporter
    reports = []
    Studio::SiteFooter.reporter = ->(message) { reports << message }
    Studio::SiteFooter.reset_reported!
    yield reports
  ensure
    Studio::SiteFooter.reporter = saved
    Studio::SiteFooter.reset_reported!
  end

  def test_relative_paths_and_the_four_schemes_are_safe
    ["/", "/privacy", "privacy", "#top", "?page=2", "../up", "//cdn.example.com/x",
     "http://example.com", "https://example.com/a?b=c#d", "HTTPS://EXAMPLE.COM",
     "mailto:team@example.com", "tel:+15555550100", "/a:b", "docs/a:b"].each do |href|
      assert Studio::SiteFooter.safe_href?(href), "#{href.inspect} should be allowed"
    end
  end

  def test_every_other_scheme_is_refused_however_it_is_spelled
    ["javascript:alert(1)", "JavaScript:alert(1)", "  javascript:alert(1)", "java\tscript:alert(1)",
     "java\nscript:alert(1)", "\u0001javascript:alert(1)", "data:text/html,<script>alert(1)</script>",
     "vbscript:msgbox(1)", "file:///etc/passwd", "ftp://example.com", "blob:https://example.com/x",
     "sms:+15555550100"].each do |href|
      refute Studio::SiteFooter.safe_href?(href), "#{href.inspect} should be refused"
    end
  end

  def test_a_refused_link_keeps_its_label_unlinked_and_is_not_coming_soon
    capture_reports do |reports|
      link = Studio::SiteFooter.link(["Click me", "javascript:alert(1)", { booking: true }])

      assert_equal({ label: "Click me", href: nil, disabled: false, unlinked: true, external: false, booking: false }, link)
      assert_equal 1, reports.size
      assert_match(/link href "javascript:alert\(1\)" is not linked/, reports.first)
    end
  end

  def test_a_refused_social_url_home_path_and_directions_url_are_never_emitted
    capture_reports do |reports|
      facts = resolve({ home_path: "javascript:alert(1)",
                        social: [["LinkedIn", :linkedin, "data:text/html,x"]],
                        address: { street: "1 Main St", directions_url: "javascript:alert(2)" } })

      assert_equal "/", facts[:home_path]
      assert_equal({ label: "LinkedIn", icon: :linkedin, url: nil, unlinked: true }, facts[:social][0])
      assert_equal "https://www.google.com/maps/dir/?api=1&destination=1+Main+St", facts[:address][:directions_url]
      assert_equal 3, reports.size
      refute_includes facts.inspect, "javascript:"
      refute_includes facts.inspect, "data:"
    end
  end

  def test_a_refused_href_is_reported_once_however_often_the_footer_renders
    capture_reports do |reports|
      3.times { Studio::SiteFooter.link(["Click me", "javascript:alert(1)"]) }
      Studio::SiteFooter.link(["Other", "data:x"])

      assert_equal 2, reports.size
    end
  end

  # ---- where it shows ---------------------------------------------------------

  def test_a_visitor_always_sees_the_footer
    assert Studio::SiteFooter.visible?(logged_in: false, controller_name: "tasks", controllers: [])
  end

  def test_a_signed_in_viewer_sees_it_only_on_listed_controllers
    listed = %w[landing admin/reports]

    assert Studio::SiteFooter.visible?(logged_in: true, controller_name: "landing", controller_path: "landing", controllers: listed)
    refute Studio::SiteFooter.visible?(logged_in: true, controller_name: "tasks", controller_path: "tasks", controllers: listed)
    assert Studio::SiteFooter.visible?(logged_in: true, controller_name: "reports", controller_path: "admin/reports", controllers: listed),
           "a namespaced controller is listed by its path"
    refute Studio::SiteFooter.visible?(logged_in: true, controller_name: "reports", controller_path: "public/reports", controllers: listed)
    assert Studio::SiteFooter.visible?(logged_in: true, controller_name: "landing", controllers: [:landing]), "symbols are fine"
    refute Studio::SiteFooter.visible?(logged_in: true, controller_name: "landing", controllers: nil)
  end

  # ---- the default rule, asked of a view ---------------------------------------

  Viewer = Struct.new(:signed_in, :controller_name, :controller_path) do
    def logged_in? = signed_in
  end

  def test_the_default_rule_reads_the_view_and_the_listed_controllers
    visitor = Viewer.new(false, "tasks", "tasks")
    worker = Viewer.new(true, "tasks", "tasks")
    reader = Viewer.new(true, "landing", "landing")

    assert Studio::SiteFooter.default_visible?(visitor, controllers: [])
    refute Studio::SiteFooter.default_visible?(worker, controllers: %w[landing])
    assert Studio::SiteFooter.default_visible?(reader, controllers: %w[landing])
  end

  def test_the_engines_booking_page_is_always_listed
    booking = Viewer.new(true, "bookings", "studio/bookings")

    assert Studio::SiteFooter.default_visible?(booking, controllers: [])
    refute Studio::SiteFooter.default_visible?(Viewer.new(true, "bookings", "admin/bookings"), controllers: []),
           "a host's own bookings controller is not the engine's"
  end

  def test_a_view_that_cannot_say_who_is_signed_in_is_treated_as_a_visitor
    assert Studio::SiteFooter.default_visible?(Object.new, controllers: [])
  end

  def test_the_visibility_rule_must_be_a_callable
    assert_nil Studio::SiteFooter.validate_visible!(->(_view) { true })
    [nil, true, "landing", %w[landing]].each do |bad|
      assert_raises(ArgumentError, bad.inspect) { Studio::SiteFooter.validate_visible!(bad) }
    end
  end
end

class BookingUrlTest < Minitest::Test
  URL = "https://calendar.google.com/calendar/appointments/schedules/EXAMPLE"

  def test_unset_is_nil_everywhere
    [nil, "", "  "].each do |blank|
      assert_nil Studio::Booking.page_url(blank)
      assert_nil Studio::Booking.embed_url(blank)
      assert_nil Studio::Booking.validate!(blank)
    end
  end

  def test_the_embed_url_adds_gv_true_and_the_page_url_does_not
    assert_equal URL, Studio::Booking.page_url(URL)
    assert_equal "#{URL}?gv=true", Studio::Booking.embed_url(URL)
  end

  def test_a_url_pasted_with_gv_true_is_not_doubled
    assert_equal URL, Studio::Booking.page_url("#{URL}?gv=true")
    assert_equal "#{URL}?gv=true", Studio::Booking.embed_url("#{URL}?gv=true")
  end

  def test_other_query_parameters_survive
    assert_equal "#{URL}?hl=en", Studio::Booking.page_url("#{URL}?gv=true&hl=en")
    assert_equal "#{URL}?hl=en&gv=true", Studio::Booking.embed_url("#{URL}?hl=en")
  end

  def test_only_https_is_accepted
    assert_nil Studio::Booking.validate!(URL)
    ["http://calendar.google.com/x", "calendar.google.com/x", "javascript:alert(1)", "https://a b"].each do |bad|
      assert_raises(ArgumentError, bad) { Studio::Booking.validate!(bad) }
    end
  end

  # ---- the marketing kit link's place ----------------------------------------

  def test_the_kit_link_goes_last_in_company_else_the_brand_block_and_never_twice
    place = lambda do |facts|
      found = Studio::SiteFooter.resolve({ name: "Example Co" }.merge(facts), nil, marketing_kit: "/marketing-kit")
      [found[:columns].map { |column| column[:links].map { |row| row[:label] } }, found[:marketing_kit]&.fetch(:label)]
    end

    assert_equal [[["Home", "Marketing Kit"], ["Terms"]], nil],
                 place.({ columns: [["company", [["Home", "/"]]], ["Legal", [["Terms", "/terms"]]]] })
    assert_equal [[["Home"]], "Marketing Kit"], place.({ columns: [["Explore", [["Home", "/"]]]] })
    assert_equal [[], "Marketing Kit"], place.({})
    assert_equal [[["Kit"]], nil], place.({ columns: [["Company", [["Kit", "/marketing-kit"]]]] })
    assert_equal [[["Home"]], nil], place.({ marketing_kit: false, columns: [["Company", [["Home", "/"]]]] })
  end
end
