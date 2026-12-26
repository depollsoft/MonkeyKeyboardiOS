# frozen_string_literal: true

require 'fileutils'
require 'open3'
require 'yaml'
require_relative '../fastlane/delivery'
require_relative '../fastlane/release_notes'

def expect_error(message)
  yield
rescue RuntimeError => e
  raise unless e.message.include?(message)
else
  abort "Expected error containing #{message}"
end

def assert(condition, message)
  abort message unless condition
end

profiles = {
  Delivery::APP => 'match AppStore xyz.depollsoft.monkeykeyboard',
  Delivery::KEYBOARD => 'match AppStore xyz.depollsoft.monkeykeyboard.keyboard'
}
args = Shellwords.split(Delivery.signing_arguments(profiles, '12345'))
assert(args.include?("MB_APP_PROFILE=#{profiles[Delivery::APP]}"), 'App profile did not survive quoting')
assert(args.include?("MB_KEYBOARD_PROFILE=#{profiles[Delivery::KEYBOARD]}"), 'Keyboard profile did not survive quoting')
assert(args.include?('CURRENT_PROJECT_VERSION=12345'), 'Build number was not applied')
expect_error('Invalid build number') { Delivery.signing_arguments(profiles, 'bad value') }
expect_error(Delivery::KEYBOARD) { Delivery.signing_arguments({ Delivery::APP => 'App' }, '123') }

# Fake credentials only. These checks run in a short-lived process with no Apple access.
(Delivery::API_KEYS + %w[MATCH_PASSWORD MATCH_GIT_BASIC_AUTHORIZATION MATCH_GIT_WRITE_BASIC_AUTHORIZATION]).each do |key|
  ENV.delete(key)
end
expect_error('APP_STORE_CONNECT_API_KEY_ID') { Delivery.check_credentials! }
Delivery::API_KEYS.each { |key| ENV[key] = 'test' }
ENV['MATCH_PASSWORD'] = 'test'
ENV['MATCH_GIT_WRITE_BASIC_AUTHORIZATION'] = 'test'
Delivery.check_credentials!(write: true)
expect_error('MATCH_GIT_BASIC_AUTHORIZATION') { Delivery.check_credentials! }
ENV['MATCH_GIT_BASIC_AUTHORIZATION'] = 'test'
Delivery.check_credentials!
puts 'Verified signing arguments and missing-credential checks.'

ENV.delete('MATCH_PASSWORD')
ENV.delete('MATCH_GIT_BASIC_AUTHORIZATION')
ENV.delete('IOS_SIGNING_MODE')
assert(Delivery.signing_mode == 'match', 'Match must be the default')
ENV['IOS_SIGNING_MODE'] = 'cloud'
assert(Delivery.signing_mode == 'cloud', 'Expected Xcode cloud signing')
Delivery.check_credentials!(match: false)
ENV['IOS_SIGNING_MODE'] = 'other'
expect_error('IOS_SIGNING_MODE') { Delivery.signing_mode }

assert(Delivery.match_type == 'appstore', 'appstore must be the default match type')
assert(Delivery.match_type('adhoc') == 'adhoc', 'Expected adhoc match type')
assert(Delivery.export_method('appstore') == 'app-store', 'Expected app-store export method')
assert(Delivery.export_method('adhoc') == 'ad-hoc', 'Expected ad-hoc export method')
expect_error('Unsupported profile type') { Delivery.match_type('enterprise') }

stub = { key_id: 'TEST123456', issuer_id: 'test-team', key: 'mock-private-data' }
key_path = nil
expect_error('simulate export failure') do
  Delivery.with_cloud_export('/tmp/test.xcarchive', '/tmp/test-export', stub) do |export_args|
    key_path = export_args[export_args.index('-authenticationKeyPath') + 1]
    assert(!export_args.join(' ').include?(stub[:key]), 'Key data on command line')
    assert(File.read(key_path) == stub[:key], 'Missing key')
    assert((File.stat(key_path).mode & 0o077).zero?, 'Private key permissions too broad')
    plist = export_args[export_args.index('-exportOptionsPlist') + 1]
    assert(File.basename(plist) == 'CloudExport.plist' && File.file?(plist), 'Wrong appstore export options')
    raise 'simulate export failure'
  end
