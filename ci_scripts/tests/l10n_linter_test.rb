require 'minitest/autorun'
require 'fileutils'
require 'tmpdir'
require_relative '../l10n/linter'

class L10nLinterTest < Minitest::Test
  def setup
    @root = Dir.mktmpdir('l10n_linter_test')
  end

  def teardown
    FileUtils.remove_entry(@root)
  end

  def test_removes_unused_keys_and_comments
    # Given a module whose French file has a translator comment and a key missing from English
    dir = module_dir('ModuleA')
    write_strings(dir, 'en', %("Hello" = "Hello";\n))
    write_strings(dir, 'fr', <<~STRINGS)
      /* Greeting shown on the home screen */
      "Hello" = "Bonjour";

      "Removed" = "Supprimé";
    STRINGS

    # When the linter runs
    result = lint([dir], %w[fr])

    # Then the file is rewritten without the comment or the unused key
    assert result.success?
    assert_equal %w[Removed], result.unused_keys.to_a
    assert_equal %("Hello" = "Bonjour";\n), read_strings(dir, 'fr')
  end

  def test_reports_every_parse_error_and_keeps_linting
    # Given two modules with malformed French values, like the stray backslash from 27.0.0
    dir_a = module_dir('ModuleA')
    dir_b = module_dir('ModuleB')
    [dir_a, dir_b].each do |dir|
      write_strings(dir, 'en', %("%1$@ account ending in %2$@" = "%1$@ account ending in %2$@";\n))
    end
    malformed = <<~STRINGS
      /* Comment */
      "%1$@ account ending in %2$@" = "Compte %1$@ se terminant par [\\%2$s]";
    STRINGS
    write_strings(dir_a, 'fr', malformed)
    write_strings(dir_b, 'fr', malformed)
    # ...and valid German files, which come after the French files in each module
    write_strings(dir_a, 'de', %(/* Comment */\n"%1$@ account ending in %2$@" = "%1$@ Konto endet auf %2$@";\n))
    write_strings(dir_b, 'de', %("%1$@ account ending in %2$@" = "%1$@ Konto endet auf %2$@";\n))

    # When the linter runs
    result = lint([dir_a, dir_b], %w[fr de])

    # Then both malformed files are reported with their line and key
    refute result.success?
    assert_equal [strings_path(dir_a, 'fr'), strings_path(dir_b, 'fr')], result.errors.map(&:path)
    result.errors.each do |error|
      assert_equal 2, error.line
      assert_equal '%1$@ account ending in %2$@', error.key
      assert_includes error.to_s, "#{error.path}:2 (key: \"%1$@ account ending in %2$@\")"
    end
    # ...and the malformed files are left unchanged
    assert_equal malformed, read_strings(dir_a, 'fr')
    # ...and the valid files after them are still linted
    assert_equal [strings_path(dir_a, 'de'), strings_path(dir_b, 'de')], result.linted_paths
    assert_equal %("%1$@ account ending in %2$@" = "%1$@ Konto endet auf %2$@";\n), read_strings(dir_a, 'de')
  end

  def test_reports_missing_files_and_keeps_linting
    # Given a module with no Welsh file and a module with one
    dir_a = module_dir('ModuleA')
    dir_b = module_dir('ModuleB')
    [dir_a, dir_b].each { |dir| write_strings(dir, 'en', %("Hello" = "Hello";\n)) }
    write_strings(dir_b, 'cy-GB', %("Hello" = "Helo";\n))

    # When the linter runs
    result = lint([dir_a, dir_b], %w[cy-GB])

    # Then the missing file is reported and the other module is still linted
    assert_equal [strings_path(dir_a, 'cy-GB')], result.errors.map(&:path)
    assert_equal 'Missing strings file', result.errors.first.message
    assert_nil result.errors.first.line
    assert_equal [strings_path(dir_b, 'cy-GB')], result.linted_paths
  end

  def test_skips_module_when_development_language_file_is_malformed
    # Given a module whose English file doesn't parse
    dir = module_dir('ModuleA')
    write_strings(dir, 'en', %("Hello" = "Hel\\lo";\n))
    write_strings(dir, 'fr', %(/* Comment */\n"Hello" = "Bonjour";\n))

    # When the linter runs
    result = lint([dir], %w[fr])

    # Then the English file is reported and the French file isn't rewritten against it
    assert_equal [strings_path(dir, 'en')], result.errors.map(&:path)
    assert_empty result.linted_paths
    assert_equal %(/* Comment */\n"Hello" = "Bonjour";\n), read_strings(dir, 'fr')
  end

  def test_lint_script_exits_nonzero_and_lists_all_errors
    # Given the real lint script, run against a repo with two malformed files
    dir_a = module_dir('ModuleA')
    dir_b = module_dir('ModuleB')
    [dir_a, dir_b].each do |dir|
      write_strings(dir, 'en', %("Hello" = "Hello";\n))
      write_strings(dir, 'fr', %("Hello" = "Bon\\jour";\n))
    end
    File.write(File.join(@root, 'modules.yaml'), <<~YAML)
      modules:
        - localization_dir: ModuleA
        - localization_dir: ModuleB
    YAML
    script = File.expand_path('../l10n/lint.rb', __dir__)
    # Only lint French so the fixture doesn't need every configured language
    runner = <<~RUBY
      require #{File.expand_path('../l10n/config', __dir__).inspect}
      Object.send(:remove_const, :LANGUAGES)
      LANGUAGES = %w[fr].freeze
      load #{script.inspect}
    RUBY

    # When the script runs
    output = Dir.chdir(@root) { IO.popen(['ruby', '-e', runner], err: %i[child out], &:read) }

    # Then it fails and names both files
    refute $?.success?, output
    assert_includes output, 'ERR: 2 strings file(s) could not be linted'
    assert_includes output, 'ModuleA/Resources/Localizations/fr.lproj/Localizable.strings:1 (key: "Hello")'
    assert_includes output, 'ModuleB/Resources/Localizations/fr.lproj/Localizable.strings:1 (key: "Hello")'
  end

  private

  def lint(dirs, languages)
    L10nLinter.lint(localization_dirs: dirs, languages: languages, development_language: 'en')
  end

  def module_dir(name)
    File.join(@root, name)
  end

  def strings_path(dir, language)
    L10nLinter.strings_path(dir, language)
  end

  def write_strings(dir, language, contents)
    path = strings_path(dir, language)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, contents)
  end

  def read_strings(dir, language)
    File.read(strings_path(dir, language))
  end
end
