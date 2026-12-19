# frozen_string_literal: true

require "minitest/autorun"
require_relative "../lib/community/checks"

class TestChecks < Minitest::Test
  C = Community::Checks
  GOOD = "=begin\n  Does a thing.\n  author: Someone\n  game: gs\n  tags: utility\n  version: 1.0.0\n=end\necho 'hi'\n"

  def run_checks(*changes) = C.run(changes)
  def blocking(f) = f.select(&:blocking?).map(&:kind)
  def flags(f) = f.reject(&:blocking?).map(&:kind)

  def test_new_script_passes_with_full_header
    f = run_checks({ path: "scripts/gs/thing.lic", status: "A", head: GOOD, base: nil })
    assert_empty f
  end

  def test_new_script_needs_header_and_lowercase_name
    f = run_checks({ path: "scripts/gs/Thing.lic", status: "A", head: "echo 1\n", base: nil })
    assert_includes blocking(f), :name
    assert_includes blocking(f), :header
  end

  def test_new_script_game_required
    f = run_checks({ path: "scripts/gs/thing.lic", status: "A", head: GOOD.sub("  game: gs\n", ""), base: nil })
    assert_equal [:header], blocking(f)
  end

  def test_update_must_bump_version
    same = GOOD.sub("hi", "hello")
    f = run_checks({ path: "scripts/gs/thing.lic", status: "M", head: same, base: GOOD })
    assert_equal [:version], blocking(f)
    f = run_checks({ path: "scripts/gs/thing.lic", status: "M", head: same.sub("1.0.0", "1.0.1"), base: GOOD })
    assert_empty f
  end

  def test_update_to_headerless_import_must_add_version_and_author
    base = "echo 'old'\n"
    f = run_checks({ path: "scripts/gs/old.lic", status: "M", head: "echo 'new'\n", base: base })
    assert_equal %i[version header], blocking(f)
    f = run_checks({ path: "scripts/gs/old.lic", status: "M", head: "# author: Me\n# version: 0.1\necho 'new'\n", base: base })
    assert_empty f
  end

  def test_update_keeps_mixed_case_name
    f = run_checks({ path: "scripts/gs/Old.lic", status: "M", head: "# author: Me\n# version: 0.2\necho 1\n", base: "# author: Me\n# version: 0.1\necho 1\n" })
    assert_empty f
  end

  def test_non_ascii_and_syntax_block
    f = run_checks({ path: "scripts/gs/thing.lic", status: "A", head: GOOD + "x = \xC3\xA9\n", base: nil })
    assert_includes blocking(f), :ascii
    f = run_checks({ path: "scripts/gs/thing.lic", status: "A", head: GOOD + "def (\n", base: nil })
    assert_includes blocking(f), :syntax
  end

  def test_risky_code_flags_only_when_added
    base = GOOD + "system('ls')\n"
    f = run_checks({ path: "scripts/gs/thing.lic", status: "M", head: base.sub("1.0.0", "1.0.1"), base: base })
    assert_empty f, "pre-existing system call must not flag"
    f = run_checks({ path: "scripts/gs/thing.lic", status: "M", head: base.sub("1.0.0", "1.0.1") + "eval(x)\nrequire 'nokogiri'\n", base: base })
    assert_empty blocking(f)
    assert_equal [:risky, :risky], flags(f)
  end

  def test_rewrite_flag
    base = GOOD + (1..30).map { |i| "line #{i}\n" }.join
    head = GOOD.sub("1.0.0", "2.0.0") + (1..30).map { |i| "other #{i}\n" }.join
    f = run_checks({ path: "scripts/gs/thing.lic", status: "M", head: head, base: base })
    assert_includes flags(f), :rewrite
  end

  def test_delete_blocked_archive_allowed
    f = run_checks({ path: "scripts/gs/thing.lic", status: "D", head: nil, base: GOOD })
    assert_equal [:delete], blocking(f)
    f = run_checks({ path: "scripts/gs/thing.lic", status: "D", head: nil, base: GOOD },
                   { path: "archive/gs/thing.lic", status: "A", head: GOOD, base: nil })
    assert_empty f, "a delete paired with an identical archive copy is a valid archive move"
  end

  def test_archiving_an_imported_script_skips_new_script_rules
    # Imported scripts often lack a header, use mixed case or non-ASCII; the
    # archive copy must not be judged as a new script.
    old = "# no header\necho '\u2713 done'\n"
    f = run_checks({ path: "scripts/gs/OldThing.lic", status: "D", head: nil, base: old },
                   { path: "archive/gs/OldThing.lic", status: "A", head: old, base: nil })
    assert_empty f
  end

  def test_sync_skips_content_rules_for_unclaimed_scripts
    old = "# no header\necho '\u2713'\n"
    owners = { "scripts" => { "gs/mine.lic" => { "owners" => ["alice"] }, "gs/free.lic" => { "owners" => [] } } }
    f = C.run_sync([{ path: "scripts/gs/free.lic", status: "M", head: old, base: "x" },
                    { path: "archive/gs/new.lic", status: "A", head: old, base: nil },
                    { path: "scripts/gs/Gone.lic", status: "D", head: nil, base: old }], base_owners: owners)
    assert_empty f
  end

  def test_sync_blocks_claimed_scripts_and_other_paths
    owners = { "scripts" => { "gs/mine.lic" => { "owners" => ["alice"] } } }
    f = C.run_sync([{ path: "scripts/gs/mine.lic", status: "M", head: "x", base: "y" },
                    { path: "owners.yaml", status: "M", head: "x", base: "y" },
                    { path: "data/gs/mine/notes.txt", status: "A", head: "x", base: nil }], base_owners: owners)
    assert_equal %i[claimed path claimed], f.map(&:kind)
  end

  def test_owners_yaml_accepts_a_claim_dated_like_its_example
    text = "scripts:\n  gs/foo.lic:\n    owners: [alice]\n    claimed: 2026-11-02\n  gs/bar.lic:\n    owners: []\n"
    owners = Community::Owners.parse(text)
    f = C.run_sync([{ path: "scripts/gs/foo.lic", status: "M", head: "x", base: "y" },
                    { path: "scripts/gs/bar.lic", status: "M", head: "x", base: "y" }], base_owners: owners)
    assert_equal [[:claimed, "scripts/gs/foo.lic"]], f.map { |x| [x.kind, x.file] }
    assert_empty run_checks({ path: "owners.yaml", status: "M", head: text, base: "scripts: {}\n" })
  end

  def test_an_unreadable_owners_yaml_is_blocked_before_it_reaches_main
    f = run_checks({ path: "owners.yaml", status: "M", head: "scripts:\n  gs/foo.lic: [\n", base: "scripts: {}\n" })
    assert_equal [:owners], blocking(f)
    f = run_checks({ path: "owners.yaml", status: "M", head: "scripts:\n  - not a mapping\n", base: "scripts: {}\n" })
    assert_equal [:owners], blocking(f)
  end

  def test_archive_requires_exact_copy
    f = run_checks({ path: "archive/gs/thing.lic", status: "A", head: GOOD, base: nil })
    assert_includes blocking(f), :archive
  end

  def test_disallowed_path
    f = run_checks({ path: "scripts/thing.lic", status: "A", head: GOOD, base: nil })
    assert_equal [:path], blocking(f)
    f = run_checks({ path: "data/gs/thing/notes.txt", status: "A", head: "x", base: nil })
    assert_empty f
  end

  def test_repository_docs_are_allowed_paths
    assert C.allowed_path?("docs/import-report.md")
    refute C.allowed_path?("notes/foo.md")
  end
end