end
assert(!File.exist?(key_path), 'Key survived export failure')

Delivery.with_cloud_export('/tmp/test.xcarchive', '/tmp/test-export', stub, match_type: 'adhoc') do |export_args|
  plist = export_args[export_args.index('-exportOptionsPlist') + 1]
  assert(File.basename(plist) == 'CloudAdHocExport.plist' && File.file?(plist), 'Wrong adhoc export options')
end
puts 'Verified cloud export and temporary key cleanup.'

adhoc_profiles = {
  Delivery::APP => 'match AdHoc xyz.depollsoft.monkeykeyboard',
  Delivery::KEYBOARD => 'match AdHoc xyz.depollsoft.monkeykeyboard.keyboard'
}
manual_plist_path = nil
expect_error('simulate manual export failure') do
  Delivery.with_manual_export('/tmp/test.xcarchive', '/tmp/test-manual', adhoc_profiles, match_type: 'adhoc') do |export_args|
    manual_plist_path = export_args[export_args.index('-exportOptionsPlist') + 1]
    contents = File.read(manual_plist_path)
    assert(contents.include?('<string>release-testing</string>'), 'Manual adhoc plist missing release-testing method')
    assert(contents.include?('<key>embedOnDemandResourcesAssetPacksInBundle</key>'), 'Manual adhoc plist missing ODR embedding key')
    assert(contents.include?(adhoc_profiles[Delivery::APP]), 'Manual plist missing host profile')
    assert(contents.include?(adhoc_profiles[Delivery::KEYBOARD]), 'Manual plist missing keyboard profile')
    if RUBY_PLATFORM.include?('darwin')
      _, status = Open3.capture2e('plutil', '-lint', manual_plist_path)
      assert(status.success?, 'Generated manual ExportOptions.plist failed plutil -lint')
    end
    raise 'simulate manual export failure'
  end
end
assert(!File.exist?(manual_plist_path), 'Manual ExportOptions.plist survived export failure')
puts 'Verified manual archive export plist generation and cleanup.'

ENV.delete('FIREBASE_IOS_APP_ID')
ENV.delete('FIREBASE_TESTER_GROUPS')
ENV.delete('GOOGLE_APPLICATION_CREDENTIALS')
ENV.delete('FIREBASE_SERVICE_ACCOUNT_JSON')
expect_error('FIREBASE_IOS_APP_ID') { Delivery.firebase_app_id }
expect_error('Invalid Firebase iOS App ID') { Delivery.firebase_app_id('not-an-app-id') }
valid_app_id = '1:419328133307:ios:8fae6075214d4f38f4c19e'
ENV['FIREBASE_IOS_APP_ID'] = valid_app_id
assert(Delivery.firebase_app_id == valid_app_id, 'Expected Firebase App ID from env')
expect_error('FIREBASE_TESTER_GROUPS') { Delivery.firebase_tester_groups }
ENV['FIREBASE_TESTER_GROUPS'] = 'testers'
assert(Delivery.firebase_tester_groups == 'testers', 'Expected Firebase tester group from env')

expect_error('Missing Firebase credentials') { Delivery.check_firebase_credentials! }
ENV['FIREBASE_SERVICE_ACCOUNT_JSON'] = '{"type":"service_account"}'
Delivery.check_firebase_credentials!
fb_key_path = nil
expect_error('simulate upload failure') do
  Delivery.with_firebase_credentials do |path|
    fb_key_path = path
    assert(File.read(path) == '{"type":"service_account"}', 'Firebase credentials mismatch')
    assert((File.stat(path).mode & 0o077).zero?, 'Firebase credentials permissions too broad')
    raise 'simulate upload failure'
  end
end
assert(!File.exist?(fb_key_path), 'Firebase credentials survived failure')

