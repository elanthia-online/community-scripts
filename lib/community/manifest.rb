# frozen_string_literal: true

require "digest/sha1"
require "digest/sha2"
require "erb"
require "fileutils"
require "json"
require "open3"
require_relative "header"

module Community
  # Builds what publish.yml deploys to GitHub Pages:
  #
  #   <out>/<game>/manifest.json, <out>/<game>/headers/   a jinx repository per
  #       game, the shape jinxp v0.4.0 and scripts/lib/jinx_manifest.rb produce,
  #       so `;jinx repo add community-gs <pages url>/gs` works unchanged
  #       ("md5" is a base64 SHA1, "file" is "/assets/<name>", served by a
  #       symlink to scripts/<game>). Both games' repositories also list
  #       scripts/any/, as "/any-assets/<name>" (a symlink to scripts/any)
  #   <out>/index.json   one entry per script for ;depot and the registry:
  #       name, game, path, version, author, tags, description, size, sha256,
  #       git blob SHA, last commit time, owners
  module Manifest
    module_function

    def build(root:, out:, owners: {}, now: Time.now.to_i, tree_commit: head_commit(root))
      index = []
      found = %w[gs dr any].to_h do |game|
        dir = File.join(root, "scripts", game)
        names = File.directory?(dir) ? Dir.children(dir).sort.select { |n| n.end_with?(".lic") && File.file?(File.join(dir, n)) } : []
        [game, names.map do |name|
          path = File.join(dir, name)
          source = File.binread(path)
          meta = Header.parse(source)
          commit = last_commit(path) || now
          index << {
            "name" => name.delete_suffix(".lic"), "file" => name, "game" => game, "path" => "scripts/#{game}/#{name}",
            "version" => meta.version, "author" => meta.author, "tags" => meta.tags || [],
            "description" => description(meta.block), "size" => source.bytesize,
            "sha256" => Digest::SHA256.hexdigest(source), "blob" => blob_sha(source),
            "last_commit" => commit, "owners" => owners.dig("scripts", "#{game}/#{name}", "owners") || []
          }.compact
          { name: name, source: source, meta: meta, commit: commit, game: game }
        end]
      end
      # One jinx repository per game. any/ scripts are in both, served from
      # dist/<game>/any-assets (a symlink to scripts/any, like assets is to
      # scripts/<game>); jinx fetches <repo url> + "file".
      %w[gs dr].each do |game|
        next unless File.directory?(File.join(root, "scripts", game)) || found["any"].any?

        # One name per game: validate refuses a name in any/ and gs/ or dr/,
        # but a site must never list two scripts under one name (they would
        # also share one header file), so stop the build instead
        dupes = (found[game] + found["any"]).group_by { |s| s[:name].downcase }.select { |_, v| v.size > 1 }
        unless dupes.empty?
          paths = dupes.values.flatten.map { |d| "scripts/#{d[:game]}/#{d[:name]}" }.sort
          raise "#{game}: more than one script of one name: #{paths.join(', ')}"
        end

        headers_dir = File.join(out, game, "headers")
        FileUtils.mkdir_p(headers_dir)
        assets = (found[game] + found["any"]).map do |s|
          name, meta = s[:name], s[:meta]
          write_header(headers_dir, name, meta.block) if meta.block
          folder = s[:game] == "any" ? "any-assets" : "assets"
          asset = { "file" => "/#{folder}/#{ERB::Util.url_encode(name)}", "type" => "script",
                    "md5" => Digest::SHA1.base64digest(s[:source]), "last_commit" => s[:commit] }
          asset["header"] = "/headers/#{name.delete_suffix('.lic')}.header" if meta.block
          asset["tags"] = meta.tags || []
          asset["version"] = meta.version if meta.version
          asset["author"] = meta.author if meta.author
          asset
        end
        File.write(File.join(out, game, "manifest.json"), JSON.generate("available" => assets, "last_updated" => now))
      end
      # "commit" is the tree this index describes, so the registry builds its
      # raw URLs at the commit whose bytes match each entry's sha256.
      File.write(File.join(out, "index.json"),
                 JSON.generate({ "source" => "community", "generated" => now, "commit" => tree_commit, "scripts" => index }.compact))
      index
    end

    def write_header(dir, name, block)
      File.binwrite(File.join(dir, "#{name.delete_suffix('.lic')}.header"), block)
    end

    # The first prose paragraph of the header block, without "key: value" lines.
    def description(block)
      return nil if block.nil?

      text = block.dup.force_encoding("UTF-8").scrub
      lines = text.lines.map(&:strip).reject { |l| l.empty? || l =~ /\A#?\s*[a-z_ ]+\s*:/i }
      lines.first(3).join(" ")[0, 300] unless lines.empty?
    end

    def head_commit(root)
      out, status = Open3.capture2("git", "rev-parse", "HEAD", chdir: root, err: File::NULL)
      status.success? ? out.strip : nil
    rescue SystemCallError
      nil
    end

    def blob_sha(source)
      Digest::SHA1.hexdigest("blob #{source.bytesize}\0#{source}")
    end

    def last_commit(path)
      out, status = Open3.capture2("git", "log", "-1", "--date=unix", "--format=%ad", "--", File.basename(path),
                                   chdir: File.dirname(path), err: File::NULL)
      status.success? && !out.strip.empty? ? Integer(out.strip) : nil
    rescue SystemCallError
      nil
    end
  end
end
