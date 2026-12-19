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

    GAMES    = %w[gs dr any].freeze
    KEY_RE   = %r{\A(?:#{GAMES.join('|')})/[^/]+\.lic\z}
    # A key as check_layout accepts it: plain or double-quoted, and only
    # characters both readers treat the same (no escapes, quotes or " #")
    KEY_LINE = %r{\A  ("?)((?:#{GAMES.join('|')})/[A-Za-z0-9_.+-]+\.lic)\1:\z}
    LOGIN_RE = /\A[A-Za-z0-9](?:[A-Za-z0-9]|-(?=[A-Za-z0-9])){0,38}\z/
    TOP      = %w[scripts imported_from].freeze
    FIELDS   = %w[owners legacy_author header_author claimed].freeze

    # @param text [String, nil] the file's contents
    # @return [Hash] {"scripts" => {...}, ...}; {} only for an empty file
    # @raise [Invalid] naming the entry at fault, for any shape another tool
    #   would trip on (automerge, CODEOWNERS, the manifest, the mirror's sync)
    def parse(text)
      check_layout(text.to_s)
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

    # automerge re-reads owners.yaml from main with a small reader
    # (.github/scripts/yaml.cjs; github-script has no YAML library). So the
    # file must stay in the layout bin/import writes, which both read the same
    # way: one "  game/name.lic:" line per script, its fields four spaces in,
    # and owners as [a, b] on one line or a block list. Anything else (a
    # {flow} entry, a list over several lines, ? keys, anchors, tags) is
    # refused here rather than read differently there.
    FIELD_LINE = /\A    (#{FIELDS.join('|')}):(?: (.*))?\z/
    def check_layout(text)
      # Psych breaks lines at these too; this check and yaml.cjs split on
      # \n (and \r\n) only
      if text.b.match?(/\xC2\x85|\xE2\x80[\xA8\xA9]|\r(?!\n)/n)
        raise Invalid, "owners.yaml contains a line break other than LF or CRLF (a lone CR, U+0085, U+2028 or U+2029)"
      end

      started = false # "---" only before the first content line: one document
      section = nil
      in_list = false
      wrapped = false # a long author name continues on deeper lines
      current = nil
      text.each_line.with_index(1) do |raw, n|
        line = raw.chomp.sub(/\r\z/, "")
        next if line.strip.empty? || line.lstrip.start_with?("#") || (line == "---" && !started)

        started = true
        bad = ->(why) { raise Invalid, "owners.yaml line #{n}#{" (#{current})" if current}: #{why}; use the layout of the existing entries (owners: [alice] or a block list)" }
        if wrapped && line =~ /\A {6,}\S/
          # yaml.cjs reads any line with a colon as a field
          bad.("a wrapped author line can't contain \":\" (automerge would read it as a field); keep the name on one line") if line.include?(":")
          next
        end
        wrapped = false
        if line =~ /\A(\w+):\s*(\{\})?\s*\z/
          section = Regexp.last_match(1)
          bad.("unknown top-level key #{section.inspect} (expected scripts: or imported_from:)") unless TOP.include?(section)
          in_list = false
        elsif section == "scripts" && (k = line.match(KEY_LINE))
          current = k[2]
          in_list = false
        elsif section == "scripts" && line =~ /\A  (\S.*):\z/
          bad.("#{Regexp.last_match(1).inspect} is not a game/name.lic key (#{GAMES.map { |g| "#{g}/..." }.join(', ')}, " \
               "plain or in double quotes, using only A-Z a-z 0-9 _ . + -)")
        elsif section == "scripts" && (m = line.match(FIELD_LINE))
          value = m[2].to_s.strip
          in_list = m[1] == "owners" && value.empty?
          wrapped = %w[legacy_author header_author].include?(m[1])
          bad.("owners must be [a, b] on one line, or a block list") if m[1] == "owners" && !value.empty? && value !~ /\A\[[^\[\]{}]*\](\s+#.*)?\z/
          bad.("anchors, aliases and tags aren't supported") if value =~ /\A[&*!]/
        elsif section == "scripts" && in_list && line =~ /\A    (  )?- [^\s&*!\[{]/
          next
        elsif section == "scripts" && line =~ /\A    (\w+):/
          bad.("unknown field #{Regexp.last_match(1).inspect} (expected #{FIELDS.join(', ')})")
        elsif section == "imported_from" && line =~ /\A  \w+: \S/
          next
        else
          bad.("unexpected line #{line.strip[0, 40].inspect}")
        end
      end
    end

    def check_entry(key, entry)
      raise Invalid, "owners.yaml: #{key.inspect} is not a game/name.lic key (gs/..., dr/... or any/...)" unless key.is_a?(String) && key =~ KEY_RE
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