Dir.mktmpdir('keyboard-fb-existing-') do |dir|
  existing_file = File.join(dir, 'sa.json')
  File.write(existing_file, '{"existing":true}')
  ENV['GOOGLE_APPLICATION_CREDENTIALS'] = existing_file
  Delivery.check_firebase_credentials!
  yielded = nil
  Delivery.with_firebase_credentials { |path| yielded = path }
  assert(yielded == existing_file && File.exist?(existing_file), 'Existing GOOGLE_APPLICATION_CREDENTIALS should be preserved')
end
ENV['GOOGLE_APPLICATION_CREDENTIALS'] = '/nonexistent/firebase-sa.json'
expect_error('Firebase credentials file not found') { Delivery.check_firebase_credentials! }
puts 'Verified Firebase configuration and credential cleanup.'

pr_env = {
  'MB_PR_NUMBER' => '42',
  'MB_PR_TITLE' => 'Add Firebase App Distribution',
  'MB_BRANCH_NAME' => 'feat/firebase-app-distribution',
  'MB_BUILD_NAME' => '1.0',
  'MB_BUILD_NUMBER' => '176600000',
  'MB_SOURCE_SHA' => 'abcdef1234567890',
  'GITHUB_REPOSITORY' => 'depollsoft/MonkeyBoardiOS',
  'MB_PR_COMMITS' => "abcdef1 Add Firebase workflows\n1234567 Add fastlane lane"
}
pr_notes = ReleaseNotes.firebase(pr_env)
assert(pr_notes.include?('PR #42: Add Firebase App Distribution'), 'PR headline missing')
assert(pr_notes.include?('Last commit: abcdef1 Add Firebase workflows'), 'Last commit missing')
assert(pr_notes.include?('Version: 1.0 (176600000)'), 'Version line missing')
assert(pr_notes.include?('https://github.com/depollsoft/MonkeyBoardiOS/pull/42'), 'PR URL missing')
assert(pr_notes.include?('- 1234567 Add fastlane lane'), 'Commit list missing')

main_notes = ReleaseNotes.firebase(pr_env.merge('MB_BRANCH_NAME' => 'main'))
assert(main_notes.start_with?('Main build: PR #42: Add Firebase App Distribution'), 'Main build prefix missing')

direct_notes = ReleaseNotes.firebase('MB_BRANCH_NAME' => 'main', 'MB_LAST_COMMIT' => 'abcdef1 Direct commit')
assert(direct_notes.start_with?("Branch: main\nLast commit: abcdef1 Direct commit"), 'Direct push format unexpected')

assert(ReleaseNotes.testflight({}) == ReleaseNotes::DEFAULT_TESTFLIGHT, 'TestFlight default fallback missing')
assert(ReleaseNotes.testflight('TESTFLIGHT_NOTES' => 'Custom note') == 'Custom note', 'Explicit TestFlight note ignored')
puts 'Verified release notes formatting.'

deploy_workflow = YAML.safe_load(File.read(File.join(Delivery::ROOT, '.github/workflows/deploy-testflight.yml')))
deploy_jobs = deploy_workflow.fetch('jobs')
assert(!deploy_workflow.key?('concurrency'), 'Deploy workflow must not hold a workflow-level concurrency lock across CI and TestFlight')

readiness_job = deploy_jobs.fetch('readiness')
assert(Array(readiness_job['needs']).empty?, 'readiness must not wait on CI before building and delivering to Firebase')
assert(
  readiness_job.dig('concurrency', 'group') == 'deploy-monkeyboard-build-number' &&
  readiness_job.dig('concurrency', 'cancel-in-progress') == false,
  'readiness must serialize build-number allocation with cancel-in-progress: false'
)

archive_needs = Array(deploy_jobs.dig('build-archive', 'needs'))
assert(archive_needs == ['readiness'], 'build-archive must depend only on readiness')

firebase_needs = Array(deploy_jobs.dig('firebase', 'needs'))
assert(firebase_needs.sort == %w[build-archive readiness], 'Firebase delivery must not wait on CI or TestFlight')

