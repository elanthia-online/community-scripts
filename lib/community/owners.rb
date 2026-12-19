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

    # @param text [String, nil] the file's contents
    # @return [Hash] {"scripts" => {...}, ...}; {} for a missing or empty file
    # @raise [Invalid] with a message a maintainer can act on
    def parse(text)
      data = YAML.safe_load(text.to_s, permitted_classes: [Date]) || {}
      raise Invalid, "owners.yaml must be a mapping with a scripts: section" unless data.is_a?(Hash)
      raise Invalid, "owners.yaml: scripts: must be a mapping of game/name.lic entries" unless data.fetch("scripts", {}).is_a?(Hash)

      data
    rescue Psych::Exception => e
      raise Invalid, "owners.yaml does not parse: #{e.message}"
    end

    def load_file(path) = File.exist?(path) ? parse(File.read(path)) : {}
  end
end
