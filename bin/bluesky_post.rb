#!/usr/bin/env ruby
# ABOUTME: Announces new blog posts on Bluesky, once each, with a link card.
# ABOUTME: Reads the built _site/bluesky.json; run by the deploy workflow.

require "cgi"
require "json"
require "net/http"
require "time"
require "uri"

module BlueskyAnnounce
  # Posts dated before this are never announced, so old posts can be added quietly.
  START_DATE = Time.parse("2026-11-29T00:00:00-08:00")
  # Posts older than this are never announced, which bounds the duplicate check.
  MAX_AGE_DAYS = 30
  # Safety cap so a bug can never flood the account.
  MAX_PER_RUN = 2
  MAX_TEXT_LENGTH = 300
  ENTRYWAY = "https://bsky.social"
  TID_ALPHABET = "234567abcdefghijklmnopqrstuvwxyz"

  module_function

  # Posts eligible to announce, oldest first.
  def candidates(posts, now:)
    oldest = now - MAX_AGE_DAYS * 86_400
    posts
      .map { |p| p.merge("time" => Time.parse(p["date"])) }
      .select { |p| p["time"] >= START_DATE && p["time"] >= oldest && p["time"] <= now }
      .sort_by { |p| p["time"] }
  end

  # When a record was really written, from its key. Backdated posts keep a true key.
  def tid_time(rkey)
    return nil unless rkey.is_a?(String) && rkey.length == 13 && rkey.each_char.all? { |c| TID_ALPHABET.include?(c) }

    value = rkey.each_char.reduce(0) { |acc, c| (acc << 5) | TID_ALPHABET.index(c) }
    Time.at((value >> 10) / 1_000_000.0)
  end

  def normalize_url(url)
    url.to_s.strip.sub(%r{/+\z}, "").sub(/\Ahttp:/, "https:")
  end

  # Every URL a Bluesky post record links to, via its card or inline links.
  def linked_urls(record)
    urls = [record.dig("embed", "external", "uri")]
    Array(record["facets"]).each do |facet|
      Array(facet["features"]).each { |feature| urls << feature["uri"] }
    end
    urls.compact.map { |u| normalize_url(u) }
  end

  def build_record(post, now:)
    title = CGI.unescapeHTML(post["title"].to_s).strip
    text = title.length > MAX_TEXT_LENGTH ? "#{title[0, MAX_TEXT_LENGTH - 1]}…" : title
    {
      "$type" => "app.bsky.feed.post",
      "text" => text,
      "createdAt" => now.utc.iso8601(3),
      "langs" => ["en"],
      "embed" => {
        "$type" => "app.bsky.embed.external",
        "external" => {
          "uri" => post["url"],
          "title" => title,
          "description" => CGI.unescapeHTML(post["description"].to_s).strip
        }
      }
    }
  end

  def request(method, url, body: nil, token: nil)
    uri = URI(url)
    req = (method == :post ? Net::HTTP::Post : Net::HTTP::Get).new(uri)
    req["Authorization"] = "Bearer #{token}" if token
    if body
      req["Content-Type"] = "application/json"
      req.body = JSON.generate(body)
    end
    res = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 15, read_timeout: 30) do |http|
      http.request(req)
    end
    raise "#{method.upcase} #{uri.path} failed: #{res.code} #{res.body}" unless res.is_a?(Net::HTTPSuccess)

    JSON.parse(res.body)
  end

  def login(handle, password)
    session = request(:post, "#{ENTRYWAY}/xrpc/com.atproto.server.createSession",
                      body: { "identifier" => handle, "password" => password })
    services = Array(session.dig("didDoc", "service"))
    pds = services.find { |s| s["id"].to_s.end_with?("#atproto_pds") }&.dig("serviceEndpoint")
    { did: session["did"], token: session["accessJwt"], pds: pds || ENTRYWAY }
  end

  # URLs linked from the account's own posts written since the given time.
  def announced_urls(session, since:)
    urls = []
    cursor = nil
    50.times do
      query = { "repo" => session[:did], "collection" => "app.bsky.feed.post", "limit" => 100 }
      query["cursor"] = cursor if cursor
      page = request(:get, "#{session[:pds]}/xrpc/com.atproto.repo.listRecords?#{URI.encode_www_form(query)}",
                     token: session[:token])
      records = page["records"] || []
      records.each { |r| urls.concat(linked_urls(r["value"] || {})) }
      last_written = records.last && tid_time(records.last["uri"].to_s.split("/").last)
      cursor = page["cursor"]
      return urls if records.empty? || cursor.nil? || (last_written && last_written < since)
    end
    raise "Gave up reading Bluesky history; not posting, to avoid duplicates."
  end

  # Wait for the deploy to be served, so the announced link never 404s.
  def live?(url, attempts: 20, delay: 15)
    attempts.times do |i|
      begin
        res = Net::HTTP.get_response(URI(url))
        return true if res.is_a?(Net::HTTPSuccess)
      rescue StandardError => e
        warn "  #{url}: #{e.message}"
      end
      sleep delay unless i == attempts - 1
    end
    false
  end

  def run(path:, env:, now: Time.now)
    dry_run = !env["DRY_RUN"].to_s.empty?
    pending = candidates(JSON.parse(File.read(path)), now: now)
    if pending.empty?
      puts "No recent posts to announce."
      return
    end

    handle = env["BSKY_HANDLE"].to_s
    password = env["BSKY_APP_PASSWORD"].to_s
    if handle.empty? || password.empty?
      puts "BSKY_HANDLE / BSKY_APP_PASSWORD not set; skipping."
      pending.each { |p| puts "  would consider: #{p["title"]} (#{p["url"]})" } if dry_run
      return
    end

    session = login(handle, password)
    seen = announced_urls(session, since: pending.first["time"] - 86_400)
    pending.reject! { |p| seen.include?(normalize_url(p["url"])) }
    puts "Nothing new to announce." if pending.empty?

    pending.first(MAX_PER_RUN).each do |post|
      record = build_record(post, now: Time.now)
      if dry_run
        puts "Would post: #{JSON.pretty_generate(record)}"
      elsif !live?(post["url"])
        puts "Not live yet, will retry next run: #{post["url"]}"
      else
        created = request(:post, "#{session[:pds]}/xrpc/com.atproto.repo.createRecord", token: session[:token],
                          body: { "repo" => session[:did], "collection" => "app.bsky.feed.post", "record" => record })
        puts "Announced #{post["url"]} as #{created["uri"]}"
      end
    end
  end
end

if $PROGRAM_NAME == __FILE__
  BlueskyAnnounce.run(path: ARGV[0] || "_site/bluesky.json", env: ENV)
end
