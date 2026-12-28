// A SPIR-V module while it is written. The numbers are those of spirv.h and
// GLSL.std.450.h in Khronos's SPIRV-Headers.
#pragma once

#include <cstdint>
#include <map>
#include <set>
#include <string>
#include <vector>

namespace Compiler {

using Words = std::vector<uint32_t>;

enum class Op : uint32_t {
    ExtInstImport = 11, ExtInst = 12, MemoryModel = 14, EntryPoint = 15, ExecutionMode = 16, Capability = 17,
    TypeVoid = 19, TypeBool = 20, TypeInt = 21, TypeFloat = 22, TypeVector = 23, TypeMatrix = 24, TypeImage = 25, TypeSampler = 26,
    TypeSampledImage = 27, TypeArray = 28, TypeStruct = 30, TypePointer = 32, TypeFunction = 33,
    ConstantTrue = 41, ConstantFalse = 42, Constant = 43, ConstantComposite = 44, ConstantNull = 46, SpecConstant = 50,
    Function = 54, FunctionParameter = 55, FunctionEnd = 56, FunctionCall = 57, Variable = 59, Load = 61, Store = 62, AccessChain = 65,
    Decorate = 71, MemberDecorate = 72, VectorExtractDynamic = 77, VectorShuffle = 79, CompositeConstruct = 80, CompositeExtract = 81,
    Transpose = 84, SampledImage = 86, ImageSampleImplicitLod = 87, ImageSampleExplicitLod = 88, ImageSampleDrefImplicitLod = 89,
    ImageSampleDrefExplicitLod = 90, ImageFetch = 95, ImageRead = 98, ImageWrite = 99, ImageQuerySizeLod = 103, ImageQuerySize = 104,
    ConvertFToU = 109, ConvertFToS = 110, ConvertSToF = 111, ConvertUToF = 112, UConvert = 113, ConvertUToPtr = 120, Bitcast = 124,
    SNegate = 126, FNegate = 127, IAdd = 128, FAdd = 129, ISub = 130, FSub = 131, IMul = 132, FMul = 133, UDiv = 134, SDiv = 135, FDiv = 136,
    UMod = 137, SRem = 138, FRem = 140, VectorTimesScalar = 142, MatrixTimesScalar = 143, VectorTimesMatrix = 144, MatrixTimesVector = 145,
    MatrixTimesMatrix = 146, Dot = 148, Any = 154, All = 155, IsNan = 156, IsInf = 157,
    LogicalEqual = 164, LogicalNotEqual = 165, LogicalOr = 166, LogicalAnd = 167, LogicalNot = 168, Select = 169, IEqual = 170, INotEqual = 171,
    UGreaterThan = 172, SGreaterThan = 173, UGreaterThanEqual = 174, SGreaterThanEqual = 175, ULessThan = 176, SLessThan = 177,
    ULessThanEqual = 178, SLessThanEqual = 179, FOrdEqual = 180, FUnordNotEqual = 183, FOrdLessThan = 184, FOrdGreaterThan = 186,
    FOrdLessThanEqual = 188, FOrdGreaterThanEqual = 190,
    ShiftRightLogical = 194, ShiftRightArithmetic = 195, ShiftLeftLogical = 196, BitwiseOr = 197, BitwiseXor = 198, BitwiseAnd = 199, Not = 200,
    BitReverse = 204, BitCount = 205, DPdxFine = 210, DPdyFine = 211, FwidthFine = 212,
    LoopMerge = 246, SelectionMerge = 247, Label = 248, Branch = 249, BranchConditional = 250, Switch = 251, Kill = 252, Return = 253,
    ReturnValue = 254, Unreachable = 255, ExecutionModeId = 331,
};

// Functions of the extended set GLSL.std.450. The minimum and maximum of a number
// and NaN is the number, as in Metal.
enum class Math : uint32_t {
    None = 0, RoundEven = 2, Trunc = 3, FAbs = 4, SAbs = 5, FSign = 6, Floor = 8, Ceil = 9, Fract = 10,
    Sin = 13, Cos = 14, Tan = 15, Asin = 16, Acos = 17, Atan = 18, Sinh = 19, Cosh = 20, Tanh = 21, Asinh = 22, Acosh = 23, Atanh = 24,
    Atan2 = 25, Pow = 26, Exp = 27, Log = 28, Exp2 = 29, Log2 = 30, Sqrt = 31, InverseSqrt = 32, Determinant = 33,
    UMin = 38, SMin = 39, UMax = 41, SMax = 42, UClamp = 44, SClamp = 45, FMix = 46, Step = 48, SmoothStep = 49, Fma = 50,
    PackHalf2x16 = 58, UnpackHalf2x16 = 62, Length = 66, Distance = 67, Cross = 68, Normalize = 69, FaceForward = 70, Reflect = 71, Refract = 72,
    NMin = 79, NMax = 80, NClamp = 81,
};

enum class Storage : uint32_t { UniformConstant = 0, Input = 1, Uniform = 2, Output = 3, Function = 7, PushConstant = 9, PhysicalStorageBuffer = 5349 };
enum class Decoration : uint32_t {
    SpecId = 1, Block = 2, BuiltIn = 11, NoPerspective = 13, Flat = 14, Centroid = 16, Invariant = 18, Location = 30, Index = 32, Binding = 33,
    DescriptorSet = 34, Offset = 35,
};
enum class BuiltIn : uint32_t {
    Position = 0, PointSize = 1, FragCoord = 15, PointCoord = 16, FrontFacing = 17, FragDepth = 22, NumWorkgroups = 24, WorkgroupId = 26,
    LocalInvocationId = 27, GlobalInvocationId = 28, LocalInvocationIndex = 29, VertexIndex = 42, InstanceIndex = 43,
};
// The numbers are those of the execution models.
enum class Stage : uint32_t { Vertex = 0, Fragment = 4, Kernel = 5 };
enum class Mode : uint32_t { OriginUpperLeft = 7, EarlyFragmentTests = 9, DepthReplacing = 12, DepthGreater = 14, DepthLess = 15, LocalSizeId = 38 };
enum class Capability : uint32_t {
    Shader = 1, Int64 = 11, ImageQuery = 50, DerivativeControl = 51, StorageImageReadWithoutFormat = 55, StorageImageWriteWithoutFormat = 56,
    StorageBuffer8BitAccess = 4448, PhysicalStorageBufferAddresses = 5347,
};

inline void append(Words &words, Op op, const Words &operands) {
    words.push_back(static_cast<uint32_t>(operands.size() + 1) << 16 | static_cast<uint32_t>(op));
    words.insert(words.end(), operands.begin(), operands.end());
}

class Module {
  public:
    Words functions;

