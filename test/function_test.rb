# frozen_string_literal: true

require_relative "test_helper"

class FunctionTest < Minitest::Test
  # The instructions of a module with types and constants written out, and other ids numbered in order.
  def trace(mod)
    names = Hash.new { |known, id| known[id] = "%#{known.values.grep(/\A%/).length + 1}" }
    Electra.disassemble(mod.to_binary).lines(chomp: true).reject { |line| line.start_with?(";") }.filter_map do |line|
      _, id, opcode, rest = *line.match(/\A(?:(%\d+) = )?(\w+) ?(.*)/)
      arguments = rest.split(" ")
      operands = arguments.map { |argument| argument.start_with?("%") ? names[argument] : argument }
      text = case opcode
      when "OpTypeVoid", "OpTypeBool", "OpTypeFloat" then opcode.delete_prefix("OpType").downcase
      when "OpTypeInt" then arguments[1] == "1" ? "int" : "uint"
      when "OpTypeVector", "OpTypeMatrix" then operands.join("x")
      when "OpTypePointer" then "#{operands[0]}*#{operands[1]}"
      when "OpConstant" then operands[0] == "float" ? Float(operands[1]).to_s : operands[1]
      when "OpConstantTrue", "OpConstantFalse" then opcode.delete_prefix("OpConstant").downcase
      when "OpConstantComposite" then "[#{operands.drop(1).join(',')}]"
      end
      text ? (names[id] = text; nil) : [id && "#{names[id]} =", opcode, *operands].compact.join(" ")
    end
  end

  def shader(stage = :fragment, **options, &block)
    Electra::Module.new(**options).tap { |mod| mod.public_send(:"#{stage}_shader", &block) }
  end

  def assert_error(message, &block)
    assert_includes assert_raises(Electra::Error, message, &block).message, message
  end

  def test_operations_emit_their_instruction_and_return_a_typed_value
    {
      ->(f) { f.add(1.0, 2.0) } => "float OpFAdd float 1.0 2.0",
      ->(f) { f.sub(1, 2) } => "int OpISub int 1 2",
      ->(f) { f.mul(f.constant(3, :uint), 2) } => "uint OpIMul uint 3 2",
      ->(f) { f.div(f.constant(3, :uint), 2) } => "uint OpUDiv uint 3 2",
      ->(f) { f.mod(1.0, 2.0) } => "float OpFMod float 1.0 2.0",
      ->(f) { f.mod(5, 3) } => "int OpSMod int 5 3",
      ->(f) { f.negate(1.0) } => "float OpFNegate float 1.0",
      ->(f) { f.dot([1, 2], [3, 4]) } => "float OpDot float [1.0,2.0] [3.0,4.0]",
      ->(f) { f.convert(1, :float) } => "float OpConvertSToF float 1",
      ->(f) { f.equal(true, false) } => "bool OpLogicalEqual bool true false",
      ->(f) { f.less_than(1.0, 2.0) } => "bool OpFOrdLessThan bool 1.0 2.0",
      ->(f) { f.logical_and(true, false) } => "bool OpLogicalAnd bool true false",
      ->(f) { f.logical_or(f.constant([true, false], :bvec2), true) } => "vector OpLogicalOr boolx2 [true,false] [true,true]",
      ->(f) { f.logical_or(f.constant([true, false], :bvec2), false) } => "vector OpLogicalOr boolx2 [true,false] [false,false]",
      ->(f) { f.logical_not(true) } => "bool OpLogicalNot bool true",
      ->(f) { f.select(true, 1.0, 2.0) } => "float OpSelect float true 1.0 2.0",
      ->(f) { f.splat(1.0, 2) } => "vector OpCompositeConstruct floatx2 1.0 1.0",
      ->(f) { f.dfdx(1.0) } => "float OpDPdx float 1.0",
      ->(f) { f.dfdy(1.0) } => "float OpDPdy float 1.0",
      ->(f) { f.fwidth(1.0) } => "float OpFwidth float 1.0"
    }.each do |body, expected|
      result = nil
      mod = shader { |f| result = body.call(f) }
      kind, instruction = expected.split(" ", 2)
      assert_equal kind, result.type.kind.to_s, expected
      opcode, rest = instruction.split(" ", 2)
      assert_includes trace(mod), "#{trace(mod).grep(/ = #{opcode} /).last[/%\d+/]} = #{opcode} #{rest}"
    end
  end

  def test_inputs_are_loaded_before_they_are_used
    mod = shader do |f|
      flags = f.input(:bvec2, location: 0)
      number = f.input(:float, location: 1)
      f.any(flags)
      f.logical_not(flags)
      f.logical_and(flags, flags)
      f.dfdx(number)
      f.if_else(f.less_than(number, 0.5), ->(_) { number }, ->(_) { number })
    end
    lines = trace(mod)
    variables = lines.grep(/ = OpVariable /).map { |line| line[/%\d+/] }
    lines.grep(/ = Op(Any|LogicalNot|LogicalAnd|DPdx|Phi) /).each { |line| assert_empty line.split(" = ").last.scan(/%\d+/) & variables, line }
    phi = lines.grep(/OpPhi/).first
    assert_equal %w[OpLabel OpLoad OpLabel OpLoad], phi.scan(/%\d+/).drop(1).each_slice(2).flat_map { |value, label|
      [label, value].map { |id| lines.grep(/\A#{id} = /).first.split[2] }
    }
  end

  def test_matrix_products_have_the_dimensions_of_their_operands
    mod = Electra::Module.new
    mod.vertex_shader do |f|
      matrices = %i[mat2x3 mat3 mat3x2].map.with_index { |type, index| f.input(type, location: index * 4) }
      wide, square, tall = matrices
      results = [f.mul(wide, f.constant([1, 2])), f.mul(f.constant([1, 2, 3]), wide), f.mul(square, wide), f.mul(wide, tall), f.transpose(wide), f.mul(2.0, wide), f.mul(2.0, f.constant([1, 2]))]
      assert_equal %i[vec3 vec2 mat2x3 mat3 mat3x2 mat2x3 vec2].map { |name| mod.type(name) }, results.map(&:type)

      assert_error("matrix/vector dimensions differ") { f.mul(wide, f.constant([1, 2, 3])) }
      assert_error("matrix/vector dimensions differ") { f.mul(wide, f.constant([1, 2], :ivec2)) }
      assert_error("vector/matrix dimensions differ") { f.mul(f.constant([1, 2]), wide) }
      assert_error("vector/matrix dimensions differ") { f.mul(f.constant([1, 2, 3], :ivec3), wide) }
      assert_error("matrix dimensions differ") { f.mul(wide, wide) }
    end
  end

  def test_construct_makes_matrices_arrays_and_structs
    mod = Electra::Module.new
    matrix, array, struct = nil
    mod.vertex_shader do |f|
      struct = f.construct(mod.struct(:float, :vec2), 1.0, [2, 3])
      matrix = f.construct(:mat2, [1, 2], [3, 4])
      array = f.construct(mod.array(:int, 3), 1, 2, 3)
      assert_error("type mismatch: expected float, got int") { f.construct(mod.struct(:float, :int), f.constant(1), 2) }
      assert_equal [:bool, :bool], [true, false].map { |item| f.constant(item).type.kind }
      assert_error("wrong composite element count") { f.construct(:mat2, [1, 2]) }
      assert_error("wrong composite element count") { f.construct(mod.struct(:float, :vec2), 1.0) }
      assert_error("construct supports vectors, matrices, arrays and structs") { f.construct(:float, 1.0) }
      assert_error("expected a struct, array or matrix variable") { f.member(struct, 0) }
      assert_error("expected a struct, array or matrix variable") { f.member(1, 0) }
    end
    assert_equal %i[struct matrix array], [struct, matrix, array].map { |value| value.type.kind }
    built = trace(mod).grep(/OpCompositeConstruct/).map { |line| line.split(" ").drop(4) }
    assert_equal [%w[1.0 [2.0,3.0]], %w[[1.0,2.0] [3.0,4.0]], %w[1 2 3]], built
  end

  def test_operands_of_the_wrong_kind_are_refused
    shader do |f|
      assert_error("arithmetic requires numeric") { f.add(true, false) }
      assert_error("booleans are not ordered") { f.less_than(true, false) }
      assert_error("negation requires signed") { f.negate(f.constant(1, :uint)) }
      assert_error("dot requires float vectors") { f.dot(1.0, 2.0) }
      assert_error("dot requires float vectors") { f.dot(f.constant([1, 2], :ivec2), f.constant([1, 2], :ivec2)) }
      assert_error("transpose requires a matrix") { f.transpose([1, 2]) }
      assert_error("conversion dimensions differ") { f.convert([1, 2], :ivec3) }
      assert_error("unsupported conversion") { f.convert(true, :float) }
      assert_error("logical operation requires bool") { f.logical_and(1.0, 2.0) }
      assert_error("logical operation requires bool") { f.logical_not(1.0) }
      assert_error("select condition has incompatible type") { f.select(1.0, 1.0, 2.0) }
      assert_error("derivatives require a float") { f.dfdx(1) }
      assert_error("wrong GLSL operand count") { f.ext(:pow, 1.0) }
      assert_error("wrong GLSL operand count") { f.ext(:sin, 1.0, 2.0) }
      assert_error("unpack_unorm4x8 requires a uint scalar") { f.ext(:unpack_unorm4x8, f.constant([1, 2], :uvec2)) }
      assert_error("branch result types differ") { f.if_else(true, ->(_) { f.constant(1) }, ->(_) { f.constant(1.0) }) }
    end
    shader(:vertex) do |f|
      assert_error("discard is fragment-only") { f.discard }
      assert_error("derivatives are fragment-only") { f.dfdx(1.0) }
    end
  end

  def test_values_cannot_be_used_in_another_module_or_function
    other = Electra::Module.new
    foreign = foreign_block = nil
    other.vertex_shader do |f|
      foreign = f.add(1.0, 2.0)
      foreign_block = f.push_constant(:vec4, offsets: [0])
    end
    mod = Electra::Module.new
    first = first_block = nil
    mod.vertex_shader do |f|
      first = f.add(1.0, 2.0)
      first_block = f.push_constant(:vec4, offsets: [0])
    end
    mod.fragment_shader do |f|
      block = f.push_constant(:vec4, offsets: [0])
      assert_error("only one push constant block") { f.push_constant(:vec4, offsets: [0]) }
      assert_error("value belongs to another module") { f.negate(foreign) }
      assert_error("value belongs to another module") { f.negate(other.constant(:float, 1)) }
      assert_error("value belongs to another function") { f.negate(first) }
      assert_error("value belongs to another module") { f.member(foreign_block, 0) }
      assert_error("variable belongs to another function") { f.member(first_block, 0) }
      assert_error("value belongs to another module") { mod.decorate(foreign, :RelaxedPrecision) }
      assert_error("member out of bounds") { f.member(block, -1) }
      assert_error("member out of bounds") { f.member(block, 1) }
    end
  end

  def test_pointers_and_components_are_checked_where_they_are_used
    mod = Electra::Module.new
    mod.fragment_shader do |f|
      input = f.input(:vec4, location: 0)
      grid = f.output(mod.array(mod.array(:float, 2), 2), location: 0)
      row = cell = nil
      f.if_else(true, ->(_) { row = f.member(grid, 0); cell = f.member(row, 0); nil })
      assert_error("made in another branch") { f.member(row, 1) }
      assert_error("made in another branch") { cell.store(1.0) }
      target = f.member(f.member(grid, 0), 1)
      assert_same target, target.store(input.component(:g))

      assert_error("cannot store to Input") { input.store([1, 2, 3, 4]) }
      assert_error("cannot store to an SSA value") { f.constant(1.0).store(2.0) }
      [-1, 4, :q, 1.0].each { |index| assert_error("component index out of bounds") { input.component(index) } }
      assert_error("component index out of bounds") { f.constant(1.0).component(0) }
      assert_error("invalid swizzle x") { input.swizzle(:x) }
      assert_error("invalid swizzle xyzxy") { input.swizzle(:xyzxy) }
      constant = mod.constant(:vec4, [1, 2, 3, 4])
      assert_error("component needs a function-local value") { constant.component(0) }
      assert_error("swizzle needs a function-local value") { constant.swizzle(:xy) }
      assert_equal %i[vec2 vec4].map { |name| mod.type(name) }, [input.swizzle(:xy), input.swizzle(:bgra)].map(&:type)
    end
    lines = trace(mod)
    assert_equal lines.grep(/OpCompositeExtract/).last[/%\d+/], lines.grep(/OpStore/).last.split(" ").last

    mod = shader { |f| "rgbaxyzw".each_char { |name| f.input(:vec4, location: name.ord).component(name.to_sym) } }
    assert_equal %w[0 1 2 3] * 2, trace(mod).grep(/OpCompositeExtract/).map { |line| line.split(" ").last }
  end

  def test_only_the_side_that_arrives_gives_values
    [:first, :second].each do |side|
      mod = shader do |f|
        kept = dropped = nil
        stop = ->(_) { dropped = f.add(1.0, 1.0); f.discard; dropped }
        stay = ->(_) { kept = f.add(2.0, 2.0) }
        assert_nil f.if_else(true, *(side == :first ? [stay, stop] : [stop, stay]))
        assert_equal :float, f.negate(kept).type.kind
        assert_error("made in another branch") { f.negate(dropped) }
      end
      assert_empty trace(mod).grep(/OpPhi/)
    end

    mod = shader { |f| assert_nil f.if_else(true, ->(_) { f.constant(1) }, ->(_) { nil }) }
    assert_empty trace(mod).grep(/OpPhi/)
    mod = shader { |f| f.if_else(true, ->(_) { f.discard }, ->(_) { f.return_void }) }
    assert_equal %w[OpUnreachable OpFunctionEnd], trace(mod).last(2)
    mod = shader { |f| assert_nil f.discard_if(true) }
    assert_equal 1, trace(mod).count("OpKill")
  end

  def test_a_loop_counts_from_zero_by_one
    mod = shader(:vertex) do |f|
      assert_equal :vector, f.repeat(3, [0, 0]) { |_, _| [1.0, 2.0] }.type.kind
    end
    lines = trace(mod)
    index = lines.grep(/ = OpPhi int /).first
    step = lines.grep(/ = OpIAdd int /).first
    assert_equal ["0", step[/%\d+/]], index.split(" ").values_at(4, 6)
    assert_equal [index[/%\d+/], "1"], step.split(" ").last(2)
    assert_equal [index[/%\d+/], "3"], lines.grep(/OpSLessThan/).first.split(" ").last(2)
    assert_error("a repeat block must reach its end") { shader { |f| f.repeat(1, 0) { f.return_void } } }
  end

  def test_descriptors_share_no_binding_and_join_the_interface_from_version_1_4
    build = lambda do |version|
      shader(version: version) do |f|
        f.push_constant(:vec4, offsets: [0])
        f.sampled_image_2d(set: 0, binding: 0)
        f.sampled_image_2d(set: 0, binding: 1)
        f.uniform_buffer(:vec4, set: 1, binding: 0, offsets: [0])
        assert_error("duplicate descriptor binding") { f.sampled_image_2d(set: 0, binding: 1) }
        f.input(:float, location: 0)
      end
    end
    entry = ->(version) { trace(build.call(version)).grep(/OpEntryPoint/).first.split(" ").drop(4).length }
    assert_equal [1, 5, 5], %w[1.3 1.4 1.5].map(&entry)
  end

  def test_a_function_is_finished_once
    function = nil
    mod = Electra::Module.new
    completed = mod.fragment_shader("paint") do |f|
      function = f
      assert_error("unfinished shader") { mod.to_binary }
      assert_same f, f.emit("OpNop")
      assert_same f, f.finish
      assert_same f, f.finish
    end
    assert_same function, completed
    assert_error("function already finished") { function.emit("OpNop") }
    assert_equal 1, trace(mod).count("OpFunctionEnd")
    assert_includes trace(mod), %(OpName #{trace(mod).grep(/ = OpFunction /).first[/%\d+/]} "paint")
    assert_error("duplicate entry point paint") { mod.fragment_shader("paint") {} }
    assert_error("shader block required") { mod.vertex_shader }
    assert_same Electra::Function, mod.vertex_shader("paint") {}.class
  end
end
