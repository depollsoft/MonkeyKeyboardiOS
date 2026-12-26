# frozen_string_literal: true

# Exercise the real Apple requests without credentials, network access or delays.
require_relative '../fastlane/store_previews'
require 'tmpdir'

def check(condition, message)
  abort message unless condition
end

def expect_failure(message)
  yield
rescue RuntimeError => e
  raise unless e.message.include?(message)
else
  abort "Expected failure containing #{message}"
end

class PreviewAPI < StorePreviews::Apple
  attr_reader :writes, :movies
  attr_accessor :state, :build, :fail_processing, :change_build, :bad_checksum, :bad_poster, :processing
  attr_accessor :edit_phone_poster, :poster_processing, :poster_failure, :switch_on_slot_read

  def initialize
    super(Struct.new(:text, :expiration).new('fixture-token', Time.now + 1200))
    @state = 'PREPARE_FOR_SUBMISSION'
    @build = '42'
    @writes = []
    @sets = {}
    @movies = {}
    @parts = {}
  end

  def record(type, id, attributes)
    { 'type' => type, 'id' => id, 'attributes' => attributes }
  end

  def read(path, query)
    case path
    when 'apps/6848937481'
      record('apps', '6848937481', 'bundleId' => Delivery::APP)
    when 'apps/6848937481/appStoreVersions'
      check(query == { 'filter[versionString]' => '1.1', 'filter[platform]' => 'IOS' }, 'Incorrect version query')
      [record('appStoreVersions', 'v', 'versionString' => '1.1', 'platform' => 'IOS', 'appVersionState' => @state)]
    when 'appStoreVersions/v/build'
      record('builds', 'b', 'version' => @build, 'expired' => false, 'processingState' => 'VALID')
    when 'appStoreVersions/v/appStoreVersionLocalizations'
      check(query['filter[locale]'] == 'en-US', 'Wrong locale')
      [record('appStoreVersionLocalizations', 'us', 'locale' => 'en-US')]
    when 'appStoreVersionLocalizations/us/appPreviewSets'
      @sets.values.select { |s| s['id'] == query.fetch('filter[previewType]') }
    when %r{\AappPreviewSets/(.+)/appPreviews\z}
      @build = '43' if switch_on_slot_read
      @movies.fetch(Regexp.last_match(1))
    when %r{\AappPreviews/(.+)\z}
      movie = find_movie(Regexp.last_match(1))
      @build = '43' if change_build
      if processing
        self.processing = false
        return record('appPreviews', movie['id'], 'videoDeliveryState' => { 'state' => 'PROCESSING' })
      end
      if poster_processing
        self.poster_processing = false
        pending = movie['attributes'].merge('previewFrameImage' => { 'state' => { 'state' => 'PROCESSING' } })
        return record('appPreviews', movie['id'], pending)
      end
      movie
    else
      abort "Unexpected read #{path}"
    end
  end

  def find_movie(id)
    @movies.values.flatten.find { |m| m['id'] == id } || abort("Unknown movie #{id}")
  end

  def write(path, req)
    attrs = JSON.parse(req.body).fetch('data') if req.body
    case [req.method, path.split('/').first]
    when %w[POST appPreviewSets]
      check(attrs.dig('relationships', 'appStoreVersionLocalization', 'data', 'id') == 'us', 'Wrong parent')
      type = attrs.dig('attributes', 'previewType')
      check(!@sets.key?(type), 'Duplicate set')
      @movies[type] = []
      @sets[type] = record('appPreviewSets', type, 'previewType' => type)
    when %w[POST appPreviews]
      set = attrs.dig('relationships', 'appPreviewSet', 'data', 'id')
      a = attrs.fetch('attributes')
      check(a['fileName'] == StorePreviews::MOVIES.fetch(set), 'Wrong video for slot')
      check(a['previewFrameTimeCode'] == StorePreviews::POSTER, 'Missing poster')
      id = "movie-#{@parts.size}"
      @parts[id] = ''.b
      size = a.fetch('fileSize')
      a['uploadOperations'] = [[9, size - 9], [0, 9]].map do |offset, length|
        { 'offset' => offset, 'length' => length, 'method' => 'PUT', 'url' => "https://upload.example/#{id}?signed",
          'requestHeaders' => [{ 'name' => 'X-Part', 'value' => offset.to_s }] }
      end
      movie = record('appPreviews', id, a)
      @movies.fetch(set) << movie
      movie
    when %w[PATCH appPreviews]
      id = path.split('/').last
      checksum = Digest::MD5.hexdigest(@parts.fetch(id))
      check(attrs['attributes'] == { 'uploaded' => true, 'sourceFileChecksum' => checksum }, 'Bad upload commit')
      movie = find_movie(id)
      a = movie['attributes']
      a['sourceFileChecksum'] = bad_checksum ? 'wrong' : checksum
      a['previewFrameTimeCode'] = '00:00:00:00' if bad_poster
      if edit_phone_poster
        @movies.fetch('IPHONE_67').first.fetch('attributes')['previewFrameTimeCode'] = '00:00:01:00'
      end
      a['previewFrameImage'] = { 'state' => { 'state' => poster_failure ? 'FAILED' : 'COMPLETE' } }
      a['videoDeliveryState'] = { 'state' => fail_processing ? 'FAILED' : 'COMPLETE' }
      movie
    when %w[DELETE appPreviews]
      movie = find_movie(path.split('/').last)
      @movies.each_value { |list| list.delete(movie) }
      nil
    else
      abort "Unexpected write to #{path}"
    end
  end

  def send_request(url, req)
    path = url.path.delete_prefix('/v1/')
    @writes << [req.method, path] unless req.method == 'GET'
    if url.host == 'upload.example'
      check(req.method == 'PUT' && !req['Authorization'], 'Leaked token to storage')
      bytes = @parts.fetch(url.path.delete_prefix('/'))
      check(req['X-Part'] == bytes.bytesize.to_s, 'Wrong byte range or missing headers')
      bytes << req.body
      return Net::HTTPOK.new('1.1', '200', 'OK')
    end
    check(url.host == 'api.appstoreconnect.apple.com' && req['Authorization'] == 'Bearer fixture-token', 'Bad API auth')
    data = req.method == 'GET' ? read(path, URI.decode_www_form(url.query.to_s).to_h) : write(path, req)
    return Net::HTTPNoContent.new('1.1', '204', 'No Content') unless data

    response = Net::HTTPOK.new('1.1', '200', 'OK')
    response.define_singleton_method(:body) { JSON.generate(data: data) }
    response
  end
