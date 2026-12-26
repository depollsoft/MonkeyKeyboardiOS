# frozen_string_literal: true

require 'digest/md5'
require 'json'
require 'net/http'
require 'open3'
require_relative 'delivery'

# Only the two en-US movies on an existing, build-matched iOS version.
class StorePreviews
  APP_ID = '6848937481'
  LOCALE = 'en-US'
  MOVIES = {
    'IPHONE_67' => 'iphone_67_1.mov',
    'IPAD_PRO_3GEN_129' => 'ipad_pro_3gen_129_1.mov'
  }.freeze
  DIRECTORY = File.join('fastlane/app-previews', LOCALE)
  EDITABLE = %w[PREPARE_FOR_SUBMISSION DEVELOPER_REJECTED REJECTED METADATA_REJECTED].freeze
  POSTER = '00:00:04:00' # The full banana stand question in both movies.

  # Use Fastlane's signing token with Apple's version-specific endpoints. Full
  # deliver sync can edit unrelated screenshots, locales and review details.
  class Apple
    def initialize(token)
      @token = token
    end

    def get(path, query = {})
      request(Net::HTTP::Get, path, query: query)
    end

    def create(type, attributes, relationship, parent)
      request(Net::HTTP::Post, type, data: {
        type: type, attributes: attributes,
        relationships: { relationship => { data: parent.slice('type', 'id') } }
      })
    end

    def commit(id, checksum)
      request(Net::HTTP::Patch, "appPreviews/#{id}", data: {
        type: 'appPreviews', id: id, attributes: { uploaded: true, sourceFileChecksum: checksum }
      })
    end

    def remove(id)
      request(Net::HTTP::Delete, "appPreviews/#{id}")
    end

    # The storage URLs are signed. Send only the requested ranges and headers,
    # never the App Store Connect bearer token. Keep signed URLs out of errors.
    def upload(operations, bytes)
      raise 'Missing App Preview upload operations' unless operations.is_a?(Array) && !operations.empty?

      offset = 0
      operations.sort_by { |op| op.fetch('offset') }.each do |op|
        length = op.fetch('length')
        url = URI(op.fetch('url'))
        unless op['method'] == 'PUT' && url.is_a?(URI::HTTPS) && op['offset'] == offset &&
               length.is_a?(Integer) && length.positive? && offset + length <= bytes.bytesize
          raise 'Invalid App Preview upload operation'
        end
        put = Net::HTTP::Put.new(url)
        op.fetch('requestHeaders').each { |header| put[header.fetch('name')] = header.fetch('value') }
        put.body = bytes.byteslice(offset, length)
        response = send_request(url, put)
        raise "Preview upload failed (HTTP #{response.code})" unless response.is_a?(Net::HTTPSuccess)

        offset += length
      end
      raise 'Incomplete App Preview upload operations' unless offset == bytes.bytesize
    rescue URI::Error, KeyError, ArgumentError, TypeError
      raise 'Malformed App Preview upload operation', cause: nil
    end

    private

    def request(method, path, query: {}, data: nil)
      url = URI("https://api.appstoreconnect.apple.com/v1/#{path}")
      url.query = URI.encode_www_form(query) unless query.empty?
      req = method.new(url)
      @token.refresh! if @token.expiration <= Time.now + 30
      req['Authorization'] = "Bearer #{@token.text}"
      if data
        req['Content-Type'] = 'application/json'
        req.body = JSON.generate(data: data)
      end
      response = send_request(url, req)
      unless response.is_a?(Net::HTTPSuccess)
        raise "App Store Connect #{req.method} #{path} failed (HTTP #{response.code}). Recheck the draft before retrying."
      end
      return if response.code == '204'

      result = JSON.parse(response.body)
      raise "Unexpected pagination for #{path}" if result.dig('links', 'next')

      result.fetch('data')
    rescue JSON::ParserError, KeyError
      raise "Unexpected Apple response for #{path}", cause: nil
    end

    def send_request(url, req)
      http = Net::HTTP.new(url.host, url.port)
      http.use_ssl = true
      http.open_timeout = 15
      http.read_timeout = http.write_timeout = 60
      http.max_retries = 0
      http.request(req)
    rescue StandardError => e
      raise "Apple request interrupted (#{e.class}). Recheck the draft before retrying.", cause: nil
    end
  end

  def initialize(api, version:, build:, directory: File.join(Delivery::ROOT, DIRECTORY))
    @api = api
    @directory = directory
    @version = version.to_s
    @build = build.to_s
    raise 'Specify version and build' unless @version.match?(/\A\d+(?:\.\d+){1,2}\z/) && @build.match?(/\A\d+\z/)
  end

  def sync(apply: false)
    raise 'apply must be a boolean' unless [true, false].include?(apply)
    app = @api.get("apps/#{APP_ID}")
    unless app['id'] == APP_ID && app.dig('attributes', 'bundleId') == Delivery::APP
      raise 'Unexpected MonkeyBoard app or team'
    end

    version = draft
    state = version.dig('attributes', 'appVersionState')
    puts "MonkeyBoard iOS #{@version} (#{@build}) · #{LOCALE} · #{state}"
    locales = @api.get("appStoreVersions/#{version['id']}/appStoreVersionLocalizations", 'filter[locale]' => LOCALE)
    @locale = one(locales.select { |l| l.dig('attributes', 'locale') == LOCALE }, LOCALE)

    # Preflight both slots before changing either. A remote edit must never
    # disappear just because a file in the checkout has the same name.
    plans = MOVIES.map { |type, filename| plan(type, filename) }
    changes = plans.reject { |item| item[:action] == 'unchanged' }
    # The selected build can change while the two slots are being read.
    # Unchanged media can still be verified on a locked version.
    verify_draft!(version, editable: false)
    return if changes.empty?

    unless EDITABLE.include?(state)
      raise "Preview edits are locked (#{state})" if apply

      return puts "Preview edits are locked (#{state}). No writes."
    end
    return puts 'Read only. Use apply:true to sync.' unless apply

    changes.each { |item| upload(version, item) }
    plans.each { |item| verify_slot!(item) }
    verify_draft!(version)
    plans.each { |item| puts "Verified #{item[:type]} preview." }
  end

  private

  def plan(type, filename)
    bytes = File.binread(File.join(@directory, filename))
    set = preview_set(type)
    existing = previews(set)
    raise "Multiple #{type} previews. Reconcile them before syncing." if existing.length > 1

    previous = existing.first
    item = { type: type, name: filename, bytes: bytes, checksum: Digest::MD5.hexdigest(bytes),
             set: set, previous: previous, id: previous&.fetch('id') }
    if previous && previous['posterState'] == 'FAILED'
      raise "Apple failed to generate the #{type} poster. Inspect the preview before syncing."
    end
    if previous && previous['posterState'] == 'PROCESSING' && matches_bytes?(previous, item)
      previous = wait_for_movie(item)
      item[:previous] = previous
    end
    item[:action] = if previous.nil?
                      'upload'
                    elsif matches?(previous, item)
                      'unchanged'
                    else
                      verify_backup!(previous, filename)
                      'replace'
                    end
    puts "#{type} · #{filename} · #{item[:action]}"
    item
  end

  def upload(version, item)
    type = item[:type]
    previous = item[:previous]
    set = preview_set(type)
    unless set&.fetch('id') == item[:set]&.fetch('id') && previews(set) == [previous].compact
      raise "#{type} changed during sync"
    end
    verify_draft!(version)
    set ||= @api.create('appPreviewSets', { previewType: type }, 'appStoreVersionLocalization', @locale)
    movie = @api.create('appPreviews', {
      fileName: item[:name], fileSize: item[:bytes].bytesize, mimeType: 'video/quicktime',
      previewFrameTimeCode: POSTER
    }, 'appPreviewSet', set)
    item[:id] = movie.fetch('id')
    @api.upload(movie.dig('attributes', 'uploadOperations'), item[:bytes])
    @api.commit(item[:id], item[:checksum])
    wait_for_movie(item)
    return unless previous

    verify_slot!(item, keep: [previous])
    verify_draft!(version)
    @api.remove(previous.fetch('id'))
  end

  # The set listing can lag behind the individual preview after processing.
  # Retry reads only. Never repeat a reservation or delete on an ambiguous result.
  def verify_slot!(item, keep: [])
    5.times do |attempt|
      sleep 3 unless attempt.zero?
      active = previews(preview_set(item[:type]))
      saved = active.find { |p| p['id'] == item[:id] }
      next unless active.size == keep.size + 1 && saved && matches?(saved, item) && active - [saved] == keep

      return
    end
    raise "#{item[:type]} preview readback mismatch. Check the draft before retrying."
  end

  def one(records, label)
    raise "Expected one #{label}, found #{records.size}" unless records.size == 1

    records.first
  end

  def draft
    candidates = @api.get("apps/#{APP_ID}/appStoreVersions", 'filter[platform]' => 'IOS', 'filter[versionString]' => @version)
    versions = candidates.select do |v|
      v.dig('attributes', 'platform') == 'IOS' && v.dig('attributes', 'versionString') == @version
    end
    version = one(versions, "iOS #{@version}")
    build = @api.get("appStoreVersions/#{version.fetch('id')}/build")
    unless build && build.fetch('attributes').values_at('version', 'processingState', 'expired') == [@build, 'VALID', false]
      raise "Expected selected, processed, unexpired build #{@build}"
    end
    version
  end

  def verify_draft!(version, editable: true)
    current = draft
    raise 'Draft changed during preview sync' unless current['id'] == version['id']
    if editable && !EDITABLE.include?(current.dig('attributes', 'appVersionState'))
      raise 'Draft locked during preview sync'
    end
  end

  def preview_set(type)
    sets = @api.get("appStoreVersionLocalizations/#{@locale.fetch('id')}/appPreviewSets", 'filter[previewType]' => type)
    return nil if sets.empty?

    set = one(sets, type)
    raise 'Unexpected preview type' unless set.dig('attributes', 'previewType') == type

    set
  end

  # Signed URLs can change between reads. Compare stable metadata only.
  def metadata(movie)
    attrs = movie.fetch('attributes')
    state = attrs.dig('videoDeliveryState', 'state') || attrs.dig('assetDeliveryState', 'state')
    attrs.slice('fileName', 'fileSize', 'sourceFileChecksum', 'previewFrameTimeCode')
         .merge('id' => movie.fetch('id'), 'state' => state,
                'posterState' => attrs.dig('previewFrameImage', 'state', 'state'))
  end

  def previews(set)
    return [] unless set

    @api.get("appPreviewSets/#{set.fetch('id')}/appPreviews").map { |movie| metadata(movie) }
  end

  def matches?(movie, item)
    movie['posterState'] == 'COMPLETE' && movie['previewFrameTimeCode'] == POSTER && matches_bytes?(movie, item)
  end

  def matches_bytes?(movie, item)
    movie.values_at('state', 'fileSize', 'sourceFileChecksum') == ['COMPLETE', item[:bytes].bytesize, item[:checksum]]
  end

  def wait_for_movie(item)
    id = item[:id]
    60.times do |attempt|
      sleep 10 unless attempt.zero?
      movie = metadata(@api.get("appPreviews/#{id}"))
      # Apple generates the poster separately, even after the video is complete.
      raise "Apple failed to generate the poster for preview #{id}" if movie['posterState'] == 'FAILED'

      case movie['state']
      when 'COMPLETE'
        raise 'Apple returned different preview bytes' unless matches_bytes?(movie, item)

        return movie if movie['posterState'] == 'COMPLETE'
      when 'FAILED'
        raise "Apple rejected preview #{id}. Inspect it before retrying."
      end
    end
    raise "Preview #{id} or its poster is still processing. Recheck before retrying."
  end

  # Only replace a finished preview with the expected poster and a recoverable
  # original in Git. Never delete an unknown upload, an in-flight item or a full set.
  def verify_backup!(previous, name)
    relative = File.join(DIRECTORY, name)
    if previous.values_at('state', 'posterState', 'fileName', 'previewFrameTimeCode') == ['COMPLETE', 'COMPLETE', name, POSTER]
      history, status = Open3.capture2('git', 'log', '--format=%H', 'HEAD', '--', relative, chdir: Delivery::ROOT)
      if status.success?
        history.lines.each do |sha|
          bytes, result = Open3.capture2('git', 'show', "#{sha.strip}:#{relative}", chdir: Delivery::ROOT, binmode: true)
          next unless result.success? && matches?(previous, bytes: bytes, checksum: Digest::MD5.hexdigest(bytes))

          puts "Recoverable #{name} at #{sha.strip}"
          return
        end
      end
    end
    raise "Unrecognized or unfinished #{name}. Reconcile it in App Store Connect before syncing."
  end
end
