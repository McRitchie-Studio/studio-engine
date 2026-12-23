# frozen_string_literal: true

require "securerandom"
require_relative "local_path"

module Studio
  # Pure-Ruby helpers behind the Studio::Link model — token minting, the kind
  # rules, and the input sanitizers. Kept free of ActiveRecord so it loads (and
  # unit-tests) without a database, mirroring the other lib/studio/*.rb pure
  # classes. The AR model (app/models/studio/link.rb) delegates to this.
  module LinkToken
    # The kinds of link that share the studio_links table + the /l/<token>
    # entry point.
    #   magic_link — single-use, short-lived passwordless sign-in / sign-up
    #   referral   — reusable, non-expiring share link owned by a User
    #   local_review — a DEVELOPMENT-ONLY sign-in link for a desk's page under
    #                  review: never expires, signs in on every click. Minted
    #                  only by Studio::LocalReviewsController behind
    #                  Studio.local_tool_enabled?, refused in production at mint
    #                  AND at redeem (Studio::Link.local_review_allowed?), and
    #                  redeemed only from a loopback request.
    KINDS = %w[magic_link referral local_review].freeze

    # Kinds that SIGN SOMEONE IN through the /l/<token> click flow (the
    # interstitial GET, then the POST). Referral links only redirect.
    SIGN_IN_KINDS = %w[magic_link local_review].freeze

    # The development-only kinds. Production refuses to mint or redeem them.
    DEVELOPMENT_ONLY_KINDS = %w[local_review].freeze

    # Kinds burned on first successful consume. Referral links are reusable, so
    # they are deliberately NOT single-use.
    SINGLE_USE_KINDS = %w[magic_link].freeze

    # THE HOUSE TOKEN STANDARD: 12 random bytes → exactly 16 URL-safe
    # characters (e.g. "PP-PDbEj5V3-aNh4"). 96 bits of entropy — short enough
    # that the whole link fits on one line of an email, far too large to
    # brute-force, especially for a single-use token that expires in minutes.
    #
    # 16 sits mid-range in the house bound of 10-20 characters (TOKEN_LENGTH_
    # BOUNDS), which is the number a reader should sanity-check a link against.
    # urlsafe_base64 emits 4 characters per 3 bytes with no padding, so the
    # length is exact, not approximate — every token is the same width.
    TOKEN_BYTES  = 12
    TOKEN_LENGTH = 16
    TOKEN_LENGTH_BOUNDS = (10..20).freeze
    TOKEN_FORMAT = /\A[A-Za-z0-9_-]+\z/

    module_function

    # A fresh URL-safe token. urlsafe_base64 emits only [A-Za-z0-9_-], so the
    # token satisfies the %r{[^/]+} route constraint and survives URL generation
    # without extra encoding.
    def generate
      SecureRandom.urlsafe_base64(TOKEN_BYTES)
    end

    def kind?(kind)
      KINDS.include?(kind.to_s)
    end

    def single_use?(kind)
      SINGLE_USE_KINDS.include?(kind.to_s)
    end

    def sign_in?(kind)
      SIGN_IN_KINDS.include?(kind.to_s)
    end

    def development_only?(kind)
      DEVELOPMENT_ONLY_KINDS.include?(kind.to_s)
    end

    def normalize_email(email)
      email.to_s.strip.downcase
    end

    # Only local paths survive (Studio::LocalPath: one leading "/", no
    # backslash, no control character); protocol-relative ("//evil", "/\evil"),
    # absolute URLs, and blanks collapse to nil so callers fall back to a safe
    # default redirect.
    def sanitize_path(path)
      p = path.to_s
      Studio::LocalPath.local?(p) ? p : nil
    end
  end
end
