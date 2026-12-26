# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"

# bin/sync-community, run as sync.yml runs it, on a small mirror and checkout.
class TestSyncCommunity < Minitest::Test
  BIN = File.expand_path("../bin/sync-community", __dir__)
  BEFORE = 1_700_000_000 # uploaded before the 2026-12-19 cutoff
  AFTER = 1_800_000_000

  def setup
    @tmp = Dir.mktmpdir
    @mirror = File.join(@tmp, "mirror")
    @cs = File.join(@tmp, "cs")
    write(@mirror, "config/skip_list", "# comment\nskipped.lic\n")
    write(@cs, "owners.yaml", "scripts:\n  gs/claimed.lic:\n    owners: [someone]\n    claimed: 2026-12-18\n")
    FileUtils.mkdir_p(File.join(@cs, "scripts/any"))
    list
  end

  def teardown = FileUtils.remove_entry(@tmp)

  def write(root, path, text)
    full = File.join(root, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.write(full, text)
  end

  def list(*rows) = write(@mirror, "server/list.tsv", ["file\tgame\tsize\tupdated", *rows.map { |r| r.join("\t") }].join("\n") + "\n")
  def read(path) = File.read(File.join(@cs, path))
  def exist?(path) = File.exist?(File.join(@cs, path))
  def sync(*args) = Open3.capture2e(RbConfig.ruby, BIN, @mirror, @cs, *args)

  def test_updates_adds_and_archives
    list(["old.lic", "gs", 1, BEFORE], ["new.lic", "dr", 1, AFTER], ["never.lic", "gs", 1, BEFORE])
    write(@mirror, "scripts/gs/old.lic", "v2\n")
    write(@mirror, "scripts/dr/new.lic", "new\n")
    write(@mirror, "scripts/gs/never.lic", "never\n")
    write(@cs, "scripts/gs/old.lic", "v1\n")
    out, status = sync
    assert status.success?, out
    assert_equal "v2\n", read("scripts/gs/old.lic")
    assert_equal "new\n", read("scripts/dr/new.lic")
    assert_equal "never\n", read("archive/gs/never.lic")
  end

  def test_leaves_claimed_curated_and_skipped_scripts_alone
    names = %w[claimed.lic curated.lic skipped.lic]
    list(*names.map { |n| [n, "gs", 1, AFTER] })
    names.each { |n| write(@mirror, "scripts/gs/#{n}", "server\n") }
    write(@cs, "scripts/gs/claimed.lic", "mine\n")
    write(@tmp, "curated.txt", "gs/curated.lic\n")
    out, status = sync("--curated", File.join(@tmp, "curated.txt"))
    assert status.success?, out
    assert_equal "mine\n", read("scripts/gs/claimed.lic")
    refute exist?("scripts/gs/curated.lic")
    refute exist?("scripts/gs/skipped.lic")
  end

  def test_archives_an_imported_script_the_server_dropped
    write(@cs, "scripts/gs/gone.lic", "x\n")
    write(@cs, "scripts/gs/local.lic", "x\n")
    write(@tmp, "imported.txt", "gs/gone.lic\n")
    out, status = sync("--imported", File.join(@tmp, "imported.txt"))
    assert status.success?, out
    assert exist?("archive/gs/gone.lic")
    assert exist?("scripts/gs/local.lic")
  end

  # Anyone who can push to the mirror could try these to publish a file from
  # the runner.
  def test_refuses_a_symlinked_script
    write(@tmp, "secret", "s3cret\n")
    list(["leak.lic", "gs", 1, AFTER])
    FileUtils.mkdir_p(File.join(@mirror, "scripts/gs"))
    File.symlink(File.join(@tmp, "secret"), File.join(@mirror, "scripts/gs/leak.lic"))
    out, status = sync
    refute status.success?
    assert_includes out, "symlink"
    refute exist?("scripts/gs/leak.lic")
  end

  def test_refuses_a_symlinked_folder
    write(@tmp, "elsewhere/leak.lic", "s3cret\n")
    list(["leak.lic", "gs", 1, AFTER])
    FileUtils.mkdir_p(File.join(@mirror, "scripts"))
    File.symlink(File.join(@tmp, "elsewhere"), File.join(@mirror, "scripts/gs"))
    _, status = sync
    refute status.success?
    refute exist?("scripts/gs/leak.lic")
  end

  def test_refuses_a_name_with_a_path
    write(@tmp, "leak.lic", "s3cret\n")
    list(["../../../leak.lic", "gs", 1, AFTER])
    FileUtils.mkdir_p(File.join(@mirror, "scripts/gs"))
    out, status = sync
    refute status.success?
    assert_includes out, "path"
  end
end
