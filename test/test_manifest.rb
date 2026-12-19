# frozen_string_literal: true

require "minitest/autorun"
require "json"
require "tmpdir"
require_relative "../lib/community/manifest"

class TestManifest < Minitest::Test
  def test_index_records_the_tree_commit_not_a_script_time
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, "scripts", "gs"))
      File.write(File.join(root, "scripts", "gs", "hello.lic"), "=begin\n  Hi.\n  author: A\n  game: gs\n  tags: t\n  version: 1.0.0\n=end\n")
      out = File.join(root, "dist")
      Community::Manifest.build(root: root, out: out, now: 5, tree_commit: "c" * 40)
      index = JSON.parse(File.read(File.join(out, "index.json")))
      assert_equal "c" * 40, index["commit"]
      assert_equal "scripts/gs/hello.lic", index["scripts"].first["path"]
      assert_equal 5, index["scripts"].first["last_commit"]
      assert File.exist?(File.join(out, "gs", "manifest.json"))
    end
  end

  # An old upload with a single-byte (Latin-1) author line reaches the build
  # through a server sync; the catalog must still build, the script unchanged
  def test_a_latin1_author_does_not_stop_the_build
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, "scripts", "gs"))
      legacy = "=begin\n author: Caf\xE9\n version: 1\n=end\necho 1\n".b
      File.binwrite(File.join(root, "scripts", "gs", "old.lic"), legacy)
      File.write(File.join(root, "scripts", "gs", "hello.lic"), "=begin\n  author: A\n  game: gs\n  version: 1.0.0\n=end\n")
      out = File.join(root, "dist")
      Community::Manifest.build(root: root, out: out, now: 5, tree_commit: "c" * 40)
      index = JSON.parse(File.read(File.join(out, "index.json")))
      old = index["scripts"].find { |s| s["path"] == "scripts/gs/old.lic" }
      assert_equal "Caf\uFFFD", old["author"]
      assert_equal 2, index["scripts"].size
      assert File.exist?(File.join(out, "gs", "manifest.json"))
      assert_equal legacy, File.binread(File.join(root, "scripts", "gs", "old.lic"))
    end
  end
end
