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

  # A git repository to build from, committing one change at a time at
  # increasing times: commit.("scripts/dr/x.lic" => "text") or => nil to delete
  def with_repo
    Dir.mktmpdir do |root|
      git = ->(*args, env: {}) { system(env, "git", "-C", root, *args, out: File::NULL, err: File::NULL) or raise "git #{args.first} failed" }
      git.("init", "-q")
      t = 1_800_000_000
      commit = lambda do |files|
        files.each do |path, text|
          full = File.join(root, path)
          if text.nil?
            git.("rm", "-q", path)
          else
            FileUtils.mkdir_p(File.dirname(full))
            File.write(full, text)
            git.("add", path)
          end
        end
        t += 100
        date = "@#{t} +0000"
        git.("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "c", env: { "GIT_AUTHOR_DATE" => date, "GIT_COMMITTER_DATE" => date })
      end
      yield root, commit
    end
  end

  def build_in(root)
    held = []
    Community::Manifest.build(root: root, out: File.join(root, "dist"), now: 5, tree_commit: "c" * 40, held: held)
    listed = %w[gs dr].to_h do |g|
      f = File.join(root, "dist", g, "manifest.json")
      [g, File.exist?(f) ? JSON.parse(File.read(f))["available"].map { |a| a["file"] } : []]
    end
    [held, listed, JSON.parse(File.read(File.join(root, "dist", "index.json")))["scripts"].map { |e| e["path"] }]
  end

  # Two PRs that each passed validate can merge into a clash. The one added
  # first stays; the newcomer is left out everywhere and reported.
  def test_a_name_clash_keeps_the_script_added_first_and_reports_the_other
    with_repo do |root, commit|
      commit.("scripts/dr/zz.lic" => "# dr 1.0\n", "scripts/any/queen.lic" => "# q\n")
      commit.("scripts/any/zz.lic" => "# any\n")
      held, listed, index = build_in(root)
      assert_equal [{ path: "scripts/any/zz.lic", kept: "scripts/dr/zz.lic", game: "dr" }], held
      assert_equal %w[scripts/any/queen.lic scripts/dr/zz.lic], index.sort
      assert_includes listed["dr"], "/assets/zz.lic"
      %w[gs dr].each { |g| assert_includes listed[g], "/any-assets/queen.lic", "#{g}: everything else ships" }
      refute(listed.values.flatten.any? { |f| f.include?("any-assets/zz") })

      # the kept script's owner ships an update: it must stay the one listed
      commit.("scripts/dr/zz.lic" => "# dr 1.1\n")
      held, listed, = build_in(root)
      assert_equal [{ path: "scripts/any/zz.lic", kept: "scripts/dr/zz.lic", game: "dr" }], held
      assert_includes listed["dr"], "/assets/zz.lic"
      assert_equal "# dr 1.1\n", File.read(File.join(root, "scripts/dr/zz.lic"))
    end
  end

  # gs/yy newest, any/yy in between, dr/yy oldest: any/yy goes (dr/yy is
  # older), and gs/yy, then alone in GS, stays listed
  def test_two_clashes_on_one_name_leave_each_game_its_script
    with_repo do |root, commit|
      commit.("scripts/dr/yy.lic" => "# dr\n")
      commit.("scripts/any/yy.lic" => "# any\n")
      commit.("scripts/gs/yy.lic" => "# gs\n")
      held, listed, index = build_in(root)
      assert_equal [{ path: "scripts/any/yy.lic", kept: "scripts/dr/yy.lic", game: "dr" }], held
      assert_equal %w[scripts/dr/yy.lic scripts/gs/yy.lic], index.sort
      assert_equal ["/assets/yy.lic"], listed["gs"]
      assert_equal ["/assets/yy.lic"], listed["dr"]
    end
  end

  def test_an_older_any_script_keeps_both_games
    with_repo do |root, commit|
      commit.("scripts/any/ww.lic" => "# any\n")
      commit.("scripts/gs/ww.lic" => "# gs\n", "scripts/dr/ww.lic" => "# dr\n")
      held, listed, = build_in(root)
      assert_equal [["scripts/dr/ww.lic", "dr"], ["scripts/gs/ww.lic", "gs"]], held.map { |h| [h[:path], h[:game]] }.sort
      %w[gs dr].each { |g| assert_equal ["/any-assets/ww.lic"], listed[g] }
    end
  end

  def test_a_case_only_twin_in_one_folder_keeps_the_one_added_first
    with_repo do |root, commit|
      commit.("scripts/gs/AscCalc.lic" => "# a\n")
      commit.("scripts/gs/asccalc.lic" => "# b\n")
      skip "case-insensitive filesystem" if Dir.children(File.join(root, "scripts", "gs")).size < 2
      commit.("scripts/gs/AscCalc.lic" => "# a, updated\n")
      held, = build_in(root)
      assert_equal [{ path: "scripts/gs/asccalc.lic", kept: "scripts/gs/AscCalc.lic", game: "gs" }], held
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
