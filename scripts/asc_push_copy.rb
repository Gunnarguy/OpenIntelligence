#!/usr/bin/env ruby
# frozen_string_literal: true
#
# Writes a version's store text to App Store Connect on both platforms, English and the other languages, and reads
# every field back. It never attaches a build and never submits (2026-12-01, for 5.9).
#   en-US: fastlane/metadata/en-US (Mac) and fastlane/metadata-ios/en-US (iPhone and iPad, its own notes and promo text)
#   others: fastlane/metadata-locales-draft/{mac,ios}/<locale>; a locale missing from the record is created, with the
#   name, subtitle and the en-US privacy URL in the app's own localization, and the en-US support and marketing URLs.
#
# Usage:
#   zsh -ic 'ruby scripts/asc_push_copy.rb 5.9'              # dry run: what would change
#   zsh -ic 'ruby scripts/asc_push_copy.rb 5.9 --apply'
#   --english-only leaves the other languages out.
# Same key handling as asc_prepare_release.rb. Prints no key material. Ruby 2.6 compatible.

require 'openssl'
require 'base64'
require 'json'
require 'net/http'

APP_ID = '6756559175'
VERSION = ARGV.reject { |a| a.start_with?('--') }.first
abort('usage: asc_push_copy.rb <version> [--apply] [--english-only]') unless VERSION
APPLY = ARGV.include?('--apply')
ROOT = File.expand_path('../fastlane', __dir__)
LIMIT = { 'whatsNew' => 4000, 'description' => 4000, 'keywords' => 100, 'promotionalText' => 170, 'name' => 30, 'subtitle' => 30 }.freeze

def text(*parts)
  File.read(File.join(ROOT, *parts), encoding: 'UTF-8').strip
end

def check(where, fields)
  fields.each { |k, v| abort("#{where} #{k} is #{v.length} characters, limit #{LIMIT[k]}") if v.length > LIMIT[k] || v.empty? }
end

# [platform][locale] => the version localization's fields; NAMES[locale] => name and subtitle
COPY = { 'MAC_OS' => {}, 'IOS' => {} }
NAMES = {}
COPY['MAC_OS']['en-US'] = { 'whatsNew' => text('metadata', 'en-US', 'release_notes.txt'), 'description' => text('metadata', 'en-US', 'description.txt'),
                            'keywords' => text('metadata', 'en-US', 'keywords.txt'), 'promotionalText' => text('metadata', 'en-US', 'promotional_text.txt') }
COPY['IOS']['en-US'] = COPY['MAC_OS']['en-US'].merge('whatsNew' => text('metadata-ios', 'en-US', 'release_notes.txt'),
                                                     'promotionalText' => text('metadata-ios', 'en-US', 'promotional_text.txt'))
unless ARGV.include?('--english-only')
  Dir.children(File.join(ROOT, 'metadata-locales-draft', 'mac')).reject { |d| d.start_with?('.') }.sort.each do |loc|
    d = ['metadata-locales-draft', 'mac', loc]
    COPY['MAC_OS'][loc] = { 'whatsNew' => text(*d, 'release_notes.txt'), 'description' => text(*d, 'description.txt'),
                            'keywords' => text(*d, 'keywords.txt'), 'promotionalText' => text(*d, 'promotional_text.txt') }
    COPY['IOS'][loc] = COPY['MAC_OS'][loc].merge('whatsNew' => text('metadata-locales-draft', 'ios', loc, 'release_notes.txt'),
                                                 'promotionalText' => text('metadata-locales-draft', 'ios', loc, 'promotional_text.txt'))
    NAMES[loc] = { 'name' => text(*d, 'name.txt'), 'subtitle' => text(*d, 'subtitle.txt') }
  end
end
COPY.each { |p, by| by.each { |l, f| check("#{p} #{l}", f) } }
NAMES.each { |l, f| check(l, f) }

KEY_ID   = ENV.fetch('APP_STORE_CONNECT_API_KEY_ID')
ISSUER   = ENV.fetch('APP_STORE_CONNECT_ISSUER_ID')
KEY_PATH = ENV.fetch('APP_STORE_CONNECT_API_KEY_PATH')

def b64url(str)
  Base64.urlsafe_encode64(str).delete('=')
end

def token
  header  = { 'alg' => 'ES256', 'kid' => KEY_ID, 'typ' => 'JWT' }
  payload = { 'iss' => ISSUER, 'exp' => Time.now.to_i + 900, 'aud' => 'appstoreconnect-v1' }
  signing = b64url(header.to_json) + '.' + b64url(payload.to_json)
  key = OpenSSL::PKey::EC.new(File.read(KEY_PATH))
  der = key.sign(OpenSSL::Digest.new('SHA256'), signing)
  parts = OpenSSL::ASN1.decode(der).value.map { |v| v.value.to_s(2).rjust(32, "\x00") }
  signing + '.' + b64url(parts[0] + parts[1])
end

def call(verb, path, body = nil)
  uri = URI('https://api.appstoreconnect.apple.com' + path)
  request = { get: Net::HTTP::Get, patch: Net::HTTP::Patch, post: Net::HTTP::Post }.fetch(verb).new(uri)
  request['Authorization'] = 'Bearer ' + token
  if body
    request['Content-Type'] = 'application/json'
    request.body = body.to_json
  end
  response = Net::HTTP.start(uri.host, uri.port, :use_ssl => true) { |h| h.request(request) }
  parsed = begin
    response.body.to_s.empty? ? {} : JSON.parse(response.body)
  rescue StandardError
    { 'raw' => response.body.to_s[0, 300] }
  end
  [response.code.to_i, parsed]
