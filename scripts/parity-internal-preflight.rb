#!/usr/bin/env ruby
require "base64"
require "json"
require "net/http"
require "openssl"
require "uri"

def require_value(condition, message)
  abort(message) unless condition
end
def encoded(obj)
  Base64.urlsafe_encode64(JSON.generate(obj), padding: false)
end
def token
  timestamp = Time.now.to_i
  key = OpenSSL::PKey.read(Base64.strict_decode64(ENV.fetch("APPSTORE_PRIVATE_KEY_BASE64").strip))
  header = encoded({ alg: "ES256", kid: ENV.fetch("APPSTORE_KEY_ID"), typ: "JWT" })
  body = encoded({ iss: ENV.fetch("APPSTORE_ISSUER_ID"), iat: timestamp, exp: timestamp + 600, aud: "appstoreconnect-v1" })
  message = "#{header}.#{body}"
  bytes = OpenSSL::ASN1.decode(key.sign("SHA256", message)).value.map { |value| [value.value.to_i.to_s(16).rjust(64, "0")].pack("H*") }.join
  "#{message}.#{Base64.urlsafe_encode64(bytes, padding: false)}"
end
def get(path, filters = {})
  uri = URI("https://api.appstoreconnect.apple.com/v1/#{path}")
  uri.query = URI.encode_www_form(filters) unless filters.empty?
  req = Net::HTTP::Get.new(uri)
  req["Authorization"] = "Bearer #{token}"
  req["Accept"] = "application/json"
  reply = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 15, read_timeout: 30) { |http| http.request(req) }
  require_value(reply.is_a?(Net::HTTPSuccess), "Apple API read failed for #{path.split('/').first} (HTTP #{reply.code}).")
  object = JSON.parse(reply.body)
  require_value(object.dig("links", "next").nil?, "Unexpected paginated records; refusing to choose.")
  object.fetch("data")
end
def exactly_one(data, name)
  require_value(data.is_a?(Array) && data.length == 1, "#{name}: expected exactly one matching record.")
  data.first
end
bundle = "com.goldenfalcons.sailinggps.paritytest"
app = exactly_one(get("apps", "filter[bundleId]" => bundle, "fields[apps]" => "name,bundleId,sku"), "Test app")
require_value(app.dig("attributes", "bundleId") == bundle && app.dig("attributes", "sku") == "SAILING-GPS-PARITY", "Not the verified separate test app.")
group = exactly_one(get("apps/#{app.fetch('id')}/betaGroups", "fields[betaGroups]" => "name,isInternalGroup,hasAccessToAllBuilds,publicLinkEnabled"), "Test group")
attrs = group.fetch("attributes")
require_value(attrs.fetch("name") == "開発" && attrs.fetch("isInternalGroup") == true && attrs.fetch("hasAccessToAllBuilds") == false && attrs["publicLinkEnabled"] != true, "Only manual internal 開発 is permitted.")
tester = exactly_one(get("betaGroups/#{group.fetch('id')}/betaTesters", "fields[betaTesters]" => "email"), "Internal tester")
owner = exactly_one(get("users", "filter[roles]" => "ACCOUNT_HOLDER", "fields[users]" => "username,roles"), "Account Holder")
email = tester.dig("attributes", "email").to_s.strip
require_value(!email.empty? && owner.dig("attributes", "username").to_s.strip.casecmp?(email) && owner.dig("attributes", "roles").include?("ACCOUNT_HOLDER"), "Tester did not match the account owner.")
puts "Verified separate app and manual internal group with the sole account owner."
if ARGV == ["--profiles"]
  {
    "IOS_APPSTORE_PROFILE_BASE64" => "Sailing GPS Parity iPhone TestFlight",
    "WATCH_APPSTORE_PROFILE_BASE64" => "Sailing GPS Parity Watch TestFlight"
  }.each do |variable, name|
    profile = exactly_one(get("profiles", "filter[name]" => name, "fields[profiles]" => "name,profileType,profileState,profileContent"), "Signing profile")
    value = profile.fetch("attributes")
    bytes = value.fetch("profileContent").gsub(/\s/, "")
    require_value(value.fetch("name") == name && value.fetch("profileType") == "IOS_APP_STORE" && value.fetch("profileState") == "ACTIVE" && Base64.strict_decode64(bytes).bytesize > 100, "Not an active App Store profile.")
    File.open(ENV.fetch("GITHUB_ENV"), "a") { |file| file.puts "#{variable}=#{bytes}" }
  end
  puts "Retrieved both named test profiles for independent CMS validation."
end
