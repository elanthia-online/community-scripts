# frozen_string_literal: true

module Community
  # The non-ASCII check repository.lic (v2.73+) runs before an upload, so a
  # script this repository accepts is one the old client would have accepted.
  module Ascii
    Violation = Struct.new(:line, :col, :codepoint)

    module_function

    # @return [Array<Violation>]
    def violations(source)
      found = []
      source.b.each_line.with_index(1) do |line, line_no|
        decoded = line.dup.force_encoding(Encoding::UTF_8)
        if decoded.valid_encoding?
          decoded.each_char.with_index(1) { |ch, col| found << Violation.new(line_no, col, ch.ord) if ch.ord > 127 }
        else
          line.each_byte.with_index(1) { |b, col| found << Violation.new(line_no, col, b) if b > 127 }
        end
      end
      found
    end
  end
end