end

def problem(code, body)
  return nil if code.between?(200, 299)
  errs = (body['errors'] || []).map { |e| "#{e['code']}: #{e['detail']}" }
  "HTTP #{code} #{errs.empty? ? body.to_json[0, 300] : errs.join(' | ')}"
end

$failures = 0
def step(label, code, body)
  msg = problem(code, body)
  $failures += 1 if msg
  puts "    #{label}: #{msg || 'written'}"
end

def differing(want, have)
  want.reject { |k, v| have[k].to_s.strip == v }
end

# 1. The app's own localizations (name, subtitle), on the appInfo that can still be edited
code, infos = call(:get, "/v1/apps/#{APP_ID}/appInfos?limit=10")
abort("appInfos #{problem(code, infos)}") unless code == 200
info = infos['data'].find { |i| i['attributes']['appStoreState'] == 'PREPARE_FOR_SUBMISSION' || i['attributes']['state'] == 'PREPARE_FOR_SUBMISSION' }
abort('no appInfo in PREPARE_FOR_SUBMISSION') unless info
def info_locs(info)
  _, b = call(:get, "/v1/appInfos/#{info['id']}/appInfoLocalizations?limit=50")
  (b['data'] || []).each_with_object({}) { |l, h| h[l['attributes']['locale']] = l }
end
have = info_locs(info)
privacy = have['en-US'] && have['en-US']['attributes']['privacyPolicyUrl']
puts "app localizations now: #{have.keys.sort.join(', ')}"
NAMES.each do |loc, f|
  attrs = f.merge(privacy ? { 'privacyPolicyUrl' => privacy } : {})
  if have[loc].nil?
    puts "  #{loc}: #{APPLY ? 'creating' : 'would create'} (#{f['name']} / #{f['subtitle']})"
    next unless APPLY
    c, b = call(:post, '/v1/appInfoLocalizations', { 'data' => { 'type' => 'appInfoLocalizations', 'attributes' => attrs.merge('locale' => loc),
                                                                 'relationships' => { 'appInfo' => { 'data' => { 'type' => 'appInfos', 'id' => info['id'] } } } } })
    step(loc, c, b)
  else
    d = differing(attrs, have[loc]['attributes'])
    next if d.empty?
    puts "  #{loc}: #{APPLY ? 'writing' : 'would write'} #{d.keys.join(', ')}"
    next unless APPLY
    c, b = call(:patch, "/v1/appInfoLocalizations/#{have[loc]['id']}", { 'data' => { 'type' => 'appInfoLocalizations', 'id' => have[loc]['id'], 'attributes' => d } })
    step(loc, c, b)
  end
end

# 2. The version localizations on each platform
COPY.each do |platform, by|
  _, versions = call(:get, "/v1/apps/#{APP_ID}/appStoreVersions?filter[platform]=#{platform}&filter[versionString]=#{VERSION}&limit=1")
  version = (versions['data'] || []).first
  abort("#{platform}: no #{VERSION} record") unless version
  state = version['attributes']['appStoreState']
  puts "#{platform} #{VERSION} (#{state})"
  abort("#{platform} is #{state}, not PREPARE_FOR_SUBMISSION") unless state == 'PREPARE_FOR_SUBMISSION'
  read = lambda do
    _, b = call(:get, "/v1/appStoreVersions/#{version['id']}/appStoreVersionLocalizations?limit=50")
    (b['data'] || []).each_with_object({}) { |l, h| h[l['attributes']['locale']] = l }
  end
  locs = read.call
  urls = %w[supportUrl marketingUrl].each_with_object({}) { |k, h| v = locs['en-US']['attributes'][k]; h[k] = v if v }
  by.each do |loc, f|
    if locs[loc].nil?
      puts "  #{loc}: #{APPLY ? 'creating' : 'would create'}"
      next unless APPLY
      c, b = call(:post, '/v1/appStoreVersionLocalizations', { 'data' => { 'type' => 'appStoreVersionLocalizations', 'attributes' => f.merge(urls).merge('locale' => loc),
                                                                           'relationships' => { 'appStoreVersion' => { 'data' => { 'type' => 'appStoreVersions', 'id' => version['id'] } } } } })
      step(loc, c, b)
    else
      f = f.merge(urls) unless loc == 'en-US'  # a language App Store Connect made itself has no support URL
      by[loc] = f
      d = differing(f, locs[loc]['attributes'])
      puts "  #{loc}: #{d.empty? ? 'already equal' : "#{APPLY ? 'writing' : 'would write'} #{d.keys.join(', ')}"}"
      next if d.empty? || !APPLY
      c, b = call(:patch, "/v1/appStoreVersionLocalizations/#{locs[loc]['id']}", { 'data' => { 'type' => 'appStoreVersionLocalizations', 'id' => locs[loc]['id'], 'attributes' => d } })
      step(loc, c, b)
    end
  end
  next unless APPLY
  now = read.call
  bad = by.reject { |loc, f| now[loc] && differing(f, now[loc]['attributes']).empty? }.keys
  $failures += bad.length
  puts "  read back: #{by.length - bad.length} of #{by.length} equal#{bad.empty? ? '' : ", not equal: #{bad.join(', ')}"}"
end
puts
puts APPLY ? ($failures.zero? ? 'All written and read back equal. Nothing was submitted.' : "#{$failures} problem(s) above.") : 'Dry run. Add --apply to write.'
exit($failures.zero? ? 0 : 1)
