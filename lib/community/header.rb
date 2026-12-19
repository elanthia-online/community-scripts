# frozen_string_literal: true

module Community
  # Reads the metadata block at the top of a Lich script.
  #
  # Two styles are in use on the old repository (counts from the 2026-12 mirror
  # of 2,377 scripts): a leading =begin/=end block (1,780 scripts) and
  # "# key: value" comment lines (89). 508 scripts have neither. The patterns
  # for tags, version and author are the ones scripts/lib/jinx_manifest.rb
  # uses, so the manifest this repository publishes reads the same fields.
  module Header
    BLOCK   = /\A(?:[ \t]*(?:#[^\n]*)?\r?\n)*?=begin[ \t]*\r?\n(.*?)^=end/m
    FIELD   = ->(key) { /^[\s\t#]*#{key}\s*:[ \t]*(.*?)[ \t]*$/i }
    GAMES   = {
      "gs" => "gs", "gsiv" => "gs", "gs4" => "gs", "gemstone" => "gs", "gemstone iv" => "gs", "gemstone4" => "gs",
      "dr" => "dr", "dragonrealms" => "dr",
      "any" => "any", "all" => "any", "both" => "any"
    }.freeze

    Meta = Struct.new(:block, :author, :game, :tags, :version, :required, keyword_init: true) do
      def present? = !block.nil? || !(author.nil? && version.nil? && tags.nil?)
    end

    module_function

    # @param source [String] the script's bytes
    # @return [Meta]
    def parse(source)
      text = source.dup.force_encoding(Encoding::UTF_8)
      text = source.b unless text.valid_encoding?
      block = text[BLOCK, 1]
      # Without a block, fields are read from the leading comment lines only.
      scope = block || leading_comments(text)
      Meta.new(
        block: block,
        author: field(scope, "author"),
        game: normalize_game(field(scope, "game")),
        tags: field(scope, "tags")&.split(",")&.map(&:strip)&.reject(&:empty?),
        version: field(scope, "version"),
        required: field(scope, "required")
      )
    end

    def field(text, key)
      return nil if text.nil?

      m = text.match(FIELD.call(key))
      # Old scripts can carry a single-byte (Latin-1) name; the manifest is
      # JSON, so the field is made valid UTF-8 (the script itself is untouched)
      v = m && m[1].dup.force_encoding(Encoding::UTF_8).scrub.strip
      v.nil? || v.empty? ? nil : v
    end

    # Lines of comments before the first line of code.
    def leading_comments(text)
      text.each_line.take_while { |l| l =~ /\A\s*(#|\z)/ }.join
    end

    # "GemStone IV", "gs", "DR", "any" and friends -> "gs" | "dr" | "any";
    # anything else (including nil) -> nil.
    def normalize_game(value)
      return nil if value.nil?

      GAMES[value.downcase.strip.sub(/\(.*\)/, "").strip]
    end

    # Gem::Version for "1.2.3", "v1.2" or "1.0.1a"; nil for text that isn't a
    # version ("defunct", ".5prelease", "0.1(beta)").
    def version_of(value)
      return nil if value.nil?

      v = value.strip.sub(/\Av/i, "")
      Gem::Version.correct?(v) ? Gem::Version.new(v) : nil
    end
  end
end
