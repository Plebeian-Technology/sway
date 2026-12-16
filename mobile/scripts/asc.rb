#!/usr/bin/env ruby
# frozen_string_literal: true

# @lat: [[local-store-uploads#Why the App Store Connect client mints its own token]]
# Usage:
#   asc.rb apps
#   asc.rb app-id <bundle id>
#   asc.rb get <path>
#   asc.rb status <bundle id>
#   asc.rb sync-listing <bundle id> [listing.md] [--dry-run]
#   asc.rb upload-screenshots <bundle id> [dir] [--replace] [--dry-run]

require "base64"
require "digest"
require "json"
require "net/http"
require "openssl"
require "uri"

module AscClient
  HOST = "api.appstoreconnect.apple.com"
  KEY_DIRS = ["./private_keys", "#{Dir.home}/private_keys", "#{Dir.home}/.private_keys",
    "#{Dir.home}/.appstoreconnect/private_keys"].freeze
  EDITABLE_VERSION_STATES = %w[
    PREPARE_FOR_SUBMISSION
    DEVELOPER_REJECTED
    REJECTED
    METADATA_REJECTED
    WAITING_FOR_REVIEW
  ].freeze
  DISPLAY_TYPES_BY_DIMENSIONS = {
    [1290, 2796] => "APP_IPHONE_67",
    [1320, 2868] => "APP_IPHONE_67",
    [2796, 1290] => "APP_IPHONE_67",
    [2868, 1320] => "APP_IPHONE_67",
    [1284, 2778] => "APP_IPHONE_65",
    [1242, 2688] => "APP_IPHONE_65",
    [2778, 1284] => "APP_IPHONE_65",
    [2688, 1242] => "APP_IPHONE_65",
    [1179, 2556] => "APP_IPHONE_61",
    [1170, 2532] => "APP_IPHONE_61",
    [2556, 1179] => "APP_IPHONE_61",
    [2532, 1170] => "APP_IPHONE_61",
    [1242, 2208] => "APP_IPHONE_55",
    [2208, 1242] => "APP_IPHONE_55"
  }.freeze
  PNG_MAGIC = "\x89PNG\r\n\x1a\n".b.freeze

  module_function

  def die(message)
    warn "asc.rb: #{message}"
    exit 1
  end

  def key_id
    ENV["APP_STORE_CONNECT_API_KEY_ID"] || die("APP_STORE_CONNECT_API_KEY_ID is unset")
  end

  def issuer_id
    ENV["APP_STORE_CONNECT_ISSUER_ID"] || die("APP_STORE_CONNECT_ISSUER_ID is unset")
  end

  def key_path
    found = KEY_DIRS.map { |dir| File.join(dir, "AuthKey_#{key_id}.p8") }.find { |path| File.size?(path) }
    found || die("no AuthKey_#{key_id}.p8 in #{KEY_DIRS.join(", ")}")
  end

  def bearer_token
    now = Time.now.to_i
    header = {alg: "ES256", kid: key_id, typ: "JWT"}
    claims = {iss: issuer_id, iat: now, exp: now + 1200, aud: "appstoreconnect-v1"}
    signing_input = [header, claims].map { |part| Base64.urlsafe_encode64(JSON.dump(part), padding: false) }.join(".")

    key = OpenSSL::PKey::EC.new(File.read(key_path))
    der = key.sign(OpenSSL::Digest.new("SHA256"), signing_input)
    r, s = OpenSSL::ASN1.decode(der).value.map { |v| v.value.to_s(2).rjust(32, "\x00") }
    "#{signing_input}.#{Base64.urlsafe_encode64(r + s, padding: false)}"
  end

  def request_json(method, path, body: nil)
    uri = URI("https://#{HOST}#{path}")
    klass = case method
    when :get then Net::HTTP::Get
    when :post then Net::HTTP::Post
    when :patch then Net::HTTP::Patch
    when :delete then Net::HTTP::Delete
    else raise ArgumentError, "Unsupported HTTP method: #{method}"
    end

    req = klass.new(uri)
    req["Authorization"] = "Bearer #{bearer_token}"
    if body
      req["Content-Type"] = "application/json"
      req.body = JSON.dump(body)
    end

    response = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |http| http.request(req) }
    die("#{method.upcase} #{path} returned #{response.code}\n#{response.body}") unless response.is_a?(Net::HTTPSuccess)
    return nil if response.body.to_s.empty?

    JSON.parse(response.body)
  end

  def get(path)
    request_json(:get, path)
  end

  def post(path, body)
    request_json(:post, path, body: body)
  end

  def patch(path, body)
    request_json(:patch, path, body: body)
  end

  def delete(path)
    request_json(:delete, path)
  end

  def put_chunk(url, headers, bytes)
    uri = URI(url)
    req = Net::HTTP::Put.new(uri)
    Array(headers).each { |h| req[h["name"]] = h["value"] }
    req.body = bytes
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https") { |http| http.request(req) }
    die("PUT #{uri.host}#{uri.path} returned #{response.code}\n#{response.body}") unless response.is_a?(Net::HTTPSuccess)
  end

  def resolve_app_id(bundle_id)
    row = Array(get("/v1/apps?limit=200&fields[apps]=bundleId")["data"])
      .find { |app| app.dig("attributes", "bundleId") == bundle_id }
    die("this key reaches no app with bundle id #{bundle_id}") if row.nil?
    row["id"]
  end

  def find_ios_version(app_id, allow_missing: false)
    versions = Array(get("/v1/apps/#{app_id}/appStoreVersions?filter[platform]=IOS&limit=10")["data"])
    if versions.empty?
      return nil if allow_missing

      die("no iOS App Store version found for app #{app_id}. Create a draft before updating its metadata or screenshots.")
    end
    editable = versions.find { |v| EDITABLE_VERSION_STATES.include?(v.dig("attributes", "appStoreState")) }
    editable || versions.first
  end

  def create_ios_version(app_id, version_string)
    post("/v1/appStoreVersions", {
      data: {
        type: "appStoreVersions",
        attributes: {platform: "IOS", versionString: version_string, releaseType: "MANUAL"},
        relationships: {app: {data: {type: "apps", id: app_id}}}
      }
    }).fetch("data")
  end

  def find_localization(list, preferred_locale: "en-US")
    list.find { |loc| loc.dig("attributes", "locale") == preferred_locale } || list.first
  end

  def png_info(path)
    header = File.binread(path, 26)
    raise ArgumentError, "#{path}: file too small to be a PNG" if header.nil? || header.bytesize < 26
    raise ArgumentError, "#{path}: not a PNG file" unless header.byteslice(0, 8) == PNG_MAGIC
    raise ArgumentError, "#{path}: missing IHDR chunk" unless header.byteslice(12, 4) == "IHDR".b

    width, height, bit_depth, color_type = header.byteslice(16, 10).unpack("NNCC")
    has_alpha = color_type == 4 || color_type == 6
    {width: width, height: height, bit_depth: bit_depth, color_type: color_type, has_alpha: has_alpha}
  end

  def display_type_for_dimensions(width, height)
    DISPLAY_TYPES_BY_DIMENSIONS[[width, height]]
  end

  def extract_bullet_value(text, label_pattern)
    match = text.match(/^\s*-\s*\*\*#{label_pattern}:\*\*\s*(.+)$/)
    return nil unless match

    value = match[1].strip
    return nil if value.empty? || value.start_with?("(")

    value
  end

  def extract_url_bullet(text, label_pattern)
    raw = extract_bullet_value(text, label_pattern)
    return nil unless raw

    url = raw.split(/\s+/).first
    url&.start_with?("https://") ? url : nil
  end

  def extract_section_body(text, heading_pattern)
    match = text.match(/^##\s+#{heading_pattern}[^\n]*\n+(.*?)(?=\n##\s+|\z)/m)
    return nil unless match

    match[1].strip
  end

  def parse_listing_markdown(markdown)
    {
      subtitle: extract_bullet_value(markdown, "Subtitle[^:]*"),
      copyright: extract_bullet_value(markdown, "Copyright"),
      promotional_text: extract_section_body(markdown, "Promotional Text"),
      description: extract_section_body(markdown, "Description"),
      keywords: extract_section_body(markdown, "Keywords"),
      marketing_url: extract_url_bullet(markdown, "Marketing URL"),
      support_url: extract_url_bullet(markdown, "Support URL"),
      privacy_policy_url: extract_url_bullet(markdown, "Privacy Policy URL")
    }.compact
  end

  def run_status(bundle_id)
    app_id = resolve_app_id(bundle_id)
    version = find_ios_version(app_id, allow_missing: true)
    puts "App: #{bundle_id} (id #{app_id})"
    unless version
      puts "iOS Version: none. Create a draft before syncing the listing."
      return
    end

    version_attrs = version["attributes"] || {}
    ver_locs = Array(get("/v1/appStoreVersions/#{version["id"]}/appStoreVersionLocalizations")["data"])
    ver_loc = find_localization(ver_locs)
    ver_loc_attrs = ver_loc ? (ver_loc["attributes"] || {}) : {}

    infos = Array(get("/v1/apps/#{app_id}/appInfos?limit=10")["data"])
    info = infos.first
    info_locs = info ? Array(get("/v1/appInfos/#{info["id"]}/appInfoLocalizations")["data"]) : []
    info_loc = find_localization(info_locs)
    info_loc_attrs = info_loc ? (info_loc["attributes"] || {}) : {}

    sets = ver_loc ? Array(get("/v1/appStoreVersionLocalizations/#{ver_loc["id"]}/appScreenshotSets?include=appScreenshots")["data"]) : []
    version_detail = get("/v1/appStoreVersions/#{version["id"]}?include=build")
    build = Array(version_detail["included"]).find { |item| item["type"] == "builds" }

    puts "iOS Version: #{version_attrs["versionString"]} (#{version_attrs["appStoreState"]})"
    puts "Attached build: #{build ? build.dig("attributes", "version") : "none"}"
    puts "Copyright: #{version_attrs["copyright"] || "(missing)"}"
    puts "Subtitle: #{info_loc_attrs["subtitle"] || "(missing)"}"
    puts "Privacy Policy URL: #{info_loc_attrs["privacyPolicyUrl"] || "(missing)"}"
    puts "Support URL: #{ver_loc_attrs["supportUrl"] || "(missing)"}"
    puts "Marketing URL: #{ver_loc_attrs["marketingUrl"] || "(missing)"}"
    puts "Keywords: #{ver_loc_attrs["keywords"] || "(missing)"}"
    puts "Promotional Text: #{ver_loc_attrs["promotionalText"] ? "#{ver_loc_attrs["promotionalText"].length} chars" : "(missing)"}"
    puts "Description: #{ver_loc_attrs["description"] ? "#{ver_loc_attrs["description"].length} chars" : "(missing)"}"
    if sets.empty?
      puts "Screenshots: none"
    else
      sets.each do |set|
        count = Array(set.dig("relationships", "appScreenshots", "data")).length
        puts "Screenshots (#{set.dig("attributes", "screenshotDisplayType")}): #{count}"
      end
    end
  end

  def run_sync_listing(bundle_id, listing_path, dry_run:)
    die("listing file not found: #{listing_path}") unless File.file?(listing_path)
    parsed = parse_listing_markdown(File.read(listing_path))
    die("no listing fields parsed from #{listing_path}") if parsed.empty?

    version_attrs = {}
    version_attrs[:copyright] = parsed[:copyright] if parsed[:copyright]

    ver_loc_attrs = {}
    ver_loc_attrs[:description] = parsed[:description] if parsed[:description]
    ver_loc_attrs[:keywords] = parsed[:keywords] if parsed[:keywords]
    ver_loc_attrs[:promotionalText] = parsed[:promotional_text] if parsed[:promotional_text]
    ver_loc_attrs[:supportUrl] = parsed[:support_url] if parsed[:support_url]
    ver_loc_attrs[:marketingUrl] = parsed[:marketing_url] if parsed[:marketing_url]

    info_loc_attrs = {}
    info_loc_attrs[:subtitle] = parsed[:subtitle] if parsed[:subtitle]
    info_loc_attrs[:privacyPolicyUrl] = parsed[:privacy_policy_url] if parsed[:privacy_policy_url]

    if dry_run
      puts JSON.pretty_generate(
        bundle_id: bundle_id,
        listing_path: listing_path,
        appStoreVersion: version_attrs,
        appStoreVersionLocalization: ver_loc_attrs,
        appInfoLocalization: info_loc_attrs
      )
      return
    end

    app_id = resolve_app_id(bundle_id)
    version = find_ios_version(app_id)
    ver_loc = find_localization(Array(get("/v1/appStoreVersions/#{version["id"]}/appStoreVersionLocalizations")["data"]))

    infos = Array(get("/v1/apps/#{app_id}/appInfos?limit=10")["data"])
    info = infos.first
    info_loc = info ? find_localization(Array(get("/v1/appInfos/#{info["id"]}/appInfoLocalizations")["data"])) : nil

    unless version_attrs.empty?
      patch("/v1/appStoreVersions/#{version["id"]}", {
        data: {type: "appStoreVersions", id: version["id"], attributes: version_attrs}
      })
      puts "Updated appStoreVersion #{version["id"]}: #{version_attrs.keys.join(", ")}"
    end

    if ver_loc.nil?
      created = post("/v1/appStoreVersionLocalizations", {
        data: {
          type: "appStoreVersionLocalizations",
          attributes: ver_loc_attrs.merge(locale: "en-US"),
          relationships: {appStoreVersion: {data: {type: "appStoreVersions", id: version["id"]}}}
        }
      }).fetch("data")
      puts "Created US English appStoreVersionLocalization #{created.fetch("id")}"
    elsif !ver_loc_attrs.empty?
      patch("/v1/appStoreVersionLocalizations/#{ver_loc["id"]}", {
        data: {type: "appStoreVersionLocalizations", id: ver_loc["id"], attributes: ver_loc_attrs}
      })
      puts "Updated appStoreVersionLocalization #{ver_loc["id"]}: #{ver_loc_attrs.keys.join(", ")}"
    end

    if info_loc && !info_loc_attrs.empty?
      patch("/v1/appInfoLocalizations/#{info_loc["id"]}", {
        data: {type: "appInfoLocalizations", id: info_loc["id"], attributes: info_loc_attrs}
      })
      puts "Updated appInfoLocalization #{info_loc["id"]}: #{info_loc_attrs.keys.join(", ")}"
    end
  end

  def run_upload_screenshots(bundle_id, shots_dir, replace:, dry_run:)
    die("screenshots directory not found: #{shots_dir}") unless File.directory?(shots_dir)
    files = Dir.glob(File.join(shots_dir, "*.png")).sort
    die("no .png screenshots found in #{shots_dir}") if files.empty?

    grouped = Hash.new { |h, k| h[k] = [] }
    files.each do |file|
      info = png_info(file)
      if info[:has_alpha]
        die("#{file} has an alpha channel (color_type=#{info[:color_type]}); App Store Connect requires RGB PNGs without alpha")
      end
      display_type = display_type_for_dimensions(info[:width], info[:height])
      if display_type.nil?
        die("#{file} is #{info[:width]}x#{info[:height]}, which does not match a supported iPhone App Store Connect display size")
      end
      grouped[display_type] << {path: file, name: File.basename(file), size: File.size(file), info: info}
    end

    if dry_run
      grouped.each do |display_type, items|
        puts "#{display_type} (#{items.length} screenshots):"
        items.each { |item| puts "  - #{item[:name]} (#{item[:info][:width]}x#{item[:info][:height]}, #{item[:size]} bytes)" }
      end
      return
    end

    app_id = resolve_app_id(bundle_id)
    version = find_ios_version(app_id)
    ver_loc = find_localization(Array(get("/v1/appStoreVersions/#{version["id"]}/appStoreVersionLocalizations")["data"]))
    die("no appStoreVersionLocalization found for version #{version["id"]}") if ver_loc.nil?

    existing_sets = Array(get("/v1/appStoreVersionLocalizations/#{ver_loc["id"]}/appScreenshotSets")["data"])

    grouped.each do |display_type, items|
      set = existing_sets.find { |s| s.dig("attributes", "screenshotDisplayType") == display_type }
      if set.nil?
        created = post("/v1/appScreenshotSets", {
          data: {
            type: "appScreenshotSets",
            attributes: {screenshotDisplayType: display_type},
            relationships: {
              appStoreVersionLocalization: {
                data: {type: "appStoreVersionLocalizations", id: ver_loc["id"]}
              }
            }
          }
        })
        set = created["data"]
        puts "Created screenshot set #{set["id"]} for #{display_type}"
      end

      if replace
        old_shots = Array(get("/v1/appScreenshotSets/#{set["id"]}/appScreenshots")["data"])
        old_shots.each do |shot|
          delete("/v1/appScreenshots/#{shot["id"]}")
          puts "Deleted existing screenshot #{shot["id"]} (#{shot.dig("attributes", "fileName")})"
        end
      end

      items.each do |item|
        bytes = File.binread(item[:path])
        reserved = post("/v1/appScreenshots", {
          data: {
            type: "appScreenshots",
            attributes: {fileSize: item[:size], fileName: item[:name]},
            relationships: {
              appScreenshotSet: {data: {type: "appScreenshotSets", id: set["id"]}}
            }
          }
        })["data"]

        Array(reserved.dig("attributes", "uploadOperations")).each do |op|
          chunk = bytes.byteslice(op["offset"], op["length"])
          put_chunk(op["url"], op["requestHeaders"], chunk)
        end

        patch("/v1/appScreenshots/#{reserved["id"]}", {
          data: {
            type: "appScreenshots",
            id: reserved["id"],
            attributes: {
              uploaded: true,
              sourceFileChecksum: Digest::MD5.hexdigest(bytes)
            }
          }
        })
        puts "Uploaded #{item[:name]} (#{display_type}, #{item[:info][:width]}x#{item[:info][:height]})"
      end
    end
  end

  def run(argv)
    cmd = argv[0]
    args = argv[1..] || []
    dry_run = args.include?("--dry-run")
    replace = args.include?("--replace")
    positional = args.reject { |a| a.start_with?("--") }

    case cmd
    when "apps"
      rows = Array(get("/v1/apps?limit=200&fields[apps]=name,bundleId,sku")["data"])
      die("this key authenticates but can see no apps at all") if rows.empty?
      rows.each do |app|
        attributes = app["attributes"] || {}
        puts format("%-12s %-28s %s", app["id"], attributes["bundleId"], attributes["name"])
      end
    when "app-id"
      bundle_id = positional[0] || die("usage: asc.rb app-id <bundle id>")
      puts resolve_app_id(bundle_id)
    when "get"
      puts JSON.pretty_generate(get(positional[0] || die("usage: asc.rb get <path>")))
    when "status"
      bundle_id = positional[0] || ENV["APPLE_BUNDLE_ID"] || die("usage: asc.rb status <bundle id>")
      run_status(bundle_id)
    when "sync-listing"
      bundle_id = positional[0] || ENV["APPLE_BUNDLE_ID"] || die("usage: asc.rb sync-listing <bundle id> [listing.md] [--dry-run]")
      listing_path = positional[1] || File.expand_path("../store/app-store/listing.md", __dir__)
      run_sync_listing(bundle_id, listing_path, dry_run: dry_run)
    when "upload-screenshots"
      bundle_id = positional[0] || ENV["APPLE_BUNDLE_ID"] || die("usage: asc.rb upload-screenshots <bundle id> [dir] [--replace] [--dry-run]")
      shots_dir = positional[1] || File.expand_path("../assets/store/ios-screenshots", __dir__)
      run_upload_screenshots(bundle_id, shots_dir, replace: replace, dry_run: dry_run)
    else
      die("usage: asc.rb apps | app-id <bundle id> | get <path> | status <bundle id> | sync-listing <bundle id> [listing.md] [--dry-run] | upload-screenshots <bundle id> [dir] [--replace] [--dry-run]")
    end
  end
end

AscClient.run(ARGV) if $PROGRAM_NAME == __FILE__
