#!/usr/bin/env ruby
# ABOUTME: Tests for bin/bluesky_post.rb. Run with: ruby bin/test_bluesky_post.rb
# ABOUTME: Covers post selection, duplicate detection and the record that gets posted.

require "minitest/autorun"
require "tempfile"
require_relative "bluesky_post"

class BlueskyAnnounceTest < Minitest::Test
  B = BlueskyAnnounce
  NOW = Time.parse("2026-12-10T12:00:00-08:00")

  def post(date, url = "https://laughingmeme.org/x/")
    { "title" => "T", "url" => url, "date" => date, "description" => "D" }
  end

  def test_skips_posts_before_start_date
    assert_empty B.candidates([post("2026-11-27T09:55:00-08:00")], now: NOW)
  end

  def test_includes_new_posts_oldest_first
    picked = B.candidates([post("2026-12-09T10:00:00-08:00", "b"), post("2026-12-01T10:00:00-08:00", "a")], now: NOW)
    assert_equal %w[a b], picked.map { |p| p["url"] }
  end

  def test_skips_posts_past_max_age_and_future_posts
    late = Time.parse("2027-03-01T12:00:00-08:00")
    assert_empty B.candidates([post("2026-12-09T10:00:00-08:00")], now: late)
    assert_empty B.candidates([post("2026-12-11T10:00:00-08:00")], now: NOW)
  end

  def test_tid_time_decodes_record_key
    micros = (Time.parse("2026-12-01T00:00:00Z").to_f * 1_000_000).to_i
    value = micros << 10
    rkey = 13.times.map { |i| B::TID_ALPHABET[(value >> (5 * (12 - i))) & 31] }.join
    assert_in_delta Time.parse("2026-12-01T00:00:00Z").to_f, B.tid_time(rkey).to_f, 0.001
    assert_nil B.tid_time("self")
  end

  def test_linked_urls_reads_cards_and_inline_links
    record = {
      "embed" => { "external" => { "uri" => "https://laughingmeme.org/a/" } },
      "facets" => [{ "features" => [{ "$type" => "app.bsky.richtext.facet#link", "uri" => "http://laughingmeme.org/b" }] }]
    }
    assert_equal %w[https://laughingmeme.org/a https://laughingmeme.org/b], B.linked_urls(record)
    assert_empty B.linked_urls({ "text" => "no links" })
  end

  def test_build_record_has_title_and_link_card
    record = B.build_record(post("2026-12-01T10:00:00-08:00").merge("title" => "Cats &amp; dogs"), now: NOW)
    assert_equal "Cats & dogs", record["text"]
    assert_equal "https://laughingmeme.org/x/", record.dig("embed", "external", "uri")
    assert_equal "D", record.dig("embed", "external", "description")
  end

  def test_build_record_truncates_long_titles
    record = B.build_record(post("2026-12-01T10:00:00-08:00").merge("title" => "x" * 400), now: NOW)
    assert_equal 300, record["text"].length
  end

  def test_run_does_nothing_without_credentials
    Tempfile.create("posts") do |f|
      f.write(JSON.generate([post("2026-12-09T10:00:00-08:00")]))
      f.flush
      out, = capture_io { B.run(path: f.path, env: {}, now: NOW) }
      assert_match(/not set; skipping/, out)
    end
  end
end
