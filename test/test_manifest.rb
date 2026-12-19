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

  def test_any_scripts_are_in_the_index_once_and_in_both_jinx_repositories
    Dir.mktmpdir do |root|
      %w[gs any].each { |g| FileUtils.mkdir_p(File.join(root, "scripts", g)) }
      File.write(File.join(root, "scripts", "gs", "hello.lic"), "=begin\n  author: A\n  game: gs\n  version: 1.0.0\n=end\n")
      File.write(File.join(root, "scripts", "any", "queen.lic"), "=begin\n  author: B\n  game: any\n  version: 2\n=end\n")
      out = File.join(root, "dist")
      Community::Manifest.build(root: root, out: out, now: 5, tree_commit: "c" * 40)
      index = JSON.parse(File.read(File.join(out, "index.json")))
      queen = index["scripts"].select { |s| s["name"] == "queen" }
      assert_equal [["any", "scripts/any/queen.lic"]], queen.map { |s| [s["game"], s["path"]] }
      gs = JSON.parse(File.read(File.join(out, "gs", "manifest.json")))["available"]
      dr = JSON.parse(File.read(File.join(out, "dr", "manifest.json")))["available"]
      assert_equal ["/assets/hello.lic", "/any-assets/queen.lic"], gs.map { |a| a["file"] }
      assert_equal ["/any-assets/queen.lic"], dr.map { |a| a["file"] }, "dr gets the any/ scripts even with no dr/ folder"
      assert File.exist?(File.join(out, "dr", "headers", "queen.header"))
    end
  end

  def test_a_name_in_any_and_a_game_folder_stops_the_build
    Dir.mktmpdir do |root|
      %w[dr any].each { |g| FileUtils.mkdir_p(File.join(root, "scripts", g)) }
      File.write(File.join(root, "scripts", "dr", "drag.lic"), "# a\n")
      File.write(File.join(root, "scripts", "any", "Drag.lic"), "# b\n")
      e = assert_raises(RuntimeError) { Community::Manifest.build(root: root, out: File.join(root, "dist"), now: 5, tree_commit: "c" * 40) }
      assert_match(%r{dr: more than one script of one name: scripts/any/Drag\.lic, scripts/dr/drag\.lic}, e.message)
    end
  end

  def test_a_case_only_twin_in_one_folder_stops_the_build_naming_both
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, "scripts", "gs"))
      # a case-sensitive checkout can hold both
      File.write(File.join(root, "scripts", "gs", "AscCalc.lic"), "# a\n")
      File.write(File.join(root, "scripts", "gs", "asccalc.lic"), "# b\n") unless File.exist?(File.join(root, "scripts", "gs", "asccalc.lic"))
      skip "case-insensitive filesystem" if Dir.children(File.join(root, "scripts", "gs")).size < 2
      e = assert_raises(RuntimeError) { Community::Manifest.build(root: root, out: File.join(root, "dist"), now: 5, tree_commit: "c" * 40) }
      assert_match(%r{gs: more than one script of one name: scripts/gs/AscCalc\.lic, scripts/gs/asccalc\.lic}, e.message)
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