    uint32_t next_id() { return bound++; }
    void need(Capability capability) { capabilities.insert(capability); }

    // Types and constants are there only once. `type` is that of a constant.
    uint32_t declare(Op op, const Words &operands, uint32_t type = 0) {
        Words key = operands;
        key.insert(key.begin(), {static_cast<uint32_t>(op), type});
        const auto found = declared.find(key);
        if (found != declared.end()) return found->second;
        const uint32_t id = next_id();
        Words all = type ? Words{type, id} : Words{id};
        all.insert(all.end(), operands.begin(), operands.end());
        append(declarations, op, all);
        return declared[key] = id;
    }
    uint32_t pointer(Storage storage, uint32_t type) { return declare(Op::TypePointer, {static_cast<uint32_t>(storage), type}); }
    uint32_t variable(Storage storage, uint32_t type) {
        const uint32_t pointer_type = pointer(storage, type), id = next_id();
        append(declarations, Op::Variable, {pointer_type, id, static_cast<uint32_t>(storage)});
        interface.push_back(id);
        return id;
    }
    void decorate(uint32_t id, Decoration decoration, const Words &values = {}) {
        Words all = {id, static_cast<uint32_t>(decoration)};
        all.insert(all.end(), values.begin(), values.end());
        append(decorations, Op::Decorate, all);
    }
    void decorate_member(uint32_t type, uint32_t member, Decoration decoration, uint32_t value) {
        append(decorations, Op::MemberDecorate, {type, member, static_cast<uint32_t>(decoration), value});
    }
    void set_mode(Mode mode) { modes.insert(mode); }
    // A number that Vulkan gets when it makes the pipeline.
    uint32_t late_constant(uint32_t type, uint32_t number, uint32_t value) {
        const uint32_t id = next_id();
        append(declarations, Op::SpecConstant, {type, id, value});
        decorate(id, Decoration::SpecId, {number});
        return id;
    }
    // A structure of its own, also if a program has one with the same members.
    uint32_t block(const Words &members, const Words &offsets) {
        const uint32_t id = next_id();
        Words all = {id};
        all.insert(all.end(), members.begin(), members.end());
        append(declarations, Op::TypeStruct, all);
        decorate(id, Decoration::Block);
        for (uint32_t i = 0; i < offsets.size(); i++) decorate_member(id, i, Decoration::Offset, offsets[i]);
        return id;
    }
    // Three constants for the size of a threadgroup.
    void set_group_size(const Words &ids) { group_size = ids; }
    uint32_t math_set() const { return MATH_SET; }

    Words finish(Stage stage, uint32_t entry, const std::string &name) {
        // SPIR-V 1.5, which Vulkan 1.2 takes.
        Words result = {0x07230203, 0x00010500, 0, bound, 0};
        need(Capability::Shader);
        for (const Capability capability : capabilities) append(result, Op::Capability, {static_cast<uint32_t>(capability)});
        Words import = {MATH_SET};
        append_text(import, "GLSL.std.450");
        append(result, Op::ExtInstImport, import);
        const bool has_addresses = capabilities.count(Capability::PhysicalStorageBufferAddresses) != 0;
        append(result, Op::MemoryModel, {has_addresses ? 5348u : 0u, 1});
        Words point = {static_cast<uint32_t>(stage), entry};
        append_text(point, name);
        point.insert(point.end(), interface.begin(), interface.end());
        append(result, Op::EntryPoint, point);
        for (const Mode mode : modes) append(result, Op::ExecutionMode, {entry, static_cast<uint32_t>(mode)});
        if (!group_size.empty()) {
            Words size = {entry, static_cast<uint32_t>(Mode::LocalSizeId)};
            size.insert(size.end(), group_size.begin(), group_size.end());
            append(result, Op::ExecutionModeId, size);
        }
        for (const Words *part : {&decorations, &declarations, &functions}) result.insert(result.end(), part->begin(), part->end());
        return result;
    }

  private:
    static constexpr uint32_t MATH_SET = 1;
    uint32_t bound = MATH_SET + 1;
    std::set<Capability> capabilities;
    std::set<Mode> modes;
    std::map<Words, uint32_t> declared;
    Words decorations, declarations, interface, group_size;

    static void append_text(Words &words, const std::string &text) {
        for (size_t i = 0; i <= text.size(); i += 4) {
            uint32_t word = 0;
            for (size_t j = 0; j < 4 && i + j < text.size(); j++) word |= static_cast<uint32_t>(static_cast<unsigned char>(text[i + j])) << 8 * j;
            words.push_back(word);
        }
    }
};

} // namespace Compiler
