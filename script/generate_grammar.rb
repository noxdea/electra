# frozen_string_literal: true

# Writes lib/electra/grammar.rb from include/spirv/unified1 of a SPIRV-Headers checkout:
#   ruby script/generate_grammar.rb path/to/SPIRV-Headers/include/spirv/unified1 COMMIT
require "digest"
require "json"

EXTENDED = {
  "GLSL.std.450" => "glsl.std.450", "OpenCL.std" => "opencl.std.100",
  "NonSemantic.DebugPrintf" => "nonsemantic.debugprintf", "NonSemantic.DebugBreak" => "nonsemantic.debugbreak",
  "NonSemantic.Shader.DebugInfo.100" => "nonsemantic.shader.debuginfo.100",
  "SPV_AMD_gcn_shader" => "spv-amd-gcn-shader", "SPV_AMD_shader_ballot" => "spv-amd-shader-ballot",
  "SPV_AMD_shader_explicit_vertex_parameter" => "spv-amd-shader-explicit-vertex-parameter",
  "SPV_AMD_shader_trinary_minmax" => "spv-amd-shader-trinary-minmax"
}.freeze

directory, commit = ARGV
abort "usage: generate_grammar.rb DIRECTORY COMMIT" unless directory && commit

source = File.binread(File.join(directory, "spirv.core.grammar.json"))
core = JSON.parse(source)
literal = lambda do |value|
  case value
  when Hash then "{#{value.map { |key, item| "#{key.inspect} => #{literal.call(item)}" }.join(', ')}}"
  when Array then "[#{value.map(&literal).join(', ')}]"
  else value.inspect
  end
end
rows = ->(hash) { hash.map { |key, value| "    #{key.inspect} => #{literal.call(value)}," }.join("\n") }
operands = ->(entry, key) { entry.fetch(key, []).map { |operand| [operand["kind"], operand.fetch("quantifier", "")] } }
aliases = ->(entries, name) { entries.flat_map { |entry| entry.fetch("aliases", []).map { |other| [other, entry[name]] } }.to_h }

instructions = core["instructions"].to_h { |entry| [entry["opname"], [entry["opcode"], operands.call(entry, "operands")]] }
kinds = core["operand_kinds"].to_h do |kind|
  enumerants = kind.fetch("enumerants", []).to_h { |entry| [entry["enumerant"], [Integer(entry["value"]), operands.call(entry, "parameters")]] }
  [kind["kind"], [kind["category"], enumerants, kind.fetch("bases", [])]]
end
kind_aliases = core["operand_kinds"].to_h { |kind| [kind["kind"], aliases.call(kind.fetch("enumerants", []), "enumerant")] }.reject { |_, names| names.empty? }
extended = EXTENDED.transform_values do |file|
  JSON.parse(File.read(File.join(directory, "extinst.#{file}.grammar.json")))["instructions"].to_h { |entry| [entry["opname"], entry["opcode"]] }
end

File.write(File.expand_path("../lib/electra/grammar.rb", __dir__), <<~RUBY)
  # frozen_string_literal: true
  # Derived from Khronos SPIRV-Headers #{commit} (MIT) by script/generate_grammar.rb; do not edit manually.
  # Source SHA256: #{Digest::SHA256.hexdigest(source)}
  module Electra
    INSTRUCTIONS = {
  #{rows.call(instructions)}
    }.freeze
    OPERAND_KINDS = {
  #{rows.call(kinds)}
    }.freeze
    OPCODES = INSTRUCTIONS.to_h { |name, (opcode, operands)| [opcode, [name, operands]] }.freeze
    # Former names, which assembly may still use.
    INSTRUCTION_ALIASES = {
  #{rows.call(aliases.call(core["instructions"], "opname"))}
    }.freeze
    ENUMERANT_ALIASES = {
  #{rows.call(kind_aliases)}
    }.freeze
    EXTENDED_INSTRUCTIONS = {
  #{rows.call(extended)}
    }.freeze
    GLSL_INSTRUCTIONS = EXTENDED_INSTRUCTIONS.fetch("GLSL.std.450")
    freeze_tree = lambda do |value|
      case value
      when Hash then value.each { |key, item| freeze_tree.call(key); freeze_tree.call(item) }
      when Array then value.each { |item| freeze_tree.call(item) }
      end
      value.freeze
    end
    [INSTRUCTIONS, OPERAND_KINDS, OPCODES, INSTRUCTION_ALIASES, ENUMERANT_ALIASES, EXTENDED_INSTRUCTIONS].each { |table| freeze_tree.call(table) }
  end
RUBY
