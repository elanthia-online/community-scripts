# frozen_string_literal: true

require "open3"
require "yaml"
require_relative "header"
require_relative "owners"
require_relative "ascii"

module Community
  # The pull-request checks (lich-5#1678 §5.1.2), applied to the files a change
  # touches. Each finding is blocking (fails CI) or a flag (CI passes, but the
  # PR gets `needs-review` and is kept out of auto-merge).
  #
  # Rules for scripts that already exist on the base branch are gentler than
  # for new ones, because 516 of the 2,329 imported scripts have no header and
  # 1,395 no version: an update to such a script must add what is missing
  # rather than be blocked for what the import never had.
  module Checks
    Finding = Struct.new(:file, :kind, :level, :message) do
      def blocking? = level == :block
      def to_h = { "file" => file, "kind" => kind.to_s, "level" => level.to_s, "message" => message }
    end

    # any/ holds scripts that run in both games
    GAMES        = %w[gs dr any].freeze
    SCRIPT_DIRS  = GAMES.map { |g| "scripts/#{g}" }.freeze
    ARCHIVE_DIRS = GAMES.map { |g| "archive/#{g}" }.freeze
    DATA_RE      = %r{\Adata/(gs|dr|any)/([^/]+)/.+\z}
    NEW_NAME_RE  = /\A[a-z0-9][a-z0-9_-]*\.lic\z/
    MAX_SCRIPT   = 1_000_000
    MAX_DATA     = 5_000_000
    REWRITE_FLAG = 0.80

    # Newly introduced code that warrants a human look (flags, never blocks).
    RISKY = {
      "eval"    => /\b(?:eval|instance_eval|class_eval|module_eval)\b/,
      "shell"   => /\b(?:system|exec|spawn)\s*\(|`[^`\n]*`|%x[\(\[\{]|IO\.popen|Open3|Process\.(?:spawn|fork)/,
      "network" => /Net::HTTP|URI\.open|open-uri|TCPSocket|TCPServer|UDPSocket|Socket\b|OpenSSL::SSL/,
      "files"   => /File\.(?:write|delete|unlink|rename)|FileUtils\.(?:rm|mv|cp)/,
      "obfusc"  => /\.unpack1?\(|\.pack\(|\[["'][A-Za-z0-9+\/=]{200,}["']|Base64\.(?:strict_)?decode64/
    }.freeze
    STDLIB = %w[json yaml time date set digest openssl net/http uri open-uri fileutils tempfile tmpdir base64 zlib
                securerandom stringio cgi erb open3 socket logger benchmark csv timeout thread monitor singleton
                forwardable ostruct pp English io/console readline rbconfig shellwords optparse bigdecimal
                psych prism ripper find pathname observer delegate weakref].freeze

    module_function

    # A server sync (lich-5#1678): eo-review-bot copying what authors uploaded
    # to the old repository server, for scripts nobody has claimed. Those files
    # were already live for players, and most predate the header rules, so only
    # where they go and whose they are is checked, not their contents.
    # @return [Array<Finding>]
    def run_sync(changed, base_owners: {}, tree: nil)
      claimed = (base_owners || {}).fetch("scripts", {}).select { |_, e| Array(e && e["owners"]).any? }.keys.to_set
      changed.flat_map do |c|
        path = c[:path]
        m = path.match(%r{\A(?:scripts|archive)/(gs|dr|any)/([^/]+\.lic)\z}) || path.match(DATA_RE)
        unless m
          next [Finding.new(path, :path, :block, "a server sync may only change scripts/, archive/ and data/")]
        end

        key = path.start_with?("data/") ? "#{m[1]}/#{m[2]}.lic" : "#{m[1]}/#{m[2]}"
        f = []
        f << Finding.new(path, :claimed, :block, "#{key} has an owner; a server sync only touches unclaimed scripts") if claimed.include?(key)
        f.concat(sync_archive_findings(c, changed))
        # The same one-name-per-game rule as any other new script
        f.concat(name_findings(c, tree)) if tree && path.start_with?("scripts/") && c[:base].nil? && c[:head]
        f
      end
    end

    # @param changed [Array<Hash>] {path:, status: "A"|"M"|"D"|"R", head: String|nil, base: String|nil}
    #   head/base are file contents (nil when the file is absent on that side)
    # @param base_owners [Hash] owners.yaml from the base branch (never the PR's copy)
    # @param tree [Array<String>] every scripts/<game>/*.lic path on head, for
    #   the name check across folders (nil skips it)
    # @return [Array<Finding>]
    def run(changed, base_owners: {}, ruby: RbConfig.ruby, tree: nil)
      findings = []
      moved = moves_to_any(changed)
      archived = changed.select { |c| c[:path].start_with?("archive/") && c[:head] }.map { |c| c[:path].sub(%r{\Aarchive/}, "scripts/") } +
                 moved.values.flatten
      changed.each do |c|
        path = c[:path]
        unless allowed_path?(path)
          findings << Finding.new(path, :path, :block, "only scripts/<game>/*.lic, data/<game>/<script>/**, archive/<game>/*.lic and the repository's own files may change")
          next
        end
        # A claim edit must leave owners.yaml readable by every tool, or the
        # next sync, CODEOWNERS run and site build would stop on it. Deleting
        # or emptying it would drop every claim at once.
        if path == "owners.yaml"
          begin
            count = ->(text) { Owners.parse(text).fetch("scripts", {}).size }
            if c[:base] && (c[:head].nil? || (count.(c[:head]).zero? && (count.(c[:base]) rescue 0).positive?))
              findings << Finding.new(path, :owners, :block, "owners.yaml can't be deleted or emptied; it holds every claim")
            elsif c[:head]
              Owners.parse(c[:head])
            end
          rescue Owners::Invalid => e
            findings << Finding.new(path, :owners, :block, e.message)
          end
          next
        end
        # Scripts leave scripts/ only by moving to archive/; an archived one is
        # removed only by the team, on request, so its deletion is reviewed
        if c[:status] == "D" && ARCHIVE_DIRS.any? { |d| path.start_with?("#{d}/") }
          findings << Finding.new(path, :archive_delete, :flag, "deletes an archived script; the team removes archived scripts on request")
          next
        end
        next if c[:status] == "D" && !SCRIPT_DIRS.any? { |d| path.start_with?("#{d}/") }

        case path
        when %r{\Ascripts/(gs|dr|any)/([^/]+)\z}
          # A script moved unchanged into any/ is not a new script: it keeps
          # the header it had, like an archive move. Its name is still
          # checked: a twin left behind in gs/ or dr/ would clash with it.
          findings.concat(script_findings(c, ruby: ruby, archived: archived)) unless moved.key?(path)
          findings.concat(name_findings(c, tree)) if tree && c[:base].nil? && c[:head]
        when %r{\Aarchive/(gs|dr|any)/([^/]+)\z}
          # Only archive_findings applies: an archived file must be the exact
          # copy that left scripts/, so it is never judged as a new script
          # (imported scripts would fail the header, name and ASCII rules).
        when DATA_RE
          findings << Finding.new(path, :size, :block, "data file over #{MAX_DATA / 1_000_000} MB") if c[:head] && c[:head].bytesize > MAX_DATA
        end
      end
      findings.concat(archive_findings(changed))
      findings
    end

    def allowed_path?(path)
      return true if path =~ %r{\A(scripts|archive)/(gs|dr|any)/[^/]+\.lic\z}
      return true if path =~ DATA_RE
      # The repository's own files are allowed through here; automerge.yml
      # keeps any PR touching them out of auto-merge.
      path =~ %r{\A(\.github/|bin/|lib/|test/|ref/|docs/|owners\.yaml\z|README|CONTRIBUTING|LICENSE|Gemfile|\.rubocop|\.gitattributes|\.gitignore)}
    end

    def script_findings(c, ruby:, archived: [])
      path, head, base = c[:path], c[:head], c[:base]
      f = []
      name = File.basename(path)
      if base.nil? # a new file
        f << Finding.new(path, :name, :block, "new script names must match #{NEW_NAME_RE.inspect} (lowercase)") unless name =~ NEW_NAME_RE
      end
      if path.start_with?("scripts/") && c[:status] == "D"
        f << Finding.new(path, :delete, :block, "scripts are not deleted; move the file to archive/<game>/ instead") unless archived.include?(path)
        return f
      end
      return f if head.nil?

      f << Finding.new(path, :size, :block, "script over #{MAX_SCRIPT / 1_000_000} MB") if head.bytesize > MAX_SCRIPT
      Ascii.violations(head).first(5).each do |v|
        f << Finding.new(path, :ascii, :block, format("non-ASCII character at line %d, col %d (U+%04X); the old repository refused these too", v.line, v.col, v.codepoint))
      end
      f.concat(syntax_findings(path, head, ruby: ruby))
      f.concat(header_findings(path, head, base))
      f.concat(risk_findings(path, head, base)) if path.start_with?("scripts/")
      f
    end

    def header_findings(path, head, base)
      meta = Header.parse(head)
      f = []
      if base.nil?
        %w[author game tags version].each do |k|
          f << Finding.new(path, :header, :block, "new scripts need a header with author, game, tags and version; #{k} is missing") if meta.public_send(k).nil? && k != "game"
        end
        f << Finding.new(path, :header, :block, "new scripts need `game: gs`, `game: dr` or `game: any` in the header") if meta.game.nil?
        f << Finding.new(path, :version, :block, "version #{meta.version.inspect} is not a version number (1.2.3)") if meta.version && Header.version_of(meta.version).nil?
      else
        old = Header.parse(base)
        new_v, old_v = Header.version_of(meta.version), Header.version_of(old.version)
        if new_v.nil?
          f << Finding.new(path, :version, :block, old_v ? "the version header was removed or is no longer a version number" : "an update must add a `version:` header (this script had none)")
        elsif old_v && new_v <= old_v
          f << Finding.new(path, :version, :block, "version must be higher than #{old_v} on main (got #{new_v})")
        end
        f << Finding.new(path, :header, :block, "an update must add an `author:` header (this script had none)") if meta.author.nil?
      end
      f
    end

    def syntax_findings(path, head, ruby:)
      out, status = Open3.capture2e(ruby, "-c", "-", stdin_data: head)
      status.success? ? [] : [Finding.new(path, :syntax, :block, "ruby -c: #{out.lines.first(3).join(' ').strip}")]
    end

    # Flags only; compares head with base so long-standing code never trips
    # them, only what this change adds.
    def risk_findings(path, head, base)
      f = []
      added = base ? added_lines(base, head) : head.lines
      RISKY.each do |kind, re|
        hits = added.grep(re)
        f << Finding.new(path, :risky, :flag, "adds #{kind} code (#{hits.size} line#{'s' if hits.size != 1}), e.g. #{hits.first.strip[0, 80]}") unless hits.empty?
      end
      gems = added.map { |l| l[/\A\s*require\s+["']([^"']+)["']/, 1] }.compact.reject { |g| STDLIB.include?(g) }
      f << Finding.new(path, :risky, :flag, "adds require of #{gems.uniq.join(', ')} (not standard library)") unless gems.empty?
      long = added.count { |l| l.bytesize > 1000 }
      f << Finding.new(path, :risky, :flag, "adds #{long} line#{'s' if long != 1} over 1000 characters") if long.positive?
      if base
        ratio = 1.0 - (head.lines & base.lines).size.to_f / [head.lines.size, 1].max
        f << Finding.new(path, :rewrite, :flag, format("rewrites %d%% of the script in one change", (ratio * 100).round)) if ratio >= REWRITE_FLAG && base.lines.size > 20
      end
      f
    end

    def added_lines(base, head)
      head.lines - base.lines
    end

    # Scripts moved into scripts/any/ from gs/ or dr/, byte for byte:
    # { "scripts/any/x.lic" => ["scripts/gs/x.lic", ...] }. Both copies of a
    # script that was in gs/ and dr/ may go in one move, if each is identical.
    def moves_to_any(changed)
      by_path = changed.to_h { |c| [c[:path], c] }
      changed.each_with_object({}) do |c, out|
        next unless c[:status] == "A" && c[:head] && (m = c[:path].match(%r{\Ascripts/any/([^/]+)\z}))

        srcs = %w[gs dr].map { |g| by_path["scripts/#{g}/#{m[1]}"] }.compact.select { |s| s[:status] == "D" }
        out[c[:path]] = srcs.map { |s| s[:path] } if srcs.any? && srcs.all? { |s| s[:base] == c[:head] }
      end
    end

    # One name per game: a script in any/ is offered to both games, so its
    # name may not also be in gs/ or dr/, and no folder may hold two names
    # that differ only by case (;repository and the site would have two
    # scripts of that name for one game).
    def name_findings(c, tree)
      game, name = c[:path].match(%r{\Ascripts/(gs|dr|any)/([^/]+)\z}).captures
      # Folders whose scripts a game sees alongside this one: its own (a
      # case-only twin, AscCalc.lic beside asccalc.lic) and any/, or for
      # any/ all three. gs/x and dr/x are two games and may coexist.
      folders = game == "any" ? %w[any gs dr] : [game, "any"]
      clash = tree.find do |t|
        t != c[:path] && folders.any? { |g| t.casecmp?("scripts/#{g}/#{name}") }
      end
      return [] unless clash

      why = clash.split("/")[1] == game ? "names differ only by case" : "a name is either in any/ (both games) or in gs/ and dr/, not both"
      [Finding.new(c[:path], :name, :block, "#{clash} already exists; #{why}")]
    end

    # What a sync may do with archive/: add a script there (one it moves out
    # of scripts/, unchanged, or one never published), never edit or delete
    # one; and a script leaves scripts/ only by that move.
    def sync_archive_findings(c, changed)
      path = c[:path]
      if path.start_with?("archive/")
        return [Finding.new(path, :archive, :block, "a server sync never deletes an archived script")] if c[:status] == "D"
        return [Finding.new(path, :archive, :block, "a server sync never changes an archived script")] if c[:base]
      elsif path.start_with?("scripts/") && c[:status] == "D"
        moved = changed.find { |x| x[:path] == path.sub(%r{\Ascripts/}, "archive/") }
        unless moved && moved[:base].nil? && moved[:head] == c[:base]
          return [Finding.new(path, :delete, :block, "a server sync removes a script only by moving it unchanged to archive/")]
        end
      end
      []
    end

    # A move to archive/ must keep the script's contents and its source must go.
    def archive_findings(changed)
      by_path = changed.to_h { |c| [c[:path], c] }
      changed.select { |c| c[:path].start_with?("archive/") && c[:head] }.flat_map do |c|
        game, name = c[:path].match(%r{\Aarchive/(gs|dr|any)/([^/]+)\z}).captures
        src = by_path["scripts/#{game}/#{name}"]
        if src.nil? || src[:status] != "D"
          [Finding.new(c[:path], :archive, :block, "archiving #{name} must delete scripts/#{game}/#{name} in the same change")]
        elsif src[:base] != c[:head]
          [Finding.new(c[:path], :archive, :block, "an archived script must be byte for byte the version that was in scripts/")]
        else
          []
        end
      end
    end
  end
end
