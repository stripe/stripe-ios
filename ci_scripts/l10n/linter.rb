# frozen_string_literal: true

require 'set'
require 'dotstrings'

# Lints and normalizes the localized `Localizable.strings` files of each module.
#
# For every module and language, the linter removes keys that aren't in the
# development language's file and rewrites the file without comments.
#
# Files that are missing or fail to parse are left untouched and reported as
# errors. Linting continues past them so that every problem is reported in a
# single run.
module L10nLinter
  # A file that couldn't be linted.
  #
  # `line` and `key` are set when the parser reported a line and that line
  # starts with a quoted key.
  Error = Struct.new(:path, :message, :line, :key, keyword_init: true) do
    def to_s
      location = line ? "#{path}:#{line}" : path
      key_info = key ? " (key: \"#{key}\")" : ''
      "#{location}#{key_info}: #{message}"
    end
  end

  Result = Struct.new(:errors, :unused_keys, :linted_paths, keyword_init: true) do
    def success?
      errors.empty?
    end
  end

  KEY_PATTERN = /\A\s*"((?:[^"\\]|\\.)*)"\s*=/.freeze

  module_function

  def strings_path(localization_dir, language)
    ::File.join(localization_dir, 'Resources', 'Localizations', "#{language}.lproj", 'Localizable.strings')
  end

  # Lints every language file for every localization directory.
  #
  # @param localization_dirs [Array<String>] Module directories that contain `Resources/Localizations`.
  # @param languages [Array<String>] Languages to lint, not including the development language.
  # @param development_language [String] The language whose keys are the source of truth.
  # @param write [Boolean] Whether to rewrite linted files.
  # @param log [IO, nil] Where to print progress, or nil for silence.
  # @return [Result]
  def lint(localization_dirs:, languages:, development_language:, write: true, log: nil)
    errors = []
    unused_keys = Set.new
    linted_paths = []

    localization_dirs.each do |localization_dir|
      source_path = strings_path(localization_dir, development_language)
      source, source_error = load_strings(source_path)
      if source_error
        errors << source_error
        next
      end

      source_keys = source.keys

      languages.each do |language|
        path = strings_path(localization_dir, language)
        log&.puts "Linting #{path}..."

        strings, error = load_strings(path)
        if error
          errors << error
          next
        end

        (strings.keys - source_keys).each do |key|
          unused_keys << key
          strings.delete(key)
        end

        # Rewrite the file for consistent formatting and to drop translator comments.
        ::File.write(path, strings.to_s(comments: false)) if write
        linted_paths << path
      end
    end

    Result.new(errors: errors, unused_keys: unused_keys, linted_paths: linted_paths)
  end

  # @return [Array(DotStrings::File, nil), Array(nil, Error)]
  def load_strings(path)
    [DotStrings.parse_file(path), nil]
  rescue Errno::ENOENT
    [nil, Error.new(path: path, message: 'Missing strings file')]
  rescue DotStrings::ParsingError => e
    [nil, parsing_error(path, e)]
  end

  def parsing_error(path, exception)
    line = exception.message[/ at line (\d+),/, 1]&.to_i
    key = nil
    if line
      text = ::File.foreach(path).with_index(1).find { |_, index| index == line }&.first
      key = text&.match(KEY_PATTERN)&.captures&.first
    end
    Error.new(path: path, message: exception.message, line: line, key: key)
  end
end