end

def sync(api, **options)
  uploader = StorePreviews.new(api, version: '1.1', build: '42', **options)
  def uploader.sleep(_seconds); end
  uploader.sync(apply: true)
end

api = PreviewAPI.new
StorePreviews.new(api, version: '1.1', build: '42').sync
%w[READY_FOR_REVIEW WAITING_FOR_REVIEW IN_REVIEW READY_FOR_DISTRIBUTION].each do |state|
  api.state = state
  expect_failure('locked') { sync(api) }
end
api.state = 'PREPARE_FOR_SUBMISSION'
api.build = '41'
expect_failure('selected') { sync(api) }
check(api.writes.empty?, 'Plan, locked state or wrong build wrote to Apple')

api.build = '42'
api.processing = true
api.poster_processing = true
sync(api)
check(!api.processing && !api.poster_processing, 'Processing check skipped')
check(api.movies.keys.sort == %w[IPAD_PRO_3GEN_129 IPHONE_67], 'Wrong slots')
check(api.movies.values.map(&:size) == [1, 1], 'Expected one movie per slot')
api.writes.clear
api.state = 'READY_FOR_REVIEW'
sync(api)
api.switch_on_slot_read = true
expect_failure('selected') { sync(api) }
check(api.writes.empty?, 'Unchanged sync wrote to Apple')
api.switch_on_slot_read = false
api.build = '42'
api.state = 'PREPARE_FOR_SUBMISSION'

# A retry must report an unexpected poster even if the bytes are identical.
phone = api.movies.fetch('IPHONE_67').first.fetch('attributes')
phone['previewFrameImage']['state']['state'] = 'FAILED'
expect_failure('poster') { sync(api) }
phone['previewFrameImage']['state']['state'] = 'COMPLETE'
phone['previewFrameTimeCode'] = '00:00:01:00'
expect_failure('Unrecognized') { sync(api) }
check(api.writes.empty?, 'A poster conflict triggered a write')

# A remote edit to the unchanged slot while uploading the other one must also
# stop the release, without deleting or overwriting the edited preview.
phone['previewFrameTimeCode'] = StorePreviews::POSTER
api.movies.fetch('IPAD_PRO_3GEN_129').clear
api.edit_phone_poster = true
expect_failure('IPHONE_67 preview readback mismatch') { sync(api) }
check(phone['previewFrameTimeCode'] == '00:00:01:00', 'Overwrote an edited poster')
check(api.writes.none? { |method, _| method == 'DELETE' }, 'Deleted an edited preview')

Dir.mktmpdir do |dir|
  # A release checkout may have just regenerated the local movies. Simulate the
  # previous upload from the committed copies, independent of working-tree edits.
  original = File.join(dir, 'original')
  Dir.mkdir(original)
  StorePreviews::MOVIES.each_value do |name|
    bytes, result = Open3.capture2('git', 'show', "HEAD:#{StorePreviews::DIRECTORY}/#{name}",
                                   chdir: Delivery::ROOT, binmode: true)
    check(result.success?, "Missing committed #{name}")
    File.binwrite(File.join(original, name), bytes)
    File.binwrite(File.join(dir, name), "New footage for #{name}")
  end
  api = PreviewAPI.new
  sync(api, directory: original)
  api.writes.clear
  # A conflict in the second slot must stop even the first upload.
  ipad = api.movies.fetch('IPAD_PRO_3GEN_129').first.fetch('attributes')
  ipad['previewFrameTimeCode'] = '00:00:02:00'
  expect_failure('Unrecognized') { sync(api, directory: dir) }
  check(api.writes.empty?, 'A remote edit was overwritten')
  ipad['previewFrameTimeCode'] = StorePreviews::POSTER
  sync(api, directory: dir)
  check(api.writes.count { |method, _| method == 'DELETE' } == 2, 'Expected verified replacements')
  check(api.movies.values.map(&:size) == [1, 1], 'Replacement left duplicate previews')

  { fail_processing: 'rejected', poster_failure: 'poster', bad_checksum: 'different preview bytes', bad_poster: 'readback mismatch',
    change_build: 'selected' }.each do |flag, error|
    other = PreviewAPI.new
    sync(other, directory: original)
    other.public_send("#{flag}=", true)
    expect_failure(error) { sync(other, directory: dir) }
    check(other.writes.none? { |method, _| method == 'DELETE' }, 'Removed an original before verification')
    expect_failure('Multiple') { sync(other, directory: dir) } unless flag == :change_build
  end
end
puts 'Verified App Preview planning, draft guards, multipart upload, readback, safe replacement and failure recovery.'