beta_job = deploy_jobs.fetch('beta')
beta_needs = Array(beta_job['needs'])
assert(beta_needs.sort == %w[build-archive ci readiness], 'TestFlight delivery must wait for CI and reuse the shared archive')
assert(
  beta_job.dig('concurrency', 'group') == 'testflight-monkeyboard' &&
  beta_job.dig('concurrency', 'cancel-in-progress') == false,
  'TestFlight delivery must serialize uploads on testflight-monkeyboard'
)
beta_steps = beta_job.fetch('steps')
stamp_step = beta_steps.find { |step| step['id'] == 'build-number' }
assert(
  stamp_step && stamp_step['run'].to_s.include?('Scripts/set-archive-build-number.py'),
  'TestFlight job must allocate and stamp its build number inside the serialized beta job'
)
upload_step = beta_steps.find { |step| step['name'] == 'Sign and upload internal beta' }
assert(
  upload_step && upload_step.dig('env', 'MB_BUILD_NUMBER') == '${{ steps.build-number.outputs.build-number }}',
  'TestFlight upload step must use the beta-allocated build number'
)
assert(
  deploy_jobs.dig('ci', 'if').to_s.include?("inputs.target != 'firebase'"),
  'CI job should be skipped on manual firebase-only dispatches'
)
assert(
  Array(deploy_jobs.dig('ci', 'needs')) == ['readiness'],
  'Deploy CI job must depend on readiness so skip-archive only skips when build-archive runs'
)
skip_archive_expr = deploy_jobs.dig('ci', 'with', 'skip-archive').to_s
assert(
  skip_archive_expr.include?('needs.readiness.outputs.run-testflight') &&
  skip_archive_expr.include?('needs.readiness.outputs.run-firebase'),
  'Deploy workflow should skip archive inside CI only when readiness enables build-archive'
)

# Skipping CI after a merge is only safe while every shortcut names the passing run.
readiness_outputs = readiness_job.fetch('outputs')
%w[merge-queue-run-id archive-run-id].each do |name|
  assert(readiness_outputs[name] == "${{ steps.merge-queue.outputs.#{name} }}", "readiness must output #{name}")
end
assert(
  deploy_jobs.dig('ci', 'if').include?("needs.readiness.outputs.merge-queue-run-id == ''"),
  'Deploy CI must run whenever the merge queue has not tested the commit'
)
assert(
  deploy_jobs.dig('build-archive', 'if').include?("needs.readiness.outputs.archive-run-id == ''"),
  'build-archive must run whenever there is no merge queue archive to reuse'
)
ci_guard = "(needs.ci.result == 'success' || (needs.ci.result == 'skipped' && needs.readiness.outputs.merge-queue-run-id != ''))"
archive_guard = "(needs.build-archive.result == 'success' || (needs.build-archive.result == 'skipped' && needs.readiness.outputs.archive-run-id != ''))"
beta_if = beta_job['if'].split.join(' ')
assert(beta_if.include?(ci_guard), 'TestFlight must require passing CI here or in the merge queue')
assert(beta_if.include?(archive_guard), 'TestFlight must require an archive')
assert(deploy_jobs.dig('firebase', 'if').split.join(' ').include?(archive_guard), 'Firebase must require an archive')
%w[beta firebase].each do |job_id|
  job = deploy_jobs.fetch(job_id)
  download = job.fetch('steps').find { |step| step['uses'].to_s.start_with?('actions/download-artifact@') }
  assert(
    download.dig('with', 'run-id') == '${{ needs.readiness.outputs.archive-run-id || github.run_id }}' &&
    job.dig('permissions', 'actions') == 'read',
    "#{job_id} must be able to download the merge queue archive"
  )
  assert(
    job.fetch('steps').any? { |step| step['run'].to_s.include?('Scripts/set-archive-build-number.py') },
    "#{job_id} must stamp a build number because the shared archive has none"
  )
end

release_job = deploy_jobs.fetch('testflight-release')
assert(release_job['if'].include?("needs.beta.result == 'success'"), 'Only uploaded builds can be released')
assert(!release_job.key?('concurrency'), 'Waiting for Apple must not block the next upload')
assert(upload_step['run'].include?('wait_for_processing:false'), 'The upload lock must not cover Apple processing')

