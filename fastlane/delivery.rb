# frozen_string_literal: true

require 'cgi'
require 'shellwords'
require 'tmpdir'

module Delivery
  ROOT = File.expand_path('..', __dir__)
  TEAM_ID = '43AWMS3YJX'
  APP = 'xyz.depollsoft.monkeykeyboard'
  KEYBOARD = "#{APP}.keyboard"
  IDENTIFIERS = { APP => 'MonkeyBoard', KEYBOARD => 'MonkeyBoard Extension' }.freeze
  API_KEYS = %w[APP_STORE_CONNECT_API_KEY_ID APP_STORE_CONNECT_API_ISSUER_ID APP_STORE_CONNECT_API_KEY_CONTENT].freeze
  MATCH_TYPES = %w[appstore adhoc].freeze
  EXPORT_METHODS = { 'appstore' => 'app-store', 'adhoc' => 'ad-hoc' }.freeze
  EXPORT_OPTIONS_METHODS = { 'appstore' => 'app-store-connect', 'adhoc' => 'release-testing' }.freeze
  CLOUD_EXPORTS = {
    'appstore' => 'fastlane/CloudExport.plist',
    'adhoc' => 'fastlane/CloudAdHocExport.plist'
  }.freeze
  FIREBASE_APP_ID_PATTERN = /\A1:\d+:ios:[0-9a-f]+\z/i

  def self.signing_mode
    mode = ENV.fetch('IOS_SIGNING_MODE', 'match')
    raise 'IOS_SIGNING_MODE must be match or cloud' unless %w[match cloud].include?(mode)

    mode
  end

  def self.match_type(value = 'appstore')
    type = value.to_s.strip
    type = 'appstore' if type.empty?
    raise "Unsupported profile type '#{type}'. Expected appstore or adhoc." unless MATCH_TYPES.include?(type)

    type
  end

  def self.export_method(type = 'appstore')
    EXPORT_METHODS.fetch(match_type(type))
  end

  def self.firebase_app_id(override = nil)
    app_id = (override.to_s.strip.empty? ? ENV['FIREBASE_IOS_APP_ID'] : override).to_s.strip
    raise 'Set FIREBASE_IOS_APP_ID or pass app_id: to distribute to Firebase' if app_id.empty?
    raise "Invalid Firebase iOS App ID: #{app_id}" unless app_id.match?(FIREBASE_APP_ID_PATTERN)

    app_id
  end

  def self.firebase_tester_groups(override = nil)
    groups = (override.to_s.strip.empty? ? ENV['FIREBASE_TESTER_GROUPS'] : override).to_s.strip
    raise 'Set FIREBASE_TESTER_GROUPS or pass groups: to distribute to Firebase' if groups.empty?

    groups
  end

  def self.check_credentials!(write: false, match: true)
    required = API_KEYS.dup
    if match
      required << 'MATCH_PASSWORD'
      required << 'MATCH_GIT_BASIC_AUTHORIZATION' unless write && !ENV['MATCH_GIT_WRITE_BASIC_AUTHORIZATION'].to_s.empty?
    end
    missing = required.select { |key| ENV[key].to_s.strip.empty? }
    raise "Missing signing configuration: #{missing.join(', ')}" unless missing.empty?
  end

  def self.check_firebase_credentials!
    path = ENV['GOOGLE_APPLICATION_CREDENTIALS'].to_s.strip
    unless path.empty?
      raise "Firebase credentials file not found: #{path}" unless File.file?(path)

      return
    end
    return unless ENV['FIREBASE_SERVICE_ACCOUNT_JSON'].to_s.strip.empty?

    raise 'Missing Firebase credentials: set GOOGLE_APPLICATION_CREDENTIALS or FIREBASE_SERVICE_ACCOUNT_JSON'
  end

  # Use an existing GOOGLE_APPLICATION_CREDENTIALS file if present; otherwise
  # materialize FIREBASE_SERVICE_ACCOUNT_JSON with owner-only permissions and
  # remove it when the block finishes.
  def self.with_firebase_credentials(json = nil)
    existing = ENV['GOOGLE_APPLICATION_CREDENTIALS'].to_s.strip
    unless existing.empty?
      raise "Firebase credentials file not found: #{existing}" unless File.file?(existing)

      return yield existing
    end

    content = (json.nil? ? ENV['FIREBASE_SERVICE_ACCOUNT_JSON'] : json).to_s
    raise 'Missing Firebase credentials: set GOOGLE_APPLICATION_CREDENTIALS or FIREBASE_SERVICE_ACCOUNT_JSON' if content.strip.empty?

    Dir.mktmpdir('keyboard-firebase-') do |directory|
      path = File.join(directory, 'firebase-service-account.json')
      File.open(path, File::WRONLY | File::CREAT | File::EXCL, 0o600) { |file| file.write(content) }
      yield path
    end
  end

  # The p8 is available to Xcode only during export. Never put key data on
  # the command line or leave it in the workspace or exported products.
  def self.with_cloud_export(archive, output, key, match_type: 'appstore')
    raise 'Invalid Apple key ID' unless key.fetch(:key_id).match?(/\A[A-Za-z0-9]+\z/)

    export_plist = File.join(ROOT, CLOUD_EXPORTS.fetch(self.match_type(match_type)))
    Dir.mktmpdir('keyboard-signing-') do |directory|
      path = File.join(directory, "AuthKey_#{key[:key_id]}.p8")
      File.open(path, File::WRONLY | File::CREAT | File::EXCL, 0o600) { |file| file.write(key.fetch(:key)) }
      yield [
        'xcodebuild', '-exportArchive', '-archivePath', archive, '-exportPath', output,
        '-exportOptionsPlist', export_plist,
        '-allowProvisioningUpdates', '-authenticationKeyPath', path,
        '-authenticationKeyID', key.fetch(:key_id), '-authenticationKeyIssuerID', key.fetch(:issuer_id)
      ]
    end
  end

  def self.manual_export_plist(profiles, match_type: 'appstore')
    resolved_type = self.match_type(match_type)
    method = EXPORT_OPTIONS_METHODS.fetch(resolved_type)
    IDENTIFIERS.each_key do |identifier|
      raise "Match returned no profile for #{identifier}" if profiles[identifier].to_s.empty?
    end

    profile_entries = IDENTIFIERS.keys.map do |identifier|
      "        <key>#{CGI.escapeHTML(identifier)}</key>\n        <string>#{CGI.escapeHTML(profiles.fetch(identifier))}</string>"
    end.join("\n")

    embed_odr = if resolved_type == 'adhoc'
                  "\n    <key>embedOnDemandResourcesAssetPacksInBundle</key>\n    <true/>"
                else
                  ''
                end

    <<~PLIST
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
      <dict>
          <key>method</key>
          <string>#{CGI.escapeHTML(method)}</string>
          <key>signingStyle</key>
          <string>manual</string>
          <key>signingCertificate</key>
          <string>Apple Distribution</string>
          <key>teamID</key>
          <string>#{CGI.escapeHTML(TEAM_ID)}</string>
          <key>manageAppVersionAndBuildNumber</key>
          <false/>#{embed_odr}
          <key>provisioningProfiles</key>
          <dict>
      #{profile_entries}
          </dict>
      </dict>
      </plist>
    PLIST
  end

  # Export an existing unsigned archive with manual Match profiles.
  def self.with_manual_export(archive, output, profiles, match_type: 'appstore')
    plist = manual_export_plist(profiles, match_type: match_type)
    Dir.mktmpdir('keyboard-manual-export-') do |directory|
      path = File.join(directory, 'ExportOptions.plist')
      File.write(path, plist)
      yield [
        'xcodebuild', '-exportArchive', '-archivePath', archive, '-exportPath', output,
        '-exportOptionsPlist', path
      ]
    end
  end

  # Stage a copy of an unsigned archive with expanded target entitlements
  # embedded so xcodebuild -exportArchive preserves keychain-access-groups
  # when re-signing with distribution profiles, without mutating the source.
  def self.with_entitled_archive(archive)
    script = File.join(ROOT, 'Scripts/archive-entitlements.py')
    Dir.mktmpdir('keyboard-entitled-archive-') do |directory|
      staged = File.join(directory, File.basename(archive))
      unless system('ditto', archive, staged)
        raise "Failed to copy archive #{archive} for entitlement staging"
      end
      unless system('python3', script, 'embed', staged, '--team-id', TEAM_ID)
        raise "Failed to embed entitlements into staged archive #{staged}"
      end
      yield staged
    end
  end

  def self.verify_ipa_entitlements!(ipa)
    script = File.join(ROOT, 'Scripts/archive-entitlements.py')
    return if system('python3', script, 'verify-ipa', ipa, '--team-id', TEAM_ID)

    raise "Exported IPA #{ipa} failed shared Keychain entitlement verification"
  end

  # Pass distinct profile names through the target-specific Release settings.
  # The checked-in project can still use automatic signing in Xcode.
  def self.signing_arguments(profiles, build_number)
    raise 'Invalid build number' unless build_number.match?(/\A[1-9]\d{0,9}\z/)

    IDENTIFIERS.each_key do |identifier|
      raise "Match returned no profile for #{identifier}" if profiles[identifier].to_s.empty?
    end
    Shellwords.join([
      "DEVELOPMENT_TEAM=#{TEAM_ID}",
      'CODE_SIGN_STYLE=Manual',
      'CODE_SIGN_IDENTITY=Apple Distribution',
      "MB_APP_PROFILE=#{profiles.fetch(APP)}",
      "MB_KEYBOARD_PROFILE=#{profiles.fetch(KEYBOARD)}",
      "CURRENT_PROJECT_VERSION=#{build_number}"
    ])
  end
end
