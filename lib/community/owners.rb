# frozen_string_literal: true

require "yaml"
require "date"

module Community
  # Reads owners.yaml. Every tool goes through here, so they all accept the same
  # file: a claim date written as the file's own example shows
  # (`claimed: 2026-11-02`) is a Date to YAML, which safe loading refuses
  # unless it's permitted.
  module Owners
    class Invalid < StandardError; end

    module_function

    KEY_RE   = %r{\A(?:gs|dr)/[^/]+\.lic\z}
    LOGIN_RE = /\A[A-Za-z0-9](?:[A-Za-z0-9]|-(?=[A-Za-z0-9])){0,38}\z/
    TOP      = %w[scripts imported_from].freeze
    FIELDS   = %w[owners legacy_author header_author claimed].freeze

    # @param text [String, nil] the file's contents
    # @return [Hash] {"scripts" => {...}, ...}; {} only for an empty file
    # @raise [Invalid] naming the entry at fault, for any shape another tool
    #   would trip on (automerge, CODEOWNERS, the manifest, the mirror's sync)
    def parse(text)
      data = YAML.safe_load(text.to_s, permitted_classes: [Date])
      return {} if data.nil?
      raise Invalid, "owners.yaml must be a mapping with a scripts: section" unless data.is_a?(Hash)

      extra = data.keys - TOP
      raise Invalid, "owners.yaml: unknown top-level key #{extra.first.inspect} (expected scripts: or imported_from:)" unless extra.empty?
      scripts = data["scripts"]
      raise Invalid, "owners.yaml: the scripts: section is missing or not a mapping of game/name.lic entries" unless scripts.is_a?(Hash)

      scripts.each { |key, entry| check_entry(key, entry) }
      data
    rescue Psych::Exception => e
      raise Invalid, "owners.yaml does not parse: #{e.message}"
    end

    def check_entry(key, entry)
      raise Invalid, "owners.yaml: #{key.inspect} is not a game/name.lic key (gs/... or dr/...)" unless key.is_a?(String) && key =~ KEY_RE
      raise Invalid, "owners.yaml: #{key}: must be a mapping (owners:, legacy_author:, ...)" unless entry.is_a?(Hash)

      extra = entry.keys - FIELDS
      raise Invalid, "owners.yaml: #{key}: unknown field #{extra.first.inspect} (expected #{FIELDS.join(', ')})" unless extra.empty?
      owners = entry["owners"]
      unless owners.nil? || (owners.is_a?(Array) && owners.all? { |o| o.is_a?(String) && o =~ LOGIN_RE })
        raise Invalid, "owners.yaml: #{key}: owners must be a list of GitHub logins, e.g. owners: [alice] (got #{owners.inspect[0, 60]})"
      end
      %w[legacy_author header_author].each do |f|
        raise Invalid, "owners.yaml: #{key}: #{f} must be text" unless entry[f].nil? || entry[f].is_a?(String)
      end
      raise Invalid, "owners.yaml: #{key}: claimed must be a date, e.g. claimed: 2026-11-02" unless entry["claimed"].nil? || entry["claimed"].is_a?(Date)
    end

    def load_file(path) = File.exist?(path) ? parse(File.read(path)) : {}
  end
end
