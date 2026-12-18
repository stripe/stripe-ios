#!/usr/bin/env ruby

# frozen_string_literal: true

require 'colorize'

require_relative 'config'
require_relative 'linter'

result = L10nLinter.lint(
  localization_dirs: LOCALIZATION_DIRECTORIES,
  languages: LANGUAGES,
  development_language: DEVELOPMENT_LANGUAGE,
  log: $stdout
)

unless result.unused_keys.empty?
  puts "WARN: Found and removed #{result.unused_keys.count} unused keys. Consider removing them from Lokalise:".yellow
  puts ''

  result.unused_keys.each do |string|
    puts "\"#{string}\"".yellow
  end
end

unless result.success?
  puts ''
  puts "ERR: #{result.errors.count} strings file(s) could not be linted and were left unchanged:".red
  result.errors.each do |error|
    puts "  #{error}".red
  end
  puts ''
  puts 'Fix these values (in Lokalise and in the downloaded files), then re-run ci_scripts/l10n/lint.rb.'.red
  exit 1
end
