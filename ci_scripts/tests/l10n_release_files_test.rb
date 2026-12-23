require 'minitest/autorun'
require 'fileutils'
require 'open3'
require 'tmpdir'
require_relative '../l10n/release_files'

class L10nReleaseFilesTest < Minitest::Test
  def setup
    @root = Dir.mktmpdir('l10n_release_files_test')
    git('init', '-q')
    git('config', 'user.email', 'test@example.com')
    git('config', 'user.name', 'Test')
  end

  def teardown
    FileUtils.remove_entry(@root)
  end

  def test_stages_new_and_modified_locale_files_only
    # Given a committed French file
    write('ModuleA/Resources/Localizations/fr.lproj/Localizable.strings', %("Hello" = "Bonjour";\n))
    git('add', '.')
    git('commit', '-q', '-m', 'Initial')
    # ...and a download that changes French and adds Arabic and Welsh for the first time
    write('ModuleA/Resources/Localizations/fr.lproj/Localizable.strings', %("Hello" = "Salut";\n))
    write('ModuleA/Resources/Localizations/ar-SA.lproj/Localizable.strings', %("Hello" = "مرحبا";\n))
    write('ModuleA/Resources/Localizations/cy-GB.lproj/Localizable.strings', %("Hello" = "Helo";\n))
    # ...and untracked files that aren't part of the localization config
    write('ModuleA/Resources/Localizations/tk.lproj/Localizable.strings', %("Hello" = "Salam";\n))
    write('ModuleB/Resources/Localizations/fr.lproj/Localizable.strings', %("Hello" = "Bonjour";\n))
    write('notes.txt', 'scratch')

    # When release prep stages the localization files
    staged = L10nReleaseFiles.stage(localization_dirs: %w[ModuleA], languages: %w[ar-SA cy-GB fr], root: @root)

    # Then the new and modified configured files are staged, and nothing else
    expected = %w[
      ModuleA/Resources/Localizations/ar-SA.lproj/Localizable.strings
      ModuleA/Resources/Localizations/cy-GB.lproj/Localizable.strings
      ModuleA/Resources/Localizations/fr.lproj/Localizable.strings
    ]
    assert_equal expected, staged.sort
    assert_equal expected, git('diff', '--cached', '--name-only').split("\n").sort
  end

  def test_skips_languages_without_a_file
    # Given a module with only a French file
    write('ModuleA/Resources/Localizations/fr.lproj/Localizable.strings', %("Hello" = "Bonjour";\n))

    # When release prep stages the localization files
    staged = L10nReleaseFiles.stage(localization_dirs: %w[ModuleA], languages: %w[ar-SA fr], root: @root)

    # Then only the existing file is staged
    assert_equal %w[ModuleA/Resources/Localizations/fr.lproj/Localizable.strings], staged
  end

  private

  def write(path, contents)
    full_path = File.join(@root, path)
    FileUtils.mkdir_p(File.dirname(full_path))
    File.write(full_path, contents)
  end

  def git(*args)
    output, status = Open3.capture2e('git', *args, chdir: @root)
    raise "git #{args.join(' ')} failed: #{output}" unless status.success?

    output
  end
end
