# frozen_string_literal: true

require_relative "test_helper"

class ModuleTest < Minitest::Test
  def assert_error(message, &block)
    assert_includes assert_raises(Electra::Error, message, &block).message, message
  end

  def test_versions_and_generator
    assert_equal [0x10000, 0x10600], %w[1.0 1.6].map { |version| Electra::Module.new(version: version).version }
    ["1.-1", "1.7", "2.0", "1", "1.00", "0.9"].each { |version| assert_error("supported versions") { Electra::Module.new(version: version) } }
    assert_equal 0xffffffff, Electra::Module.new(generator: 0xffffffff).to_binary.unpack("V*")[2]
    [-1, 0x100000000, "1"].each { |generator| assert_error("unsigned 32-bit word") { Electra::Module.new(generator: generator) } }
  end

  def test_type_descriptions
    mod = Electra::Module.new
    assert_same mod.type([:matrix, :vec3, 2]), mod.type(:mat2x3)
    assert_same mod.type([:matrix, :vec2, 2]), mod.type(:mat2)
    assert_same mod.struct(:vec4), mod.struct([:vector, :float, 4])
    assert_same mod.type([:function, :void, :float, :vec4]), mod.type([:function, :void, :float, [:vector, :float, 4]])
    assert_empty mod.type(:float).members
    mod.type([:sampled_image])
    text = Electra.disassemble(mod.to_binary)
    assert_includes text, "OpCapability Matrix\n"
    assert_match(/= OpTypeImage %\d+ 2D 0 0 0 1 Unknown\n/, text)

    [1, 5, "3", nil].each { |length| assert_error("dimensions must be 2..4") { mod.type([:vector, :float, length]) } }
    [[:matrix, :float, 2], [:matrix, :ivec2, 2]].each { |type| assert_error("matrix needs float column vectors") { mod.type(type) } }
    [0, "2", 1.0, 0x100000000].each { |length| assert_error("array length must be positive") { mod.array(:float, length) } }
    assert_equal [1, 0xffffffff], [1, 0xffffffff].map { |length| mod.array(:float, length).length }
    assert_error("one offset per struct member") { mod.struct(:float, :float, offsets: [0]) }
  end

  def test_constants
    mod = Electra::Module.new
    mod.constant(:bool, true)
    assert_includes Electra.disassemble(mod.to_binary), "OpConstantTrue"
    mod.constant(:bool, false)
    assert_includes Electra.disassemble(mod.to_binary), "OpConstantFalse"
    assert_error("boolean constant") { mod.constant(:bool, 1) }
    assert_error("float constant must be Numeric") { mod.constant(:float, "1") }
    {int: [-0x80000001, 0x80000000, 1.0], uint: [-1, 0x100000000]}.each do |type, values|
      values.each { |value| assert_error("integer constant out of range") { mod.constant(type, value) } }
    end
  end

  def test_low_level_instructions
    mod = Electra::Module.new
    assert_same mod, mod.memory_model(:Logical, :GLSL450)
    [1, 2].each { |id| assert_error("id #{id} was not reserved in this module") { mod.emit(:declarations, "OpTypeVoid", id) } }
    assert_same mod, mod.emit(:declarations, "OpTypeVoid", mod.reserve_id)
    assert_error("id 2 was not reserved in this module") { mod.emit(:declarations, "OpTypeBool", 2) }
    assert_error("value belongs to another module") { mod.decorate(Electra::Module.new.type(:float), :RelaxedPrecision) }
    mod.name(99, "nothing")
    assert_error("id 99 outside bound") { mod.to_binary }
  end

  def test_ids_stop_at_the_limit_of_the_specification
    mod = Electra::Module.new
    (0x3fffff - 1).times { mod.reserve_id }
    assert_error("id limit exceeded") { mod.reserve_id }
  end
end
