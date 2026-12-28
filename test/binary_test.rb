# frozen_string_literal: true

require_relative "test_helper"

class BinaryTest < Minitest::Test
  MAGIC = 0x07230203
  LIMIT = 0x3fffff

  def binary(*words, version: 0x10000, bound: 10, magic: MAGIC, format: "V*")
    [magic, version, 0, bound, 0, *words].pack(format)
  end

  def text(source)
    Electra.disassemble(Electra.assemble(source)).lines(chomp: true).reject { |line| line.start_with?(";") }
  end

  def assert_error(message, &block)
    assert_includes assert_raises(Electra::Error, message, &block).message, message
  end

  def test_header
    empty = binary(version: 0x10600, bound: LIMIT)
    assert_equal ["; SPIR-V", "; Version: 1.6", "; Generator: 0", "; Bound: #{LIMIT}", "; Schema: 0", "; Endian: little"], Electra.disassemble(empty).lines(chomp: true)
    assert_equal empty, Electra.assemble(Electra.disassemble(empty))
    assert_equal binary((2 << 16) | 17, 1, bound: 1), Electra.assemble("OpCapability Shader")
    assert_equal binary((2 << 16) | 19, 7, bound: 8), Electra.assemble("%7 = OpTypeVoid")

    {
      "word-aligned" => [empty.byteslice(0, 16)],
      "invalid SPIR-V magic" => [binary(magic: 1), binary(magic: 1, format: "N*")],
      "unsupported SPIR-V version" => [0x10700, 0x10001, 0x20000, 0x1010000].map { |version| binary(version: version) },
      "invalid id bound" => [binary(bound: 0), binary(bound: LIMIT + 1)]
    }.each { |message, binaries| binaries.each { |bytes| assert_error(message) { Electra.disassemble(bytes) } } }
    assert_error("assembly must be a String") { Electra.assemble(nil) }
  end

  def test_malformed_instructions
    {
      "invalid instruction length" => [(10 << 16) | 30, 1],
      "id 0 outside bound" => [(2 << 16) | 19, 0],
      "id 10 outside bound" => [(2 << 16) | 19, 10],
      "nonzero string padding" => [(3 << 16) | 5, 1, 0x00410041],
      "invalid UTF-8 string" => [(3 << 16) | 5, 1, 0x000000ff],
      "unsupported scalar width 24" => [(4 << 16) | 21, 1, 24, 0, (4 << 16) | 43, 1, 2, 3],
      "unsupported scalar width 48" => [(3 << 16) | 22, 1, 48, (4 << 16) | 43, 1, 2, 3]
    }.each { |message, words| assert_error(message) { Electra.disassemble(binary(*words)) } }
  end

  def test_narrow_constants_fit_their_type
    constant = ->(sign, value) { binary((4 << 16) | 21, 1, 8, sign, (4 << 16) | 43, 1, 2, value & 0xffffffff) }
    {0 => [[0, 255], [256, -1]], 1 => [[-128, 127], [-129, 128]]}.each do |sign, (valid, invalid)|
      valid.each { |value| assert_equal "%2 = OpConstant %1 #{value}\n", Electra.disassemble(constant.call(sign, value)).lines.last }
      invalid.each { |value| assert_error("does not fit its 8-bit type") { Electra.disassemble(constant.call(sign, value)) } }
    end
    {"8 1" => %w[-128 100 127], "8 0" => %w[0 64 255], "32 1" => %w[-2147483648 -1], "64 0" => %w[18446744073709551615]}.each do |type, values|
      values.each { |value| assert_equal "%2 = OpConstant %1 #{value}", text("%1 = OpTypeInt #{type}\n%2 = OpConstant %1 #{value}").last }
    end
    {"8 1" => %w[-129 256], "32 1" => %w[-2147483649 4294967296]}.each do |type, values|
      values.each { |value| assert_error("bit range") { Electra.assemble("%1 = OpTypeInt #{type}\n%2 = OpConstant %1 #{value}") } }
    end
    assert_error("assembly supports 8/16/32/64-bit integer constants") { Electra.assemble("%1 = OpTypeInt 24 0\n%2 = OpConstant %1 1") }
  end

  def test_integers_in_assembly
    assert_equal ["%1 = OpTypeInt 32 0", "%2 = OpConstant %1 255", "%3 = OpConstant %1 98", "OpDecorate %4 Location 16", "OpDecorate %4 Location 98"],
      text("%1 = OpTypeInt 0x20 0\n%2 = OpConstant %1 0xff\n%3 = OpConstant %1 098\nOpDecorate %4 Location 0x10\nOpDecorate %4 Location 098")
    assert_equal ["OpSwitch %1 %2 4294967295 %3"], text("OpSwitch %1 %2 4294967295 %3")
    assert_error("invalid id %01") { Electra.assemble("%01 = OpTypeVoid") }
  end

  def test_strings
    assert_equal ['OpName %1 ""'], text('OpName %1 ""')
    ['"', '"abc'].each { |string| assert_error("unterminated string") { Electra.assemble("OpName %1 #{string}") } }
    mod = Electra::Module.new
    ["a\0b", "\xFF", 1].each { |string| assert_error("strings must be UTF-8") { mod.extension(string) } }
    longest = "x" * (0xfffe * 4 - 1)
    assert_error("instruction too long") { mod.extension("#{longest}x") }
    assert_same mod, mod.extension(longest)
    assert_same mod, mod.extension(longest)
    assert_equal 1, Electra.disassemble(mod.to_binary).scan("OpExtension").length
  end

  def test_error_lines
    source = "; comment\n\nOpName %1 \"two\nlines\"\nOpNope"
    {"OpNope" => 1, source => 5, "\r\n%1 = OpReturn" => 2, "%1 = OpTypeVoid\nOpTypeVoid" => 2}.each do |text, line|
      assert_match(/ at line #{line}\z/, assert_raises(Electra::Error) { Electra.assemble(text) }.message)
    end
    assert_error("line 2: invalid value for Float()") { Electra.assemble("%1 = OpTypeFloat 32\n%2 = OpConstant %1 x") }
    assert_error("unknown GLSL.std.450 instruction Nope") { Electra.assemble("%1 = OpExtInstImport \"GLSL.std.450\"\n%3 = OpExtInst %2 %1 Nope %2") }
  end

  def test_enumerants_and_masks_by_name_or_number
    encode = ->(*operands) { Electra::Binary.encode("OpLoad", [1, 2, 3, *operands]).drop(4) }
    {["Volatile|Aligned", 16] => [3, 16], [3, 16] => [3, 16], [2, 16] => [2, 16], [1] => [1], [0] => [0], ["None"] => [0], [0x40000000] => [0x40000000]}.each do |operands, words|
      assert_equal words, encode.call(*operands)
    end
    assert_equal ["%2 = OpLoad %1 %3 Aligned|Nontemporal 16"], text("%2 = OpLoad %1 %3 Aligned|Nontemporal 16")
    assert_equal Electra::Binary.encode("OpDecorate", [1, :ArrayStride, 16]), Electra::Binary.encode("OpDecorate", [1, 6, 16])
    assert_equal [0x20011, 0xffffffff], Electra::Binary.encode("OpCapability", [0xffffffff])
    [-1, 0x100000000].each { |number| assert_error("unsigned 32-bit word") { Electra::Binary.encode("OpCapability", [number]) } }
    assert_error("unknown Capability Nope") { Electra::Binary.encode("OpCapability", ["Nope"]) }
    ["Shader|Matrix", ""].each { |name| assert_error("invalid Capability") { Electra::Binary.encode("OpCapability", [name]) } }
    ["", nil].each { |name| assert_error("invalid MemoryAccess") { encode.call(name) } }
  end

  def test_operands
    mod = Electra::Module.new
    type = mod.type(:float)
    value = mod.constant(:float, 1)
    assert_equal Electra::Binary.encode("OpLoad", [type.id, 9, value.id]), Electra::Binary.encode("OpLoad", [type, 9, value])
    assert_equal LIMIT - 1, Electra::Binary.encode("OpTypeVoid", [LIMIT - 1]).last
    [0, LIMIT, -1, "3"].each { |id| assert_error("invalid id #{id.inspect}") { Electra::Binary.encode("OpTypeVoid", [id]) } }
    assert_error("missing IdResult") { Electra::Binary.encode("OpTypeVoid", []) }
    assert_error("missing LiteralString in OpName") { Electra.assemble("OpName %1") }
    assert_error("missing IdRef in OpPhi") { Electra::Binary.encode("OpPhi", [1, 2, 3]) }
    assert_error("recursive specialization") { Electra.assemble("%1 = OpTypeInt 32 0\n%2 = OpSpecConstantOp %1 SpecConstantOp IAdd %3 %4") }
  end

  def test_float_operands
    {"1" => "0x1p+0", "0.5" => "0x1p-1", "0x1.8p+128" => "0x1.8p+128", "-0x1p+128" => "-0x1p+128"}.each do |number, expected|
      assert_equal ["OpDecorate %1 FPMaxErrorDecorationINTEL #{expected}"], text("OpDecorate %1 FPMaxErrorDecorationINTEL #{number}")
    end
    [1, 1.0].each { |number| assert_equal 0x3f800000, Electra::Binary.encode("OpDecorate", [1, :FPMaxErrorDecorationINTEL, number]).last }
  end

  def test_rounding_to_a_float
    quiet = [0x7ff0000000000001].pack("Q<").unpack1("E")
    {
      Float::INFINITY => 0x7f800000, -Float::INFINITY => 0xff800000, [0x7ff8000000000000].pack("Q<").unpack1("E") => 0x7fc00000, quiet => 0x7f800001,
      3.5e38 => 0x7f800000, Float::MAX => 0x7f800000, 2.0**-126 - 2.0**-160 => 0x00800000, 5e-324 => 0,
      1.0 + 2.0**-24 + 2.0**-52 => 0x3f800001, 2.0 - 2.0**-26 => 0x40000000
    }.each { |number, bits| assert_equal bits.to_s(16), Electra::Binary.float_bits(number).to_s(16), number.inspect }
    [7.9, Float::INFINITY, Float::NAN].each { |number| assert_error("does not fit a 6-bit float") { Electra::Binary.float_bits(number, 6, 4223) } }
  end
end
