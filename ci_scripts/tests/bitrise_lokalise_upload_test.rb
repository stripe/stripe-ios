require 'minitest/autorun'
require 'open3'
require 'yaml'

# Checks when the Bitrise Lokalise upload step uploads, without uploading.
class BitriseLokaliseUploadTest < Minitest::Test
  BITRISE_YML = File.expand_path('../../bitrise.yml', __dir__)
  UPLOAD_COMMAND = 'bundle exec ./ci_scripts/upload_localized_strings_to_lokalise.sh'.freeze

  def setup
    @config = YAML.load_file(BITRISE_YML, aliases: true)
  end

  def test_uploads_on_master_push
    assert_uploads('BITRISE_GIT_BRANCH' => 'master')
  end

  def test_skips_pull_request_builds
    refute_uploads('BITRISE_PULL_REQUEST' => '7519', 'BITRISE_GIT_BRANCH' => 'feature/move-strings')
    # ...including PRs whose source branch is named master, e.g. from a fork
    refute_uploads('BITRISE_PULL_REQUEST' => '7519', 'BITRISE_GIT_BRANCH' => 'master')
  end

  def test_skips_other_branches
    refute_uploads('BITRISE_GIT_BRANCH' => 'releases/27.1.0')
    refute_uploads({})
  end

  def test_runs_on_master_pushes_and_pull_requests
    # The step's own check is what keeps PR builds from uploading, so the
    # workflow needs to stay in the master pipeline.
    pipelines = @config['pipelines']
    assert_includes pipelines['master-trigger-pipeline']['workflows'].keys, 'record-all-snapshots-and-lokalise'
    assert_includes pipelines['main-trigger-pipeline']['workflows'].keys, 'record-all-snapshots-and-lokalise'
    triggers = @config['trigger_map']
    assert_includes triggers, { 'push_branch' => 'master', 'pipeline' => 'master-trigger-pipeline' }
  end

  def test_upload_is_the_only_workflow_step_that_calls_the_upload_script
    contents = @config['workflows'].flat_map do |_, workflow|
      (workflow['steps'] || []).map { |step| script_content(step.values.first) }
    end.compact
    assert_equal 1, contents.count { |content| content.include?('upload_localized_strings_to_lokalise') }
  end

  private

  def upload_step
    steps = @config['workflows']['record-all-snapshots-and-lokalise']['steps']
    steps.map(&:values).map(&:first).find { |step| step.is_a?(Hash) && step['title'] == 'Upload strings to lokalise' }
  end

  def script_content(step)
    return nil unless step.is_a?(Hash)

    Array(step['inputs']).map { |input| input['content'] }.compact.first
  end

  # Runs the step's script with the upload command replaced by an echo.
  def run_step(env)
    content = script_content(upload_step)
    assert_includes content, UPLOAD_COMMAND
    script = content.sub(UPLOAD_COMMAND, 'echo WOULD_UPLOAD')
    clean_env = { 'BITRISE_PULL_REQUEST' => nil, 'BITRISE_GIT_BRANCH' => nil }.merge(env)
    output, status = Open3.capture2e(clean_env, 'bash', '-c', script)
    assert status.success?, output
    output
  end

  def assert_uploads(env)
    assert_includes run_step(env), 'WOULD_UPLOAD'
  end

  def refute_uploads(env)
    output = run_step(env)
    refute_includes output, 'WOULD_UPLOAD'
    assert_includes output, 'skipping Lokalise upload'
  end
end