ci_workflow = YAML.safe_load(File.read(File.join(Delivery::ROOT, '.github/workflows/ci.yml')))
archive_upload = ci_workflow.dig('jobs', 'archive', 'steps').find { |step| step['uses'].to_s.start_with?('actions/upload-artifact@') }
assert(
  archive_upload && archive_upload['if'] == "github.event_name == 'merge_group'" &&
  archive_upload.dig('with', 'name') == deploy_workflow.dig('env', 'ARTIFACT_NAME'),
  'The merge queue must upload its archive under the name delivery looks for'
)
assert(!ci_workflow.key?('concurrency'), 'CI concurrency must be job-scoped so workflow_call serializes main CI')
ci_on = ci_workflow['on'] || ci_workflow.fetch(true)
assert(
  Array(ci_on.dig('merge_group', 'types')).include?('checks_requested'),
  'CI workflow must trigger on merge_group checks_requested for GitHub Merge Queue'
)
assert(
  !ci_on.fetch('pull_request').key?('paths-ignore'),
  'CI workflow must not use paths-ignore on pull_request so doc-only PRs do not deadlock the required CI status check'
)
ci_jobs = ci_workflow.fetch('jobs')
assert(ci_jobs.keys.sort == %w[archive ci ui-tests unit-tests], 'CI must define unit-tests, ui-tests, archive, and the CI gate job')
ci_groups = %w[unit-tests ui-tests archive].map do |job_id|
  job = ci_jobs.fetch(job_id)
  group = job.dig('concurrency', 'group').to_s
  assert(
    group.start_with?('keyboard-ci-') && group.end_with?('-${{ github.ref }}'),
    "CI job #{job_id} must define a job-scoped keyboard-ci-*-${{ github.ref }} concurrency group"
  )
  assert(
    job.dig('concurrency', 'cancel-in-progress') == "${{ github.event_name == 'pull_request' }}",
    "CI job #{job_id} must cancel in-progress runs only on pull_request"
  )
  group
end
assert(ci_groups.uniq.length == ci_groups.length, 'Parallel CI jobs must not share the same concurrency group')
assert(
  ci_jobs.dig('archive', 'if').to_s.include?('!inputs.skip-archive'),
  'CI archive job must respect the skip-archive workflow_call input'
)
ui_if = ci_jobs.dig('ui-tests', 'if').to_s
assert(
  ui_if.include?("github.event_name != 'pull_request'") && ui_if.include?('run-ui-tests'),
  'CI ui-tests job must run on merge_group/main/dispatch and on PRs labeled run-ui-tests'
)
gate_job = ci_jobs.fetch('ci')
assert(gate_job['name'] == 'CI', 'CI gate job must be named CI for branch protection / Merge Queue')
assert(gate_job['if'] == 'always()', 'CI gate job must run with if: always()')
assert(
  Array(gate_job['needs']).sort == %w[archive ui-tests unit-tests],
  'CI gate job must depend on unit-tests, archive, and ui-tests'
)

ui_matrix = Array(ci_jobs.dig('ui-tests', 'strategy', 'matrix', 'include'))
assert(!ui_matrix.empty?, 'CI ui-tests job must define a shard matrix')
matrix_specs = ui_matrix.flat_map { |entry| entry['only_testing'].to_s.split }
assert(matrix_specs.uniq.length == matrix_specs.length, 'CI ui-tests matrix must not duplicate test specs across shards')

