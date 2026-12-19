# frozen_string_literal: true

require "minitest/autorun"
require_relative "../lib/community/header"

class TestHeader < Minitest::Test
  H = Community::Header

  def test_begin_block_fields
    src = "#QUIET\n=begin\n  Archery by Nisugi\n  author: Nisugi\n    tags: combat, archery\n   version: 1.0.1\n=end\nputs 1\n"
    m = H.parse(src)
    assert_equal "Nisugi", m.author
    assert_equal %w[combat archery], m.tags
    assert_equal "1.0.1", m.version
    assert_includes m.block, "Archery by Nisugi"
    assert m.present?
  end

  def test_hash_comment_fields
    m = H.parse("# GlavesAI\n# author: Glaves\n# version: 1.01\n# tags: ai, script\n# game: GemStone IV\nx = 1\n")
    assert_equal "Glaves", m.author
    assert_equal "1.01", m.version
    assert_equal "gs", m.game
    assert_nil m.block
    assert m.present?
  end

  def test_fields_after_code_are_not_a_header
    m = H.parse("x = 1\n# author: Nobody\n# version: 9\n")
    assert_nil m.author
    refute m.present?
  end

  def test_game_normalization
    assert_equal "gs", H.normalize_game("gemstone")
    assert_equal "gs", H.normalize_game("GS(GemStone IV)")
    assert_equal "dr", H.normalize_game("DragonRealms")
    assert_equal "any", H.normalize_game("any")
    assert_nil H.normalize_game("current_game,")
  end

  def test_version_of
    assert_equal Gem::Version.new("1.2.0"), H.version_of("v1.2.0")
    assert_equal Gem::Version.new("1.0.1a"), H.version_of("1.0.1a")
    assert_nil H.version_of("defunct")
    assert_nil H.version_of("0.1(beta)")
    assert_nil H.version_of(nil)
  end

  def test_invalid_utf8_does_not_raise
    m = H.parse("=begin\n author: Caf\xE9\n version: 1\n=end\n".b)
    assert_equal "1", m.version
    assert_predicate m.author, :valid_encoding?
    assert_equal "Caf\uFFFD", m.author
    assert_equal "Caf\u00E9", H.parse("=begin\n author: Caf\u00E9\n=end\n").author
  end
end
