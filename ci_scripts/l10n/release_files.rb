# frozen_string_literal: true

require 'open3'
require_relative 'linter'

# Finds and stages the localized strings files written by the Lokalise download.
module L10nReleaseFiles
  module_function

  # @return [Array<String>] Existing localized strings files, tracked or not.
  def existing_paths(localization_dirs:, languages:, root: Dir.pwd)
    localization_dirs.product(languages).map do |dir, language|
      L10nLinter.strings_path(dir, language)
    end.select { |path| ::File.file?(::File.join(root, path)) }
  end

  # Stages every existing localized strings file, including new ones.
  #
  # `git add -u` only stages tracked files, so a language's first download
  # (e.g. ar-SA or cy-GB for a module) would otherwise be left out of the
  # release commit. Only the files named by the localization config are
  # staged, so unrelated untracked files stay out of the commit.
  #
  # @return [Array<String>] The paths passed to `git add`.
  def stage(localization_dirs:, languages:, root: Dir.pwd)
    paths = existing_paths(localization_dirs: localization_dirs, languages: languages, root: root)
    return paths if paths.empty?

    output, status = Open3.capture2e('git', 'add', '--', *paths, chdir: root)
    raise "git add failed for localized strings files:\n#{output}" unless status.success?

    paths
  end
end