ui_test_classes = []
Dir.glob(File.join(Delivery::ROOT, 'UITests/*.swift')).sort.each do |path|
  current_class = nil
  brace_depth = 0
  class_has_tests = Hash.new(false)
  class_parents = {}
  File.readlines(path).each do |line|
    stripped = line.sub(%r{//.*}, '')
    if current_class.nil? && (match = stripped.match(/\bclass\s+([A-Za-z_]\w*)\s*:\s*([A-Za-z_]\w*)/))
      current_class = match[1]
      class_parents[current_class] = match[2]
      brace_depth = stripped.count('{') - stripped.count('}')
      current_class = nil if brace_depth <= 0
      next
    end
    next if current_class.nil?

    class_has_tests[current_class] = true if stripped.match?(/\bfunc\s+test[A-Za-z0-9_]*\s*\(/)
    brace_depth += stripped.count('{') - stripped.count('}')
    current_class = nil if brace_depth <= 0
  end
  class_parents.each_key do |klass|
    next unless class_has_tests[klass]

    ancestor = class_parents[klass]
    seen = {}
    while ancestor && !seen[ancestor]
      seen[ancestor] = true
      if ancestor == 'XCTestCase'
        ui_test_classes << klass
        break
      end
      ancestor = class_parents[ancestor]
    end
  end
end

# Scripts/store-screenshots.sh runs this class. It has nothing to check in CI, where it skips itself.
capture_class = 'StoreScreenshots'
assert(ui_test_classes.delete(capture_class), "Expected #{capture_class} in UITests/")
assert(
  File.read(File.join(Delivery::ROOT, "UITests/#{capture_class}.swift")).include?('throw XCTSkip('),
  "#{capture_class} must skip itself unless Scripts/store-screenshots.sh runs it"
)

expected_specs = ui_test_classes.sort.map { |klass| "KeyboardUITests/#{klass}" }
assert(!expected_specs.empty?, 'Expected at least one XCTestCase subclass with test methods in UITests/')
assert(
  matrix_specs.sort == expected_specs,
  "CI ui-tests shards (#{matrix_specs.sort.join(', ')}) must match all UITests classes (#{expected_specs.join(', ')})"
)

pr_ui_workflow = YAML.safe_load(File.read(File.join(Delivery::ROOT, '.github/workflows/pr-ui-tests.yml')))
pr_ui_on = pr_ui_workflow['on'] || pr_ui_workflow.fetch(true)
assert(
  Array(pr_ui_on.dig('pull_request', 'types')) == ['labeled'],
  'PR UI Tests workflow must trigger on pull_request labeled events'
)
pr_ui_job = pr_ui_workflow.fetch('jobs').fetch('ui-tests')
assert(
  pr_ui_job['if'].to_s.include?("github.event.label.name == 'run-ui-tests'"),
  'PR UI Tests job must only run for the run-ui-tests label'
)
pr_ui_specs = Array(pr_ui_job.dig('strategy', 'matrix', 'include')).flat_map { |entry| entry['only_testing'].to_s.split }
assert(
  pr_ui_specs.sort == expected_specs,
  "PR UI Tests shards (#{pr_ui_specs.sort.join(', ')}) must match all UITests classes (#{expected_specs.join(', ')})"
)
puts 'Verified delivery workflow concurrency, job dependencies, and UI test shard coverage.'

Dir.mktmpdir('keyboard-stamp-archive-') do |dir|
  %w[MonkeyBoard MonkeyKeyboard].each do |app_name|
    archive = File.join(dir, "#{app_name}.xcarchive")
    app = File.join(archive, "Products/Applications/#{app_name}.app")
    ext = File.join(app, 'PlugIns/KeyboardExtension.appex')
    dsym = File.join(archive, "dSYMs/#{app_name}.app.dSYM/Contents")
    FileUtils.mkdir_p([app, ext, dsym])

    File.write(File.join(app, app_name), 'bin')
    File.write(File.join(ext, 'KeyboardExtension'), 'bin')
    File.write(File.join(app, 'Assets.car'), 'assets')
    words = File.read(File.join(Delivery::ROOT, 'Keyboard/English.txt'))
    File.write(File.join(app, 'English.txt'), words)
    File.write(File.join(ext, 'English.txt'), words)
    %w[es fr de pt it ru ar tr id vi nl pl fa uk sv he el cs ro].each do |lang|
      pack_dir = File.join(archive, "Products/OnDemandResources/xyz.depollsoft.monkeykeyboard.lang-#{lang}.assetpack")
      FileUtils.mkdir_p(pack_dir)
      %W[Words_#{lang}.txt ContextModel_#{lang}.bin Predictor_#{lang}.bin SwipeModel_#{lang}.bin Emoji_#{lang}.txt].each do |res|
        File.write(File.join(pack_dir, res), 'ok')
      end
    end
    privacy = File.read(File.join(Delivery::ROOT, 'Keyboard/PrivacyInfo.xcprivacy'))
    File.write(File.join(app, 'PrivacyInfo.xcprivacy'), privacy)
    File.write(File.join(ext, 'PrivacyInfo.xcprivacy'), privacy)

    setup_script = <<~PY
      import plistlib, sys
      from pathlib import Path
      archive = Path(sys.argv[1])
      app_name = sys.argv[2]
      app = archive / f"Products/Applications/{app_name}.app"
      ext = app / "PlugIns/KeyboardExtension.appex"
      dsym = archive / f"dSYMs/{app_name}.app.dSYM/Contents"
      (archive / "Info.plist").write_bytes(plistlib.dumps({
          "ApplicationProperties": {"CFBundleShortVersionString": "1.0", "CFBundleVersion": "100"}
      }, fmt=plistlib.FMT_XML))
      (app / "Info.plist").write_bytes(plistlib.dumps({
          "CFBundleIdentifier": "xyz.depollsoft.monkeykeyboard",
          "CFBundleExecutable": app_name,
          "CFBundleShortVersionString": "1.0",
          "CFBundleVersion": "100",
          "CFBundleIcons": {"CFBundlePrimaryIcon": {"CFBundleIconName": "AppIcon"}},
      }, fmt=plistlib.FMT_BINARY))
      (ext / "Info.plist").write_bytes(plistlib.dumps({
          "CFBundleIdentifier": "xyz.depollsoft.monkeykeyboard.keyboard",
          "CFBundleExecutable": "KeyboardExtension",
          "CFBundleShortVersionString": "1.0",
          "CFBundleVersion": "100",
          "NSExtension": {"NSExtensionPointIdentifier": "com.apple.keyboard-service"},
      }, fmt=plistlib.FMT_BINARY))
      odr_tags = {
          f"lang-{lang}": {"NSAssetPacks": [f"xyz.depollsoft.monkeykeyboard.lang-{lang}.assetpack"]}
          for lang in ["es", "fr", "de", "pt", "it", "ru", "ar", "tr", "id",
                       "vi", "nl", "pl", "fa", "uk", "sv", "he", "el", "cs", "ro"]
      }
      (app / "OnDemandResources.plist").write_bytes(plistlib.dumps({
          "NSBundleResourceRequestTags": odr_tags
      }, fmt=plistlib.FMT_XML))
      (dsym / "Info.plist").write_bytes(plistlib.dumps({
          "CFBundleIdentifier": "com.apple.xcode.dsym.xyz.depollsoft.monkeykeyboard",
          "CFBundleVersion": "100",
      }, fmt=plistlib.FMT_XML))
    PY
    out, status = Open3.capture2e('python3', '-c', setup_script, archive, app_name)
    assert(status.success?, "Failed to create synthetic archive for #{app_name}: #{out}")

    stamp_tool = File.join(Delivery::ROOT, 'Scripts/set-archive-build-number.py')
    out, status = Open3.capture2e('python3', stamp_tool, archive, '179765999')
    assert(status.success?, "set-archive-build-number.py failed for #{app_name}: #{out}")

    verify_out, verify_status = Open3.capture2e('python3', File.join(Delivery::ROOT, 'Scripts/verify-archive.py'), archive)
    assert(verify_status.success?, "verify-archive.py failed after stamping #{app_name}: #{verify_out}")
    assert(verify_out.include?('(179765999)'), "verify-archive.py did not see stamped build number: #{verify_out}")

    # Verify dangling/wrong NSAssetPacks references are rejected even when all files exist in other packs.
    break_script = <<~PY
      import plistlib, sys
      from pathlib import Path
      odr_plist = Path(sys.argv[1]) / f"Products/Applications/{sys.argv[2]}.app/OnDemandResources.plist"
      data = plistlib.loads(odr_plist.read_bytes())
      original = data["NSBundleResourceRequestTags"]["lang-es"]["NSAssetPacks"]
      data["NSBundleResourceRequestTags"]["lang-es"]["NSAssetPacks"] = ["xyz.depollsoft.monkeykeyboard.missing.assetpack"]
      odr_plist.write_bytes(plistlib.dumps(data, fmt=plistlib.FMT_XML))
    PY
    restore_script = <<~PY
      import plistlib, sys
      from pathlib import Path
      odr_plist = Path(sys.argv[1]) / f"Products/Applications/{sys.argv[2]}.app/OnDemandResources.plist"
      data = plistlib.loads(odr_plist.read_bytes())
      data["NSBundleResourceRequestTags"]["lang-es"]["NSAssetPacks"] = ["xyz.depollsoft.monkeykeyboard.lang-es.assetpack"]
      odr_plist.write_bytes(plistlib.dumps(data, fmt=plistlib.FMT_XML))
    PY
    _, break_status = Open3.capture2e('python3', '-c', break_script, archive, app_name)
    assert(break_status.success?, 'Failed to mutate ODR manifest for broken-reference test')
    broken_out, broken_status = Open3.capture2e('python3', File.join(Delivery::ROOT, 'Scripts/verify-archive.py'), archive)
    assert(!broken_status.success?, 'verify-archive.py must reject dangling NSAssetPacks references')
    assert(broken_out.include?('missing asset pack'), "Unexpected error for dangling pack ref: #{broken_out}")
    _, restore_status = Open3.capture2e('python3', '-c', restore_script, archive, app_name)
    assert(restore_status.success?, 'Failed to restore ODR manifest')

    check_script = <<~PY
      import plistlib, sys
      from pathlib import Path
      archive = Path(sys.argv[1])
      app_name = sys.argv[2]
      assert plistlib.loads((archive / "Info.plist").read_bytes())["ApplicationProperties"]["CFBundleVersion"] == "179765999"
      assert (archive / f"Products/Applications/{app_name}.app/Info.plist").read_bytes().startswith(b"bplist")
      assert plistlib.loads((archive / f"dSYMs/{app_name}.app.dSYM/Contents/Info.plist").read_bytes())["CFBundleVersion"] == "179765999"
    PY
    out, status = Open3.capture2e('python3', '-c', check_script, archive, app_name)
    assert(status.success?, "Stamped plist verification failed for #{app_name}: #{out}")

    next unless app_name == 'MonkeyBoard'

    out, status = Open3.capture2e('python3', stamp_tool, archive, 'not-a-number')
    assert(!status.success? && out.include?('Invalid build number'), 'Invalid build number should fail')

    out, status = Open3.capture2e('python3', stamp_tool, archive, "179765999\n")
    assert(!status.success? && out.include?('Invalid build number'), 'Trailing newline in build number should fail')

    FileUtils.mkdir_p(File.join(app, '_CodeSignature'))
    out, status = Open3.capture2e('python3', stamp_tool, archive, '179766000')
    assert(!status.success? && out.include?('signed bundle'), 'Signed archive mutation should fail')
  end
end
puts 'Verified archive build-number stamping.'

fastfile = File.read(File.join(Delivery::ROOT, 'fastlane/Fastfile'))
assert(
  fastfile.include?('Delivery.with_entitled_archive(archive)'),
  'export_archive_ipa must stage an archive with embedded target entitlements before -exportArchive'
)
assert(
  fastfile.scan('Delivery.verify_ipa_entitlements!').length >= 2,
  'Both export_archive_ipa and match_ipa must verify exported IPA entitlements'
)
pbxproj = File.read(File.join(Delivery::ROOT, 'MonkeyBoard.xcodeproj/project.pbxproj'))
assert(
  pbxproj.scan('CODE_SIGN_ENTITLEMENTS = App/MonkeyBoard.entitlements;').length == 2,
  'MonkeyBoard Debug and Release must wire App/MonkeyBoard.entitlements'
)
assert(
  pbxproj.scan('CODE_SIGN_ENTITLEMENTS = Extension/KeyboardExtension.entitlements;').length == 2,
  'KeyboardExtension Debug and Release must wire Extension/KeyboardExtension.entitlements'
)
puts 'Verified Keychain entitlement wiring and export verification.'
