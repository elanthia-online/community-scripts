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

  def test_moving_a_script_into_any_is_a_move
    old = "# no header\necho '\u2713'\n"
    f = run_checks({ path: "scripts/gs/Queen.lic", status: "D", head: nil, base: old },
                   { path: "scripts/dr/Queen.lic", status: "D", head: nil, base: old },
                   { path: "scripts/any/Queen.lic", status: "A", head: old, base: nil })
    assert_empty f, "an unchanged move (from gs/, dr/ or both) keeps the script as it was"

    f = run_checks({ path: "scripts/gs/queen.lic", status: "D", head: nil, base: old },
                   { path: "scripts/any/queen.lic", status: "A", head: old + "x = 1\n", base: nil })
    assert_includes blocking(f), :delete, "a changed copy is not a move"
    assert_includes blocking(f), :header, "and is judged as a new script"

    f = run_checks({ path: "scripts/gs/queen.lic", status: "D", head: nil, base: old },
                   { path: "scripts/dr/queen.lic", status: "D", head: nil, base: old + "y\n" },
                   { path: "scripts/any/queen.lic", status: "A", head: old, base: nil })
    assert_includes blocking(f), :delete, "every copy removed must be identical to the any/ one"

    f = run_checks({ path: "scripts/any/queen.lic", status: "D", head: nil, base: old },
                   { path: "scripts/gs/queen.lic", status: "A", head: old, base: nil })
    assert_includes blocking(f), :delete, "only moves into any/ are allowed this way"
  end

  def test_a_partial_move_into_any_is_blocked_by_the_twin_left_behind
    gs = "# gs drag\n"
    f = C.run([{ path: "scripts/gs/drag.lic", status: "D", head: nil, base: gs },
               { path: "scripts/any/drag.lic", status: "A", head: gs, base: nil }],
              tree: %w[scripts/any/drag.lic scripts/dr/drag.lic])
    assert_equal [:name], blocking(f), "the dr/ twin is a different script and stays"
    f = C.run([{ path: "scripts/gs/drag.lic", status: "D", head: nil, base: gs },
               { path: "scripts/dr/drag.lic", status: "D", head: nil, base: gs },
               { path: "scripts/any/drag.lic", status: "A", head: gs, base: nil }],
              tree: %w[scripts/any/drag.lic])
    assert_empty f, "moving both identical copies is fine"
  end

  def test_a_case_only_twin_in_the_same_folder_is_blocked
    f = C.run([{ path: "scripts/gs/asccalc.lic", status: "A", head: GOOD, base: nil }],
              tree: %w[scripts/gs/AscCalc.lic scripts/gs/asccalc.lic])
    assert_equal [:name], blocking(f)
    assert_match(%r{scripts/gs/AscCalc\.lic already exists; names differ only by case}, f.first.message)
    f = C.run_sync([{ path: "scripts/gs/asccalc.lic", status: "A", head: "x", base: nil }], base_owners: {},
                   tree: %w[scripts/gs/AscCalc.lic scripts/gs/asccalc.lic])
    assert_equal [:name], blocking(f), "a sync too"
    f = C.run([{ path: "scripts/gs/AscCalc.lic", status: "D", head: nil, base: GOOD },
               { path: "scripts/gs/asccalc.lic", status: "A", head: GOOD, base: nil }],
              tree: %w[scripts/gs/asccalc.lic])
    assert_equal [:delete], blocking(f), "a case-only rename is judged on the tree it leaves: no name clash"
    f = C.run([{ path: "scripts/any/x.lic", status: "A", head: GOOD.sub("game: gs", "game: any"), base: nil }],
              tree: %w[scripts/any/x.lic])
    assert_empty f, "a script never clashes with itself"
  end

  def test_a_sync_may_not_add_a_name_that_clashes_across_folders
    f = C.run_sync([{ path: "scripts/dr/queen.lic", status: "A", head: "x", base: nil }], base_owners: {},
                   tree: %w[scripts/any/queen.lic scripts/dr/queen.lic])
    assert_equal [:name], blocking(f)
    f = C.run_sync([{ path: "scripts/dr/queen.lic", status: "M", head: "x", base: "y" }], base_owners: {},
                   tree: %w[scripts/any/queen.lic scripts/dr/queen.lic])
    assert_empty f, "only additions are checked"
  end

  def test_a_name_is_in_any_or_in_a_game_folder_not_both
    any = GOOD.sub("game: gs", "game: any")
    f = C.run([{ path: "scripts/any/thing.lic", status: "A", head: any, base: nil }],
              tree: %w[scripts/gs/Thing.lic scripts/any/thing.lic])
    assert_equal [:name], blocking(f)
    f = C.run([{ path: "scripts/dr/thing.lic", status: "A", head: GOOD, base: nil }],
              tree: %w[scripts/any/thing.lic scripts/dr/thing.lic])
    assert_equal [:name], blocking(f)
    f = C.run([{ path: "scripts/dr/thing.lic", status: "A", head: GOOD, base: nil }],
              tree: %w[scripts/gs/thing.lic scripts/dr/thing.lic])
    assert_empty f, "gs/ and dr/ may share a name"
    f = C.run([{ path: "scripts/any/thing.lic", status: "A", head: any, base: nil }], tree: %w[scripts/any/thing.lic])
    assert_empty f
  end

  def test_sync_allows_any
    f = C.run_sync([{ path: "scripts/any/free.lic", status: "M", head: "x", base: "y" }], base_owners: {})
    assert_empty f
  end

  def test_sync_skips_content_rules_for_unclaimed_scripts
    old = "# no header\necho '\u2713'\n"
    owners = { "scripts" => { "gs/mine.lic" => { "owners" => ["alice"] }, "gs/free.lic" => { "owners" => [] } } }
    f = C.run_sync([{ path: "scripts/gs/free.lic", status: "M", head: old, base: "x" },
                    { path: "archive/gs/new.lic", status: "A", head: old, base: nil },
                    { path: "scripts/gs/Gone.lic", status: "D", head: nil, base: old },
                    { path: "archive/gs/Gone.lic", status: "A", head: old, base: nil }], base_owners: owners)
    assert_empty f
  end

  # A sync adds to archive/ (a script it moves there unchanged, or one never
  # published) but never edits or deletes an archived script, and removes a
  # script from scripts/ only by that move
  def test_a_sync_only_moves_scripts_into_archive
    old = "# x\n"
    bad = [
      [{ path: "scripts/gs/a.lic", status: "D", head: nil, base: old }],
      [{ path: "scripts/gs/a.lic", status: "D", head: nil, base: old }, { path: "archive/gs/a.lic", status: "A", head: "# changed\n", base: nil }],
      [{ path: "archive/gs/a.lic", status: "D", head: nil, base: old }],
      [{ path: "archive/gs/a.lic", status: "M", head: "# new\n", base: old }]
    ]
    bad.each { |change| refute_empty blocking(C.run_sync(change, base_owners: {})), change.inspect }
  end

  # An archived script is removed only by the team, on request: an owner's
  # PR deleting one is flagged for review rather than auto-merged
  def test_deleting_an_archived_script_is_flagged_for_review
    f = run_checks({ path: "archive/gs/cartographer.lic", status: "D", head: nil, base: "x" })
    assert_equal [:archive_delete], flags(f)
    assert_empty blocking(f)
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

  # Shapes that parse as YAML but that a downstream reader (automerge,
  # CODEOWNERS, the manifest, the mirror's sync) would trip on
  def test_owners_yaml_entries_are_checked_and_the_message_names_the_entry
    base = "scripts:\n  gs/foo.lic:\n    owners: []\n"
    bad = {
      "scripts:\n  gs/foo.lic:\n    owners: alice\n" => /\(gs\/foo\.lic\): owners must be \[a, b\]/,
      "scripts:\n  gs/foo.lic:\n    owners: [alice]\n  claimed: 2026-11-02\n" => /line 4 \(gs\/foo\.lic\): unexpected line "claimed: 2026-11-02"/,
      "scripts:\n  gs/foo.lic:\n    owner: [alice]\n" => /\(gs\/foo\.lic\): unknown field "owner"/,
      "scripts:\n  gs/foo.lic:\n    owners: [\"not a login\"]\n" => /owners must be a list of GitHub logins/,
      "scripts:\n  gs/foo.lic:\n    owners: [alice]\n    claimed: soon\n" => /claimed must be a date/,
      "scripts:\n  gs/foo.lic: alice\n" => /line 2: unexpected line "gs\/foo\.lic: alice"/,
      "scripts:\n  foo.lic:\n    owners: []\n" => /"foo\.lic" is not a game\/name\.lic key/,
      "scripts:\n  both/foo.lic:\n    owners: []\n" => /"both\/foo\.lic" is not a game\/name\.lic key/,
      "script:\n  gs/foo.lic:\n    owners: []\n" => /unknown top-level key "script"/,
      "imported_from: {}\n" => /scripts: section is missing/
    }
    bad.each do |text, message|
      f = run_checks({ path: "owners.yaml", status: "M", head: text, base: base })
      assert_equal [:owners], blocking(f), text
      assert_match message, f.first.message, text
    end
    ok = "scripts:\n  gs/foo.lic:\n    owners:\n    - alice\n    - bob-2\n    claimed: 2026-11-02\n    legacy_author: x\n    header_author: y\n  dr/bar.lic:\n    owners: []\n  any/baz.lic:\n    owners: []\n"
    assert_empty run_checks({ path: "owners.yaml", status: "M", head: ok, base: base })
  end

  # Shared with automerge.test.cjs: automerge's reader must agree with
  # validation on every layout validation accepts
  def test_owners_yaml_layouts_validation_accepts_are_the_ones_automerge_reads
    require "json"
    JSON.parse(File.read(File.join(__dir__, "fixtures", "owners-forms.json")))["forms"].each do |form|
      if form["valid"]
        entry = Community::Owners.parse(form["text"])["scripts"]["gs/foo.lic"]
        assert_equal form["owned"], Array(entry["owners"]).any?, form["name"]
      else
        assert_raises(Community::Owners::Invalid, form["name"]) { Community::Owners.parse(form["text"]) }
      end
    end
  end

  def test_owners_yaml_cannot_be_deleted_or_emptied
    base = "scripts:\n  gs/foo.lic:\n    owners: [alice]\n"
    assert_equal [:owners], blocking(run_checks({ path: "owners.yaml", status: "D", head: nil, base: base }))
    assert_equal [:owners], blocking(run_checks({ path: "owners.yaml", status: "M", head: "", base: base }))
    assert_equal [:owners], blocking(run_checks({ path: "owners.yaml", status: "M", head: "scripts: {}\n", base: base })), "every entry removed"
    assert_empty run_checks({ path: "owners.yaml", status: "M", head: "scripts: {}\n", base: "scripts: {}\n" })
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
