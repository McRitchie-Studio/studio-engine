# frozen_string_literal: true

module Studio
  # GET /_studio/local_review?email=<who>&return_to=<path> — the LOCAL half of
  # the task board's WAITING APPROVAL button.
  #
  # Why it must live here, on the local app. A magic link signs the recipient
  # into the app that MINTED it: the token is a row (or a signed blob) in that
  # app's own store, and Studio::LinkToken.sanitize_path keeps `return_to` a
  # same-origin PATH. So a link minted by the production board can only ever
  # land on production — no matter what host the path belongs to. The board
  # therefore stops minting and REDIRECTS here, to the local server named by the
  # task's local_url, which mints in its own database and lands the operator
  # signed-in on the page under review.
  #
  # It mints for whatever email it is handed, unauthenticated — so it is bound
  # to the same floor as the local email inbox (Studio::LocalEmailsController):
  # never in production, and only for a loopback request. That is the same
  # exposure the inbox already carries, which hands every captured sign-in link
  # to any local reader. It is a development desk convenience; it is not a
  # sign-in path.
  #
  # It also PROVISIONS the account before minting, at Studio.local_review_role
  # (default "admin"). The email the board hands over is the operator's
  # PRODUCTION address, and a fresh worktree database has never seen it — so
  # without this the consume takes Studio::LinkConsumption#sign_up_new, creates
  # him at the default role ("viewer"), and `require_admin` on the page under
  # review redirects him to "/". The sign-in SUCCEEDS and he never sees the
  # page, which is what made the failure so quiet: a seeded admin works, so only
  # the operator's real address ever hit it.
  #
  # The link is the standard /l/<token> form, with return_to stored in the
  # Studio::Link row, and it lives for Studio.local_review_ttl (default 24
  # hours) rather than the 15-minute Studio.magic_link_ttl: agents hand these
  # links to the operator in chat, where one can wait hours for a click. It is
  # still single-use. Both answers (the redirect and the .json) mint the same way.
  #
  # `?forever=1` mints the FOREVER kind instead (Studio::Link
  # .create_local_review_link, kind local_review): no expiry, and it signs in on
  # every click. `bin/task begin` saves it on the task so the board's Local URL
  # card is one click in, every time. How a stray one is contained:
  #   * minted only here, behind the floor below (never production, loopback only);
  #   * refused at redeem in production by the model (#live? / #consume!), and
  #     off loopback by Studio::LinkConsumption#local_review_gate;
  #   * its row lives in the desk's own development database, which desk
  #     removal drops, so the link dies with its desk.
  class LocalReviewsController < ApplicationController
    include Studio::MagicLinkIssuing

    skip_before_action :require_authentication, raise: false

    before_action :require_local_development!

    def show
      email = reviewer_email
      return redirect_to(login_path, alert: MISSING_EMAIL) unless email.match?(URI::MailTo::EMAIL_REGEXP)

      # Provision BEFORE minting, so the consume finds an existing account and
      # takes sign_in_existing rather than sign_up_new-at-the-default-role.
      provision_reviewer(email)

      # return_to is passed through raw: the store sanitizes it to a same-origin
      # path on the way in (Studio::Link.create_magic_link calls
      # Studio::LinkToken.sanitize_path). Re-sanitizing here would be a second
      # spelling of a rule that already has one owner — and a mutation run
      # confirmed it guards nothing the store does not already guard.
      token =
        if forever?
          issue_forever_link(email, params[:return_to])
        else
          issue_magic_link(email, params[:return_to], ttl: Studio.local_review_ttl)
        end
      return render_minted_json(token) if request.format.json?

      redirect_to magic_link_url_for(token), allow_other_host: false
    end

    private

    MISSING_EMAIL = "Add ?email=<your address> to mint a local review link."

    def forever?
      ActiveModel::Type::Boolean.new.cast(params[:forever]) == true
    end

    # A host that has not installed the widening migration
    # (AddLocalReviewToStudioLinksKindCheck) refuses the local_review kind at its
    # CHECK. That must not break the mint: it falls back to the 24-hour link, and
    # the answer's `forever: false` and expiry say so.
    def issue_forever_link(email, return_to)
      Studio::Link.create_local_review_link(email: email, return_to: return_to).token
    rescue ActiveRecord::CheckViolation => e
      Rails.logger.warn(
        "[Studio::LocalReviewsController] forever link refused by the database (#{e.class}); " \
        "minting the 24-hour link. Run bin/rails studio_engine:install:migrations && bin/rails db:migrate."
      )
      issue_magic_link(email, return_to, ttl: Studio.local_review_ttl)
    end

    # GET /_studio/local_review.json — the SAME mint, answered as data instead of
    # a redirect, so the task board's Magic Link card can SHOW the link it minted
    # (the operator asked to see the token, not only to be sent through it).
    #
    # The board is another origin (the production hub, or another desk's port),
    # so its page can read this answer only through CORS. The allow-list is
    # Studio.local_review_board_origins plus any loopback origin; every other
    # origin gets no Access-Control-Allow-Origin, so a stranger's page that
    # fires this GET mints a row it can never read. The floor above still holds:
    # never in production, loopback requests only.
    #
    # Access-Control-Allow-Private-Network answers Chrome's local-network check
    # for a public page reading a loopback server.
    def render_minted_json(token)
      origin = request.headers["Origin"].to_s
      if board_origin_allowed?(origin)
        response.set_header("Access-Control-Allow-Origin", origin)
        response.set_header("Access-Control-Allow-Private-Network", "true")
      end
      response.set_header("Vary", "Origin")
      response.set_header("Cache-Control", "no-store")
      link = Studio::Link.find_by(token: token)
      # `kind` and `forever` let a caller tell the forever link from the 24-hour
      # one; an engine that predates the forever kind answers neither, which is
      # how bin/magic-link knows to label the link with its expiry instead.
      render json: { url: magic_link_url_for(token), expires_at: link&.expires_at&.utc&.iso8601,
                     kind: link&.kind, forever: link.present? && link.expires_at.nil? }
    end

    def board_origin_allowed?(origin)
      return false if origin.empty?
      return true if Array(Studio.local_review_board_origins).include?(origin)

      uri = URI.parse(origin)
      %w[http https].include?(uri.scheme) && Studio::LOOPBACK_ORIGIN_HOSTS.include?(uri.host)
    rescue URI::InvalidURIError
      false
    end

    # WHO to sign in, in priority order:
    #
    #   1. `?email=` — an explicit caller still wins.
    #   2. `Studio.local_review_email` — the app's declared desk operator.
    #   3. the first admin in this database — the seeded operator, by id.
    #
    # The board deliberately stops at (1) being ABSENT. Its WAITING APPROVAL CTA
    # is a public, sign-in-free redirect, so an email in that URL would be an
    # address published on a public page for anyone to read. The local stack is
    # the right place to answer "who is at this desk": it is the machine the
    # reviewer is sitting at, and it already knows its own operator.
    def reviewer_email
      Studio::LinkToken.normalize_email(
        params[:email].presence || Studio.local_review_email.presence || seeded_admin_email
      )
    end

    # The database's own first admin. Ordered by id so a re-seeded desk resolves
    # to the same person every time rather than to whoever was touched last.
    # Rescued because this runs before the mint on every click: a host with no
    # role column must fall through to MISSING_EMAIL, not a 500.
    def seeded_admin_email
      return nil unless User.respond_to?(:column_names) && User.column_names.include?("role")

      User.where(role: Studio.local_review_role.presence || "admin").order(:id).first&.email
    rescue StandardError => e
      Rails.logger.warn("[Studio::LocalReviewsController] no default reviewer: #{e.class}: #{e.message}")
      nil
    end

    # Find-or-create the reviewer and ensure Studio.local_review_role, so the
    # page under review actually RENDERS for whoever follows the link.
    #
    # Best-effort by design. Provisioning is an upgrade to the mint, not a
    # precondition of it: a host with an extra User validation must not turn the
    # review button into a 500 — it should still hand back a working sign-in
    # link, exactly as it did before this method existed. So a failure is logged
    # loudly and the mint proceeds. The end-to-end check that the operator
    # actually lands ON the page is the real gate; this is the thing that makes
    # it pass, not the thing that proves it.
    # `User` is referenced bare, with no defined?/const_defined? guard: those do
    # not agree with each other about a Zeitwerk autoload that has not fired
    # yet, and a guard that reads "absent" on a cold boot would skip
    # provisioning silently — the failure mode being fixed. Studio::LinkConsumption
    # already requires every consuming app to have User, so a genuinely missing
    # one is a NameError the rescue below logs like any other host mismatch.
    def provision_reviewer(email)
      user = User.find_by(email: email) || build_reviewer(email)
      role = Studio.local_review_role.presence
      user.role = role if role && user.respond_to?(:role=) && user.role != role
      user.save! if user.new_record? || user.changed?
      user
    rescue StandardError => e
      # No re-raise: see "best-effort" above. Logged at warn because a silent
      # miss here reappears as the exact symptom this endpoint exists to remove
      # — a successful sign-in that lands on the wrong page.
      Rails.logger.warn(
        "[Studio::LocalReviewsController] could not provision #{email}: #{e.class}: #{e.message}"
      )
      # An ErrorLog too, so the miss is on the page an operator reads. The
      # likeliest cause: Studio.local_review_role names a role this app's
      # Studio::Account list refuses.
      log_provisioning_failure(e)
      nil
    end

    # Best-effort as well: a host whose error_logs table is missing or broken
    # must not turn a logged miss into a failed mint.
    def log_provisioning_failure(error)
      ErrorLog.capture!(error) if defined?(::ErrorLog) && ::ErrorLog.respond_to?(:capture!)
    rescue StandardError => e
      Rails.logger.warn("[Studio::LocalReviewsController] could not log the miss: #{e.class}")
    end

    # A brand-new reviewer goes through the host's own new-user hook first, so
    # the account this endpoint creates is shaped like every other account in
    # the app (usernames, defaults, associations) — then the role is stamped on
    # top. Mirrors Studio::LinkConsumption#sign_up_new, which is the path this
    # provisioning is standing in for.
    def build_reviewer(email)
      User.new(email: email).tap { |user| Studio.configure_new_user.call(user) }
    end

    def require_local_development!
      head :not_found unless Studio.local_tool_enabled?(request_local: request.local?)
    end
  end
end
