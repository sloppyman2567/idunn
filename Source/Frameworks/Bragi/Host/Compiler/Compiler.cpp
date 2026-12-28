// What the tree means, and the SPIR-V for it.
//
// A function is compiled when a program asks for it with its constants: they can
// decide which color a value goes to, and SPIR-V has only plain numbers there.
//
// Numbers of 8 and 16 bits have 32 in here, and are cut after each step. A half is
// a float, so it is more exact than on Apple's GPUs.
//
// Indium's conventions: a uniform buffer at binding 0 has the addresses of the
// buffers, textures and samplers follow, and a vertex function uses descriptor set 0
// and a fragment function set 1. A compute function uses set 0. Its constants 0 to 2
// are the size of a threadgroup, and we choose 3 to 5 for the size of the grid.
#include "Compiler.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <functional>
#include <optional>

#include "Types.h"

namespace Compiler {
namespace {

// A value, or a place that has one.
struct Value {
    enum Where {
        Result,   // `id` is the value
        Local,    // `id` is a variable, and `path` leads to a part of it
        Memory,   // `id` is an address
        Resource, // `id` is the variable of a texture or sampler
        Absent,   // an argument that a function constant leaves out
    } where = Result;
    TypeRef type;
    uint32_t id = 0;
    std::vector<uint32_t> path;
    // Some components of a vector, which has the type `whole`.
    std::vector<uint32_t> lanes;
    TypeRef whole;
    bool is_const = false;
    size_t binding = 0; // of a resource
};

// A number that is known before the shader runs.
struct Known {
    Scalar scalar = Scalar::Int;
    int64_t whole = 0;
    double real = 0;
    double as_real() const { return is_real(scalar) ? real : static_cast<double>(whole); }
    int64_t as_whole() const { return is_real(scalar) ? static_cast<int64_t>(real) : whole; }
    bool holds() const { return as_real() != 0; }
};

// Functions that work on each component, for float, int and uint. All arguments get
// the same type.
struct MathCall {
    const char *name;
    size_t count;
    Math real, with_sign, without_sign;
};
const MathCall math_calls[] = {
    {"abs", 1, Math::FAbs, Math::SAbs, Math::None},       {"fabs", 1, Math::FAbs, Math::None, Math::None},
    {"max", 2, Math::NMax, Math::SMax, Math::UMax},       {"fmax", 2, Math::NMax, Math::None, Math::None},
    {"min", 2, Math::NMin, Math::SMin, Math::UMin},       {"fmin", 2, Math::NMin, Math::None, Math::None},
    {"clamp", 3, Math::NClamp, Math::SClamp, Math::UClamp}, {"mix", 3, Math::FMix, Math::None, Math::None},
    {"fma", 3, Math::Fma, Math::None, Math::None},        {"sqrt", 1, Math::Sqrt, Math::None, Math::None},
    {"rsqrt", 1, Math::InverseSqrt, Math::None, Math::None}, {"sin", 1, Math::Sin, Math::None, Math::None},
    {"cos", 1, Math::Cos, Math::None, Math::None},        {"tan", 1, Math::Tan, Math::None, Math::None},
    {"asin", 1, Math::Asin, Math::None, Math::None},      {"acos", 1, Math::Acos, Math::None, Math::None},
    {"atan", 1, Math::Atan, Math::None, Math::None},      {"atan2", 2, Math::Atan2, Math::None, Math::None},
    {"sinh", 1, Math::Sinh, Math::None, Math::None},      {"cosh", 1, Math::Cosh, Math::None, Math::None},
    {"tanh", 1, Math::Tanh, Math::None, Math::None},      {"asinh", 1, Math::Asinh, Math::None, Math::None},
    {"acosh", 1, Math::Acosh, Math::None, Math::None},    {"atanh", 1, Math::Atanh, Math::None, Math::None},
    {"pow", 2, Math::Pow, Math::None, Math::None},        {"powr", 2, Math::Pow, Math::None, Math::None},
    {"exp", 1, Math::Exp, Math::None, Math::None},        {"exp2", 1, Math::Exp2, Math::None, Math::None},
    {"log", 1, Math::Log, Math::None, Math::None},        {"log2", 1, Math::Log2, Math::None, Math::None},
    {"floor", 1, Math::Floor, Math::None, Math::None},    {"ceil", 1, Math::Ceil, Math::None, Math::None},
    {"trunc", 1, Math::Trunc, Math::None, Math::None},    {"rint", 1, Math::RoundEven, Math::None, Math::None},
    {"fract", 1, Math::Fract, Math::None, Math::None},    {"sign", 1, Math::FSign, Math::None, Math::None},
    {"step", 2, Math::Step, Math::None, Math::None},      {"smoothstep", 3, Math::SmoothStep, Math::None, Math::None},
};

// The numbers that <metal_math> defines, tables 6.5 and 6.6 of Metal's
// specification. Those with a value for float and half end in _F and _H.
struct NamedNumber {
    const char *name;
    double value;
};
const NamedNumber named_numbers[] = {
    {"M_E", 2.71828182845904523536},       {"M_LOG2E", 1.44269504088896340736},  {"M_LOG10E", 0.43429448190325182765}, {"M_LN2", 0.69314718055994530942},
    {"M_LN10", 2.30258509299404568402},    {"M_PI", 3.14159265358979323846},     {"M_PI_2", 1.57079632679489661923},   {"M_PI_4", 0.78539816339744830962},
    {"M_1_PI", 0.31830988618379067154},    {"M_2_PI", 0.63661977236758134308},   {"M_2_SQRTPI", 1.12837916709551257390}, {"M_SQRT2", 1.41421356237309504880},
    {"M_SQRT1_2", 0.70710678118654752440},
};
const NamedNumber limits[] = {{"MAXFLOAT", 3.40282346638528859812e38}, {"HUGE_VALF", INFINITY}, {"INFINITY", INFINITY}, {"NAN", NAN}, {"MAXHALF", 65504}, {"HUGE_VALH", INFINITY}};

// The same functions for vectors as a whole.
struct VectorCall {
    const char *name;
    size_t count;
    Math math;
    bool gives_scalar;
};
const VectorCall vector_calls[] = {
    {"length", 1, Math::Length, true},       {"distance", 2, Math::Distance, true}, {"normalize", 1, Math::Normalize, false},
    {"cross", 2, Math::Cross, false},        {"faceforward", 3, Math::FaceForward, false},
};

class FunctionCompiler {
  public:
    FunctionCompiler(const Source &from, const std::vector<Constant> *values) : source(from), constants(values) {}

    Compiled compile(const Function &function) {
        stage = function.stage == "kernel" ? Stage::Kernel : function.stage == "fragment" ? Stage::Fragment : Stage::Vertex;
        position = function.at;
        const uint32_t type = module.declare(Op::TypeFunction, {type_id(void_type())}), entry = module.next_id();
        Body main;
        body = &main;
        main.entry = &function;
        push_scope();
        if (stage == Stage::Kernel) enter_grid();
        inputs(function);
        outputs(function);
        statement(*function.body);
        if (!main.has_ended) {
            if (resolve(function.result)->kind != Type::Void) throw Failure(function.at, "control reaches the end of a function with a result");
            act(Op::Return);
        }
        finish_body(entry, type_id(void_type()), type, {});
        if (stage == Stage::Fragment) module.set_mode(Mode::OriginUpperLeft);
        Compiled result;
        result.code = module.finish(stage, entry, function.name);
        using Indium::FunctionType;
        reflection.functionType = stage == Stage::Kernel ? FunctionType::Kernel : stage == Stage::Fragment ? FunctionType::Fragment : FunctionType::Vertex;
        for (auto &binding : reflection.bindings) {
            // A texture that is never sampled is read through all of its levels.
            if (binding.type == Indium::BindingType::Texture && binding.textureAccessType == Indium::TextureAccessType::Sample && !sampled.count(binding.internalIndex)) {
                binding.textureAccessType = Indium::TextureAccessType::Fetch;
            }
        }
        result.reflection = std::move(reflection);
        result.needs_constants = needs_constants;
        return result;
    }

  private:
    const Source &source;
    const std::vector<Constant> *constants; // null for zeros
    bool needs_constants = false;
    Module module;
    Indium::FunctionReflection reflection;
    std::set<size_t> sampled; // the textures that are, by their binding
    size_t next_binding = 1;  // 0 is the block of addresses
    Stage stage = Stage::Vertex;
    Position position; // of the function that the GPU calls

    struct Body {
        const Function *entry = nullptr;
        TypeRef result;
        Words variables, prologue, code;
        bool has_ended = false;
        std::vector<std::map<std::string, Value>> scopes;
        std::map<std::string, Value> globals; // constant arrays and the like, made once for each function
        struct Target {
            uint32_t label;
            bool is_used;
        };
        std::vector<Target> breaks, continues;
    };
    Body *body = nullptr;
    std::map<std::string, TypeRef> template_types;
    std::map<std::string, TypeRef> structures;
    std::map<std::string, std::pair<uint32_t, TypeRef>> instances; // functions that have been compiled
    std::set<std::string> active; // functions and constants that are being compiled, to notice recursion

    struct Output {
        size_t member;
        TypeRef type; // of the variable
        uint32_t id;
    };
    std::vector<Output> output_variables;
    size_t colors = 0; // how many of them are colors

    // ---- Writing ----

    enum { MOST_WORDS = 1 << 24 };
    uint32_t emit(Op op, uint32_t type, Words operands) {
        // Such as a copy of a huge array, which is made one element at a time.
        if (body->code.size() > MOST_WORDS) throw Failure(position, "the function is too large for Idunn");
        const uint32_t id = module.next_id();
        operands.insert(operands.begin(), {type, id});
        append(body->code, op, operands);
        return id;
    }
    uint32_t emit(Op op, const TypeRef &type, Words operands) { return emit(op, type_id(type), std::move(operands)); }
    void act(Op op, const Words &operands = {}) {
        append(body->code, op, operands);
        if (op == Op::Return || op == Op::ReturnValue || op == Op::Kill || op == Op::Unreachable || op == Op::Branch || op == Op::BranchConditional ||
            op == Op::Switch) {
            body->has_ended = true;
        }
    }
    uint32_t math(Math function, const TypeRef &type, Words operands) {
        operands.insert(operands.begin(), {module.math_set(), static_cast<uint32_t>(function)});
        return emit(Op::ExtInst, type, operands);
    }
    void start(uint32_t label) {
        append(body->code, Op::Label, {label});
        body->has_ended = false;
    }
    bool branch(uint32_t label) {
        if (body->has_ended) return false;
        act(Op::Branch, {label});
        return true;
    }
    // The block after a construct, which may be out of reach.
    void merge(uint32_t label, bool is_reached) {
        start(label);
        if (!is_reached) act(Op::Unreachable);
    }
    void finish_body(uint32_t id, uint32_t result, uint32_t type, const Words &parameters) {
        append(module.functions, Op::Function, {result, id, 0, type});
        module.functions.insert(module.functions.end(), parameters.begin(), parameters.end());
        append(module.functions, Op::Label, {module.next_id()});
        for (const Words *part : {&body->variables, &body->prologue, &body->code}) module.functions.insert(module.functions.end(), part->begin(), part->end());
        append(module.functions, Op::FunctionEnd, {});
    }

    // ---- Types ----

    static TypeRef void_type() {
        static const TypeRef type = std::make_shared<Type>();
        return type;
    }

    TypeRef resolve(const TypeName &name) {
        TypeRef type = resolve_plain(name);
        if (!name.is_pointer) return type;
        if (name.space != "constant" && name.space != "device") throw Failure(name.at, "only pointers to buffers are supported by Idunn");
        return pointer_to(type, name.space == "device" && !name.is_const);
    }
    static TypeRef pointer_to(const TypeRef &element, bool is_writable) {
        auto type = std::make_shared<Type>();
        type->kind = Type::Pointer;
        type->element = element;
        type->is_writable = is_writable;
        return type;
    }
    TypeRef resolve_plain(const TypeName &name) {
        const auto own = template_types.find(name.name);
        if (own != template_types.end()) return own->second;
        const auto alias = source.aliases.find(name.name);
        if (alias != source.aliases.end()) {
            if (!active.insert(name.name).second) throw Failure(name.at, "the type '" + name.name + "' contains itself");
            const TypeRef type = resolve(alias->second);
            active.erase(name.name);
            return type;
        }
        if (source.structures.count(name.name)) return structure(name);
        if (name.name == "void") return void_type();
        if (name.name == "sampler") {
            auto type = std::make_shared<Type>();
            type->kind = Type::Sampler;
            return type;
        }
        if (name.name == "vec" || name.name == "matrix" || name.name == "array") return generic(name);
        if (name.name.rfind("texture", 0) == 0 || name.name.rfind("depth", 0) == 0) return texture(name);

        const bool is_packed = name.name.rfind("packed_", 0) == 0;
        const std::string text = is_packed ? name.name.substr(7) : name.name;
        static const std::map<std::string, Scalar> scalars = {
            {"bool", Scalar::Bool},     {"char", Scalar::Char},     {"uchar", Scalar::UChar},     {"short", Scalar::Short},     {"ushort", Scalar::UShort},
            {"int", Scalar::Int},       {"uint", Scalar::UInt},     {"half", Scalar::Half},       {"float", Scalar::Float},     {"int8_t", Scalar::Char},
            {"uint8_t", Scalar::UChar}, {"int16_t", Scalar::Short}, {"uint16_t", Scalar::UShort}, {"int32_t", Scalar::Int},     {"uint32_t", Scalar::UInt}};
        const auto exact = scalars.find(text);
        if (exact != scalars.end()) return number_type(exact->second);
        const size_t digit = text.find_first_of("234");
        const auto scalar = scalars.find(text.substr(0, digit));
        if (digit == std::string::npos || scalar == scalars.end()) throw Failure(name.at, "the type '" + name.name + "' is not supported here by Idunn");
        const uint32_t first = static_cast<uint32_t>(text[digit] - '0');
        if (digit + 1 == text.size()) return number_type(scalar->second, first, 1, is_packed);
        if (!is_real(scalar->second)) throw Failure(name.at, "unknown type name '" + name.name + "'");
        return number_type(scalar->second, static_cast<uint32_t>(text[digit + 2] - '0'), first);
    }
    TypeRef generic(const TypeName &name) {
        const auto number = [&](size_t i, unsigned long least, unsigned long most) {
            const unsigned long value = std::strtoul(name.arguments[i].name.c_str(), nullptr, 0);
            if (value < least || value > most) throw Failure(name.at, "invalid size of '" + name.name + "'");
            return static_cast<uint32_t>(value);
        };
        if (name.arguments.size() != (name.name == "matrix" ? 3 : 2)) throw Failure(name.at, "wrong number of template arguments for '" + name.name + "'");
        const TypeRef element = resolve(name.arguments[0]);
        if (name.name == "array") return array_of(element, number(1, 1, MOST_ELEMENTS), name.at);
        if (!element->is_scalar()) throw Failure(name.at, "'" + name.name + "' needs a scalar type");
        if (name.name == "vec") return number_type(element->scalar, number(1, 2, 4));
        const uint32_t columns = number(1, 2, 4), rows = number(2, 2, 4);
        if (!is_real(element->scalar)) throw Failure(name.at, "a matrix needs real numbers");
        return number_type(element->scalar, rows, columns);
    }
    enum { MOST_ELEMENTS = 1 << 16 };
    static TypeRef array_of(const TypeRef &element, uint32_t count, Position at) {
        const bool is_data = element->kind == Type::Number || element->kind == Type::Array || element->kind == Type::Struct;
        if (!is_data) throw Failure(at, "arrays of this type are not supported by Idunn");
        return with_element(Type::Array, element, count);
    }
    TypeRef with_sizes(TypeRef type, const std::vector<ExpressionRef> &sizes, const ExpressionRef &value, Position at) {
        for (size_t i = sizes.size(); i-- > 0;) {
            int64_t count;
            if (sizes[i]) {
                const auto known = evaluate(*sizes[i]);
                if (!known) throw Failure(sizes[i]->at, "the size of an array must be a constant");
                count = known->as_whole();
            } else {
                if (i || !value || value->kind != Expression::Braces) throw Failure(at, "an array needs a size");
                count = static_cast<int64_t>(value->operands.size());
            }
            if (count < 1 || count > MOST_ELEMENTS) throw Failure(at, "invalid size of an array");
            type = array_of(type, static_cast<uint32_t>(count), at);
        }
        return type;
    }
    TypeRef structure(const TypeName &name) {
        const auto found = structures.find(name.name);
        if (found != structures.end()) return found->second;
        if (!active.insert(name.name).second) throw Failure(name.at, "the structure '" + name.name + "' contains itself");
        auto type = std::make_shared<Type>();
        type->kind = Type::Struct;
        type->structure = &source.structures.at(name.name);
        for (const auto &member : type->structure->members) {
            const TypeRef part = with_sizes(resolve(member.type), member.sizes, nullptr, member.at);
            if (part->kind == Type::Texture || part->kind == Type::Sampler || part->kind == Type::Void) {
                throw Failure(member.at, "argument buffers are not supported by Idunn");
            }
            type->members.push_back(part);
        }
        active.erase(name.name);
        return structures[name.name] = type;
    }
    TypeRef texture(const TypeName &name) {
        auto type = std::make_shared<Type>();
        type->kind = Type::Texture;
        type->is_depth = name.name.rfind("depth", 0) == 0;
        const std::string shape = name.name.substr(type->is_depth ? 5 : 7);
        static const std::map<std::string, Type::Shape> shapes = {
            {"2d", Type::Plane}, {"2d_array", Type::Plane}, {"2d_ms", Type::Plane}, {"3d", Type::Volume}, {"cube", Type::Cube}};
        const auto found = shapes.find(shape);
        if (found == shapes.end()) throw Failure(name.at, "'" + name.name + "' is not supported by Idunn");
        type->shape = found->second;
        type->is_layered = shape == "2d_array";
        type->is_multisampled = shape == "2d_ms";
        if (name.arguments.empty()) throw Failure(name.at, "a texture needs the type of its colors");
        const TypeRef color = resolve(name.arguments[0]);
        if (!color->is_scalar() || color->scalar == Scalar::Bool) throw Failure(name.at, "invalid type of a texture's colors");
        type->scalar = color->scalar;
        const std::string access = name.arguments.size() > 1 ? name.arguments[1].name : "access::sample";
        if (access == "access::write" || access == "access::read_write") {
            type->access = access == "access::write" ? Type::Write : Type::ReadWrite;
            if (stage != Stage::Kernel) throw Failure(name.at, "only compute functions can write to textures in Idunn");
            if (type->is_depth || type->is_multisampled || type->shape == Type::Cube) throw Failure(name.at, "writing to '" + name.name + "' is not supported by Idunn");
        } else if (access != "access::sample" && access != "access::read") {
            throw Failure(name.at, "'" + access + "' is not supported by Idunn");
        }
        return type;
    }

    uint32_t scalar_id(Scalar scalar) {
        if (scalar == Scalar::Bool) return module.declare(Op::TypeBool, {});
        if (is_real(scalar)) return module.declare(Op::TypeFloat, {32});
        return module.declare(Op::TypeInt, {32, is_signed(scalar) ? 1u : 0u});
    }
    uint32_t vector_id(uint32_t scalar, uint32_t count) { return count == 1 ? scalar : module.declare(Op::TypeVector, {scalar, count}); }
    uint32_t type_id(const TypeRef &type) {
        switch (type->kind) {
        case Type::Void: return module.declare(Op::TypeVoid, {});
        case Type::Number: {
            const uint32_t column = vector_id(scalar_id(type->scalar), type->rows);
            return type->is_matrix() ? module.declare(Op::TypeMatrix, {column, type->columns}) : column;
        }
        case Type::Array: return module.declare(Op::TypeArray, {type_id(type->element), whole(type->count)});
        case Type::Struct: {
            Words members;
            for (const auto &member : type->members) members.push_back(type_id(member));
            return module.declare(Op::TypeStruct, members);
        }
        case Type::Pointer: return address_id();
        case Type::Sampler: return module.declare(Op::TypeSampler, {});
        case Type::Texture: return image_id(type);
        }
        return 0;
    }
    uint32_t image_id(const TypeRef &type) {
        const uint32_t dimension = type->shape == Type::Plane ? 1 : type->shape == Type::Volume ? 2 : 3;
        return module.declare(Op::TypeImage, {scalar_id(is_real(type->scalar) ? Scalar::Float : type->scalar), dimension, type->is_depth ? 1u : 2u,
                                              type->is_layered ? 1u : 0u, type->is_multisampled ? 1u : 0u, type->access == Type::Sample ? 1u : 2u, 0});
    }
    uint32_t address_id() {
        module.need(Capability::Int64);
        return module.declare(Op::TypeInt, {64, 0});
    }

    // ---- Constants ----

    uint32_t whole(uint32_t value) { return module.declare(Op::Constant, {value}, scalar_id(Scalar::UInt)); }
    uint32_t address_constant(uint64_t value) {
        return module.declare(Op::Constant, {static_cast<uint32_t>(value), static_cast<uint32_t>(value >> 32)}, address_id());
    }
    uint32_t real(double value) {
        const float number = static_cast<float>(value);
        uint32_t bits;
        std::memcpy(&bits, &number, sizeof bits);
        return module.declare(Op::Constant, {bits}, scalar_id(Scalar::Float));
    }
    static int64_t cut(int64_t value, Scalar scalar) {
        switch (scalar) {
        case Scalar::Bool: return value != 0;
        case Scalar::Char: return static_cast<int8_t>(value);
        case Scalar::UChar: return static_cast<uint8_t>(value);
        case Scalar::Short: return static_cast<int16_t>(value);
        case Scalar::UShort: return static_cast<uint16_t>(value);
        case Scalar::Int: return static_cast<int32_t>(value);
        default: return static_cast<uint32_t>(value);
        }
    }
    static Known convert(const Known &from, Scalar to) {
        Known result;
        result.scalar = to;
        if (to == Scalar::Bool) {
            result.whole = from.holds();
        } else if (is_real(to)) {
            result.real = static_cast<float>(from.as_real());
        } else {
            // Outside of its range a real number has no defined value, but must not harm us.
            const double number = from.as_real();
            result.whole = is_real(from.scalar) && !(std::fabs(number) < 1e18) ? 0 : cut(from.as_whole(), to);
        }
        return result;
    }
    Value constant(const Known &known) {
        const TypeRef type = number_type(known.scalar);
        if (known.scalar == Scalar::Bool) return result(type, module.declare(known.whole ? Op::ConstantTrue : Op::ConstantFalse, {}, type_id(type)));
        if (is_real(known.scalar)) return result(type, real(known.real));
        return result(type, module.declare(Op::Constant, {static_cast<uint32_t>(known.whole)}, type_id(type)));
    }
    Value number(Scalar scalar, double value) {
        Known known;
        known.scalar = Scalar::Float;
        known.real = value;
        return constant(convert(known, scalar));
    }
    Value zero(const TypeRef &type) { return result(type, module.declare(Op::ConstantNull, {}, type_id(type))); }

    static Scalar literal_type(const Expression &expression) {
        switch (expression.literal) {
        case Expression::IsUInt: return Scalar::UInt;
        case Expression::IsFloat: return Scalar::Float;
        case Expression::IsHalf: return Scalar::Half;
        case Expression::IsBool: return Scalar::Bool;
        default: return Scalar::Int;
        }
    }

    const Variable *global(const std::string &name) const {
        for (const auto &scope : body ? body->scopes : std::vector<std::map<std::string, Value>>()) {
            if (scope.count(name)) return nullptr;
        }
        const auto found = source.constants.find(name);
        return found == source.constants.end() ? nullptr : &found->second;
    }
    static const Attribute *attribute(const std::vector<Attribute> &attributes, const std::string &name) {
        for (const auto &each : attributes) {
            if (each.name == name) return &each;
        }
        return nullptr;
    }
    // The program's value for a function constant.
    const Constant *given(const Variable &variable, const Attribute &from) {
        needs_constants = true;
        if (!constants) return nullptr;
        const size_t index = static_cast<size_t>(need_known(from).as_whole());
        for (const Constant &each : *constants) {
            if (each.name.empty() ? each.index == index : each.name == variable.name) return &each;
        }
        return nullptr;
    }
    Known need_known(const Attribute &from) {
        const auto known = from.arguments.size() == 1 ? evaluate(*from.arguments[0]) : std::nullopt;
        if (!known) throw Failure(from.at, "'" + from.name + "' needs one constant");
        if (known->as_whole() < 0) throw Failure(from.at, "'" + from.name + "' needs a positive number");
        return *known;
    }
    static Known known_component(const Constant &constant, size_t index) {
        using Given = Indium::FunctionConstantType;
        static const std::map<Given, Scalar> scalars = {{Given::Bool, Scalar::Bool},   {Given::Char, Scalar::Char}, {Given::UChar, Scalar::UChar},
                                                        {Given::Short, Scalar::Short}, {Given::UShort, Scalar::UShort}, {Given::Int, Scalar::Int},
                                                        {Given::UInt, Scalar::UInt},   {Given::Half, Scalar::Half}, {Given::Float, Scalar::Float}};
        Known known;
        const auto scalar = scalars.find(constant.type);
        if (scalar == scalars.end() || index >= constant.bits.size()) return known;
        known.scalar = scalar->second;
        const uint64_t bits = constant.bits[index];
        if (known.scalar == Scalar::Float) {
            const uint32_t low = static_cast<uint32_t>(bits);
            float value;
            std::memcpy(&value, &low, sizeof value);
            known.real = value;
        } else if (known.scalar == Scalar::Half) {
            const int exponent = bits >> 10 & 31, fraction = bits & 1023;
            const double size = exponent == 31 ? (fraction ? NAN : INFINITY) : exponent ? std::ldexp(1024 + fraction, exponent - 25) : std::ldexp(fraction, -24);
            known.real = bits >> 15 & 1 ? -size : size;
        } else {
            known.whole = cut(static_cast<int64_t>(bits), known.scalar);
        }
        return known;
    }

    static std::optional<Known> named_number(const std::string &name) {
        Known known;
        for (const NamedNumber &each : limits) {
            if (name != each.name) continue;
            known.scalar = name == "MAXHALF" || name == "HUGE_VALH" ? Scalar::Half : Scalar::Float;
            known.real = each.value;
            return known;
        }
        const size_t end = name.size() < 2 ? 0 : name.size() - 2;
        const std::string suffix = name.substr(end);
        if (suffix != "_F" && suffix != "_H") return std::nullopt;
        for (const NamedNumber &each : named_numbers) {
            if (name.compare(0, end, each.name) != 0) continue;
            known.scalar = suffix == "_H" ? Scalar::Half : Scalar::Float;
            known.real = static_cast<float>(each.value);
            return known;
        }
        return std::nullopt;
    }

    // The value of an expression that needs no shader to run, if it is one.
    std::optional<Known> evaluate(const Expression &expression) {
        const auto operand = [&](size_t i) { return evaluate(*expression.operands[i]); };
        switch (expression.kind) {
        case Expression::Number: {
            Known known;
            known.scalar = literal_type(expression);
            known.whole = static_cast<int64_t>(expression.number);
            known.real = expression.real;
            return known;
        }
        case Expression::Name: {
            const Variable *variable = global(expression.text);
            if (!variable) return named_number(expression.text);
            if (!variable->sizes.empty()) return std::nullopt;
            const TypeRef type = resolve(variable->type);
            if (!type->is_scalar()) return std::nullopt;
            if (const Attribute *from = attribute(variable->attributes, "function_constant")) {
                const Constant *value = given(*variable, *from);
                if (!value && constants) throw Failure(expression.at, "the function constant '" + variable->name + "' has no value");
                return convert(value ? known_component(*value, 0) : Known(), type->scalar);
            }
            if (!variable->value || !active.insert(expression.text).second) return std::nullopt;
            auto known = evaluate(*variable->value);
            active.erase(expression.text);
            if (known) known = convert(*known, type->scalar);
            return known;
        }
        case Expression::Index: {
            // One number of a constant list.
            const Expression &list = *expression.operands[0];
            const Variable *variable = list.kind == Expression::Name ? global(list.text) : nullptr;
            if (!variable || variable->sizes.size() != 1 || !variable->value || variable->value->kind != Expression::Braces) return std::nullopt;
            const auto index = operand(1);
            const auto &items = variable->value->operands;
            const TypeRef type = resolve(variable->type);
            if (!index || index->as_whole() < 0 || index->as_whole() >= static_cast<int64_t>(items.size()) || !type->is_scalar()) return std::nullopt;
            const auto known = evaluate(*items[static_cast<size_t>(index->as_whole())]);
            return known ? std::optional<Known>(convert(*known, type->scalar)) : std::nullopt;
        }
        case Expression::Construct: {
            if (expression.operands.size() != 1 || expression.operands[0]->kind == Expression::Braces) return std::nullopt;
            const TypeRef type = resolve(expression.type);
            const auto known = type->is_scalar() ? operand(0) : std::nullopt;
            return known ? std::optional<Known>(convert(*known, type->scalar)) : std::nullopt;
        }
        case Expression::Call: {
            if (expression.text != "is_function_constant_defined" || expression.operands.size() != 1) return std::nullopt;
            const Variable *variable = global(expression.operands[0]->text);
            const Attribute *from = variable ? attribute(variable->attributes, "function_constant") : nullptr;
            if (!from) throw Failure(expression.at, "'is_function_constant_defined' needs a function constant");
            Known known;
            known.scalar = Scalar::Bool;
            known.whole = given(*variable, *from) != nullptr;
            return known;
        }
        case Expression::Choice: {
            const auto condition = operand(0);
            return condition ? operand(condition->holds() ? 1 : 2) : std::nullopt;
        }
        case Expression::Unary: {
            auto known = expression.text == "-" || expression.text == "+" || expression.text == "!" || expression.text == "~" ? operand(0) : std::nullopt;
            if (!known) return std::nullopt;
            if (expression.text == "!") return convert_bool(!known->holds());
            Known value = convert(*known, std::max(known->scalar, Scalar::Int));
            if (expression.text == "~" && is_real(value.scalar)) return std::nullopt;
            if (expression.text == "-") {
                value.real = -value.real;
                value.whole = cut(-value.whole, value.scalar);
            } else if (expression.text == "~") {
                value.whole = cut(~value.whole, value.scalar);
            }
            return value;
        }
        case Expression::Binary: return evaluate_binary(expression);
        default: return std::nullopt;
        }
    }
    static Known convert_bool(bool value) {
        Known known;
        known.scalar = Scalar::Bool;
        known.whole = value;
        return known;
    }
    std::optional<Known> evaluate_binary(const Expression &expression) {
        const std::string &symbol = expression.text;
        const auto first = evaluate(*expression.operands[0]);
        // The second one may only have a meaning if the first one allows it.
        if (first && symbol == "&&" && !first->holds()) return convert_bool(false);
        if (first && symbol == "||" && first->holds()) return convert_bool(true);
        const auto second = first ? evaluate(*expression.operands[1]) : std::nullopt;
        if (!second) return std::nullopt;
        if (symbol == "&&" || symbol == "||") return convert_bool(second->holds());
        const bool is_shift = symbol == "<<" || symbol == ">>";
        const Scalar scalar = std::max({first->scalar, is_shift ? Scalar::Int : second->scalar, Scalar::Int});
        const Known a = convert(*first, scalar), b = convert(*second, is_shift ? Scalar::Int : scalar);
        if (symbol == "==") return convert_bool(a.as_real() == b.as_real());
        if (symbol == "!=") return convert_bool(a.as_real() != b.as_real());
        if (symbol == "<") return convert_bool(a.as_real() < b.as_real());
        if (symbol == ">") return convert_bool(a.as_real() > b.as_real());
        if (symbol == "<=") return convert_bool(a.as_real() <= b.as_real());
        if (symbol == ">=") return convert_bool(a.as_real() >= b.as_real());
        Known value;
        value.scalar = scalar;
        if (is_real(scalar)) {
            if (symbol == "+") value.real = a.real + b.real;
            else if (symbol == "-") value.real = a.real - b.real;
            else if (symbol == "*") value.real = a.real * b.real;
            else if (symbol == "/") value.real = a.real / b.real;
            else return std::nullopt;
            value.real = static_cast<float>(value.real);
            return value;
        }
        if ((symbol == "/" || symbol == "%") && b.whole == 0) return std::nullopt;
        const uint64_t x = static_cast<uint64_t>(a.whole), y = static_cast<uint64_t>(b.whole);
        int64_t whole = 0;
        if (symbol == "+") whole = static_cast<int64_t>(x + y);
        else if (symbol == "-") whole = static_cast<int64_t>(x - y);
        else if (symbol == "*") whole = static_cast<int64_t>(x * y);
        else if (symbol == "/") whole = a.whole / b.whole;
        else if (symbol == "%") whole = a.whole % b.whole;
        else if (symbol == "&") whole = a.whole & b.whole;
        else if (symbol == "|") whole = a.whole | b.whole;
        else if (symbol == "^") whole = a.whole ^ b.whole;
        else if (symbol == "<<") whole = static_cast<int64_t>(x << (y & 31));
        else if (symbol == ">>") whole = a.whole >> (y & 31);
        else return std::nullopt;
        value.whole = cut(whole, scalar);
        return value;
    }

    // ---- Values and places ----

    static Value result(const TypeRef &type, uint32_t id) {
        Value value;
        value.type = type;
        value.id = id;
        return value;
    }
    void push_scope() { body->scopes.emplace_back(); }
    Value local(const TypeRef &type) {
        Value value;
        value.where = Value::Local;
        value.type = type;
        value.id = module.next_id();
        append(body->variables, Op::Variable, {module.pointer(Storage::Function, type_id(type)), value.id, static_cast<uint32_t>(Storage::Function)});
        return value;
    }
    static Value memory(const TypeRef &type, uint32_t address, bool is_writable) {
        Value value = result(type, address);
        value.where = Value::Memory;
        value.is_const = !is_writable;
        return value;
    }
    uint32_t local_pointer(const Value &value, const TypeRef &type) {
        if (value.path.empty()) return value.id;
        Words operands = {value.id};
        operands.insert(operands.end(), value.path.begin(), value.path.end());
        return emit(Op::AccessChain, module.pointer(Storage::Function, type_id(type)), operands);
    }
    uint32_t add_address(uint32_t address, uint64_t offset) { return offset ? emit(Op::IAdd, address_id(), {address, address_constant(offset)}) : address; }

    uint32_t load_words(uint32_t address, uint32_t type) {
        module.need(Capability::PhysicalStorageBufferAddresses);
        const uint32_t pointer = emit(Op::ConvertUToPtr, module.pointer(Storage::PhysicalStorageBuffer, type), {address});
        return emit(Op::Load, type, {pointer, 2 /* Aligned */, 4});
    }
    // Numbers of less than 32 bits come out of the word that they are in.
    uint32_t load_small(uint32_t address, Scalar scalar) {
        const uint32_t word = scalar_id(Scalar::UInt), wide = address_id();
        const uint32_t start = emit(Op::BitwiseAnd, wide, {address, address_constant(~uint64_t{3})});
        const uint32_t byte = emit(Op::UConvert, word, {emit(Op::BitwiseAnd, wide, {address, address_constant(3)})});
        const uint32_t shift = emit(Op::ShiftLeftLogical, word, {byte, whole(3)});
        const uint32_t bits = emit(Op::ShiftRightLogical, word, {load_words(start, word), shift});
        if (scalar == Scalar::Half) return emit(Op::CompositeExtract, scalar_id(Scalar::Float), {math(Math::UnpackHalf2x16, number_type(Scalar::Float, 2), {bits}), 0});
        if (scalar == Scalar::Bool) {
            const uint32_t low = emit(Op::BitwiseAnd, word, {bits, whole(255)});
            return emit(Op::INotEqual, scalar_id(Scalar::Bool), {low, whole(0)});
        }
        const uint32_t number = is_signed(scalar) ? emit(Op::Bitcast, scalar_id(scalar), {bits}) : bits;
        return narrow(number_type(scalar), number);
    }
    uint32_t load_memory(const TypeRef &type, uint32_t address) {
        Words parts;
        switch (type->kind) {
        case Type::Pointer: return load_address(address);
        case Type::Array:
            for (uint32_t i = 0; i < type->count; i++) parts.push_back(load_memory(type->element, add_address(address, i * stride_of(type->element))));
            break;
        case Type::Struct:
            for (size_t i = 0; i < type->members.size(); i++) parts.push_back(load_memory(type->members[i], add_address(address, offset_of(type, i))));
            break;
        default:
            if (type->is_matrix()) {
                const TypeRef column = column_of(type);
                for (uint32_t i = 0; i < type->columns; i++) parts.push_back(load_memory(column, add_address(address, i * stride_of(column))));
            } else if (size_of(type->scalar) == 4) {
                return load_words(address, type_id(type));
            } else {
                const uint32_t size = size_of(type->scalar);
                for (uint32_t i = 0; i < type->rows; i++) parts.push_back(load_small(add_address(address, i * size), type->scalar));
                if (parts.size() == 1) return parts[0];
            }
        }
        return emit(Op::CompositeConstruct, type, parts);
    }
    uint32_t load_address(uint32_t address) {
        // The two halves, because an address is only sure to be at a multiple of 4.
        return emit(Op::Bitcast, address_id(), {load_words(address, vector_id(scalar_id(Scalar::UInt), 2))});
    }

    void store_words(uint32_t address, uint32_t type, uint32_t id, uint32_t alignment) {
        module.need(Capability::PhysicalStorageBufferAddresses);
        act(Op::Store, {emit(Op::ConvertUToPtr, module.pointer(Storage::PhysicalStorageBuffer, type), {address}), id, 2 /* Aligned */, alignment});
    }
    // Byte by byte, so that the numbers beside it stay as they are.
    void store_small(uint32_t address, Scalar scalar, uint32_t id) {
        const uint32_t word = scalar_id(Scalar::UInt), byte = module.declare(Op::TypeInt, {8, 0});
        module.need(Capability::StorageBuffer8BitAccess);
        if (scalar == Scalar::Half) {
            id = math(Math::PackHalf2x16, number_type(Scalar::UInt), {emit(Op::CompositeConstruct, number_type(Scalar::Float, 2), {id, real(0)})});
        } else {
            id = convert_scalar(id, number_type(scalar), Scalar::UInt);
        }
        for (uint32_t i = 0; i < size_of(scalar); i++) {
            const uint32_t bits = i ? emit(Op::ShiftRightLogical, word, {id, whole(8 * i)}) : id;
            store_words(add_address(address, i), byte, emit(Op::UConvert, byte, {bits}), 1);
        }
    }
    void store_memory(const TypeRef &type, uint32_t address, uint32_t id) {
        const auto part = [&](const TypeRef &of, uint32_t index, uint64_t offset) {
            store_memory(of, add_address(address, offset), emit(Op::CompositeExtract, of, {id, index}));
        };
        if (type->kind == Type::Pointer) {
            const uint32_t halves = vector_id(scalar_id(Scalar::UInt), 2);
            store_words(address, halves, emit(Op::Bitcast, halves, {id}), 4);
        } else if (type->kind == Type::Array) {
            for (uint32_t i = 0; i < type->count; i++) part(type->element, i, i * stride_of(type->element));
        } else if (type->kind == Type::Struct) {
            for (uint32_t i = 0; i < type->members.size(); i++) part(type->members[i], i, offset_of(type, i));
        } else if (type->is_matrix()) {
            for (uint32_t i = 0; i < type->columns; i++) part(column_of(type), i, i * stride_of(column_of(type)));
        } else if (size_of(type->scalar) == 4) {
            store_words(address, type_id(type), id, 4);
        } else if (type->is_vector()) {
            for (uint32_t i = 0; i < type->rows; i++) part(number_type(type->scalar), i, i * size_of(type->scalar));
        } else {
            store_small(address, type->scalar, id);
        }
    }

    uint32_t pick(uint32_t vector, const TypeRef &type, const std::vector<uint32_t> &lanes) {
        if (lanes.size() == 1) return emit(Op::CompositeExtract, type, {vector, lanes[0]});
        Words operands = {vector, vector};
        operands.insert(operands.end(), lanes.begin(), lanes.end());
        return emit(Op::VectorShuffle, type, operands);
    }
    // The value itself, from wherever it is.
    Value load(const Value &value, Position at) {
        if (value.where == Value::Absent) throw Failure(at, "an argument is used that a function constant leaves out");
        if (value.where == Value::Result || value.where == Value::Resource) return value;
        const TypeRef &held = value.lanes.empty() ? value.type : value.whole;
        if (value.where == Value::Local) {
            const uint32_t all = emit(Op::Load, held, {local_pointer(value, held)});
            return result(value.type, value.lanes.empty() ? all : pick(all, value.type, value.lanes));
        }
        if (value.lanes.size() == 1) return result(value.type, load_memory(value.type, add_address(value.id, value.lanes[0] * size_of(value.type->scalar))));
        const uint32_t all = load_memory(held, value.id);
        return result(value.type, value.lanes.empty() ? all : pick(all, value.type, value.lanes));
    }
    void store(const Value &place, const Value &from, Position at) {
        if (place.where != Value::Local && place.where != Value::Memory) throw Failure(at, "expression is not assignable");
        if (place.is_const) throw Failure(at, "cannot assign to a constant");
        // Vulkan promises it in the other stages only with a feature.
        if (place.where == Value::Memory && stage != Stage::Kernel) throw Failure(at, "only compute functions can write to buffers in Idunn");
        const Value value = load(convert(from, place.type, at), at);
        if (place.where == Value::Memory && place.lanes.empty()) return store_memory(place.type, place.id, value.id);
        if (place.lanes.empty()) return act(Op::Store, {local_pointer(place, place.type), value.id});
        if (std::set<uint32_t>(place.lanes.begin(), place.lanes.end()).size() != place.lanes.size()) throw Failure(at, "a component is assigned twice");
        if (place.where == Value::Memory) {
            // One at a time, because another thread may write the others.
            const TypeRef one = number_type(place.type->scalar);
            for (uint32_t i = 0; i < place.lanes.size(); i++) {
                const uint32_t part = place.lanes.size() == 1 ? value.id : emit(Op::CompositeExtract, one, {value.id, i});
                store_memory(one, add_address(place.id, place.lanes[i] * size_of(one->scalar)), part);
            }
            return;
        }
        const uint32_t pointer = local_pointer(place, place.whole);
        if (place.lanes.size() == 1) {
            const uint32_t part = emit(Op::AccessChain, module.pointer(Storage::Function, type_id(place.type)), {pointer, whole(place.lanes[0])});
            return act(Op::Store, {part, value.id});
        }
        // The old vector, with the new components in their places.
        const uint32_t old = emit(Op::Load, place.whole, {pointer});
        Words operands = {old, value.id};
        for (uint32_t i = 0; i < place.whole->rows; i++) {
            const auto lane = std::find(place.lanes.begin(), place.lanes.end(), i);
            operands.push_back(lane == place.lanes.end() ? i : place.whole->rows + static_cast<uint32_t>(lane - place.lanes.begin()));
        }
        act(Op::Store, {pointer, emit(Op::VectorShuffle, place.whole, operands)});
    }
    // A place for a value that has none, to reach its parts by a number.
    Value spill(const Value &value, Position at) {
        if (value.where != Value::Result) return value;
        const Value place = local(value.type);
        store(place, value, at);
        return place;
    }

    // ---- Conversions ----

    // Cuts a number to the size that its type really has.
    uint32_t narrow(const TypeRef &type, uint32_t id) {
        const uint32_t size = size_of(type->scalar);
        if (size == 4 || is_real(type->scalar) || type->scalar == Scalar::Bool) return id;
        if (!is_signed(type->scalar)) return emit(Op::BitwiseAnd, type, {id, splat_word(type, size == 1 ? 0xff : 0xffff)});
        const uint32_t shift = splat_word(type, 32 - 8 * size);
        return emit(Op::ShiftRightArithmetic, type, {emit(Op::ShiftLeftLogical, type, {id, shift}), shift});
    }
    uint32_t splat_word(const TypeRef &type, uint32_t value) {
        const uint32_t id = module.declare(Op::Constant, {value}, scalar_id(type->scalar));
        return type->rows == 1 ? id : module.declare(Op::ConstantComposite, Words(type->rows, id), type_id(type));
    }
    uint32_t splat(uint32_t id, const TypeRef &type) { return type->rows == 1 ? id : emit(Op::CompositeConstruct, type, Words(type->rows, id)); }

    // Scalars and vectors with as many components as before.
    uint32_t convert_scalar(uint32_t id, const TypeRef &from, Scalar to) {
        const TypeRef type = number_type(to, from->rows);
        const Scalar scalar = from->scalar;
        if (scalar == to) return id;
        if (to == Scalar::Bool) return emit(is_real(scalar) ? Op::FUnordNotEqual : Op::INotEqual, type, {id, zero(from).id});
        if (scalar == Scalar::Bool) {
            const uint32_t one = is_real(to) ? real(1) : module.declare(Op::Constant, {1}, scalar_id(to));
            const uint32_t ones = from->rows == 1 ? one : module.declare(Op::ConstantComposite, Words(from->rows, one), type_id(type));
            return emit(Op::Select, type, {id, ones, zero(type).id});
        }
        if (is_real(to)) return is_real(scalar) ? id : emit(is_signed(scalar) ? Op::ConvertSToF : Op::ConvertUToF, type, {id});
        if (is_real(scalar)) return narrow(type, emit(is_signed(to) ? Op::ConvertFToS : Op::ConvertFToU, type, {id}));
        if (is_signed(scalar) != is_signed(to)) id = emit(Op::Bitcast, type, {id});
        return size_of(to) < size_of(scalar) || (size_of(to) == size_of(scalar) && size_of(to) < 4) ? narrow(type, id) : id;
    }
    static bool can_write(const TypeName &type) { return type.space == "device" && !type.is_const; }
    static bool loses_const(const Value &from, const TypeRef &to) {
        if (to->kind != Type::Pointer || !to->is_writable) return false;
        return from.type->kind == Type::Pointer ? !from.type->is_writable : from.is_const;
    }
    // As in C, an array is also a pointer to its first element.
    static bool becomes_pointer(const Value &from, const TypeRef &to) {
        return to->kind == Type::Pointer && from.type->kind == Type::Array && from.where == Value::Memory && is_same(from.type->element, to->element);
    }
    Value convert(const Value &from, const TypeRef &to, Position at) {
        if (loses_const(from, to)) throw Failure(at, "'" + name_of(from.type) + "' leads to memory that cannot be written");
        if (is_same(from.type, to)) return from;
        if (becomes_pointer(from, to)) return result(to, from.id);
        if (from.type->kind != Type::Number || to->kind != Type::Number || (from.type->is_matrix() != to->is_matrix()) ||
            (from.type->is_vector() && from.type->rows != to->rows) || (to->is_matrix() && from.type->columns != to->columns)) {
            throw Failure(at, "cannot convert '" + name_of(from.type) + "' to '" + name_of(to) + "'");
        }
        const Value value = load(from, at);
        // Matrices of half and float are alike in here.
        if (to->is_matrix()) return result(to, value.id);
        const uint32_t id = convert_scalar(value.id, value.type, to->scalar);
        return result(to, value.type->rows == to->rows ? id : splat(id, to));
    }
    Value condition(const Expression &expression) {
        const Value value = rvalue(expression);
        if (!value.type->is_scalar()) throw Failure(expression.at, "a condition must be one value, not '" + name_of(value.type) + "'");
        return convert(value, number_type(Scalar::Bool), expression.at);
    }

    // ---- Expressions ----

    Value rvalue(const Expression &expression) { return load(expression_value(expression), expression.at); }

    Value expression_value(const Expression &expression) {
        // Constants first, so that a shader without a part does not need its arguments.
        if (expression.kind != Expression::Number) {
            if (const auto known = evaluate(expression)) return constant(*known);
        }
        switch (expression.kind) {
        case Expression::Number: return constant(*evaluate(expression));
        case Expression::Name: return named(expression);
        case Expression::Unary: return unary(expression);
        case Expression::Postfix: {
            const Value place = expression_value(*expression.operands[0]), old = load(place, expression.at);
            store(place, arithmetic(expression.text.substr(1), old, number(Scalar::Int, 1), expression.at), expression.at);
            return old;
        }
        case Expression::Binary: return binary(expression);
        case Expression::Assign: return assign(expression);
        case Expression::Choice: return choice(expression);
        case Expression::Sequence: expression_value(*expression.operands[0]); return expression_value(*expression.operands[1]);
        case Expression::Call: return call(expression);
        case Expression::Method: return method(expression);
        case Expression::Member: return member(expression);
        case Expression::Index: return index(expression);
        case Expression::Construct: return construct(resolve(expression.type), expression.operands, expression.at);
        case Expression::Braces: break;
        }
        throw Failure(expression.at, "a list in braces is not allowed here");
    }

    Value named(const Expression &expression) {
        for (size_t i = body->scopes.size(); i-- > 0;) {
            const auto found = body->scopes[i].find(expression.text);
            if (found != body->scopes[i].end()) return found->second;
        }
        const Variable *variable = global(expression.text);
        if (!variable) throw Failure(expression.at, "use of undeclared identifier '" + expression.text + "'");
        const auto made = body->globals.find(expression.text);
        if (made != body->globals.end()) return made->second;
        const TypeRef type = with_sizes(resolve(variable->type), variable->sizes, variable->value, variable->at);
        if (type->kind == Type::Sampler) return body->globals[expression.text] = constant_sampler(*variable);
        if (!active.insert(expression.text).second) throw Failure(expression.at, "'" + expression.text + "' needs its own value");
        // It is made at the start of the function, where every use can reach it.
        std::swap(body->code, body->prologue);
        const bool had_ended = body->has_ended;
        body->has_ended = false;
        Value place = local(type);
        if (const Attribute *from = attribute(variable->attributes, "function_constant")) {
            const Constant *value = given(*variable, *from);
            if (!value && constants) throw Failure(expression.at, "the function constant '" + variable->name + "' has no value");
            Words parts;
            for (uint32_t i = 0; i < type->rows; i++) parts.push_back(constant(convert(value ? known_component(*value, i) : Known(), type->scalar)).id);
            store(place, result(type, emit(Op::CompositeConstruct, type, parts)), expression.at);
        } else {
            if (!variable->value) throw Failure(variable->at, "a constant needs a value");
            store(place, initial(type, *variable->value), variable->at);
        }
        body->has_ended = had_ended;
        std::swap(body->code, body->prologue);
        active.erase(expression.text);
        place.is_const = true;
        return body->globals[expression.text] = place;
    }

    Value unary(const Expression &expression) {
        const std::string &symbol = expression.text;
        const Expression &operand = *expression.operands[0];
        if (symbol == "&") {
            const Value place = expression_value(operand);
            if (place.where != Value::Memory || !place.lanes.empty()) throw Failure(expression.at, "only pointers to buffers are supported by Idunn");
            return result(pointer_to(place.type, !place.is_const), place.id);
        }
        if (symbol == "*") {
            const Value pointer = rvalue(operand);
            if (pointer.type->kind != Type::Pointer) throw Failure(expression.at, "'*' and '->' need a pointer");
            return memory(pointer.type->element, pointer.id, pointer.type->is_writable);
        }
        if (symbol == "++" || symbol == "--") {
            const Value place = expression_value(operand);
            store(place, arithmetic(symbol.substr(1), load(place, expression.at), number(Scalar::Int, 1), expression.at), expression.at);
            return place;
        }
        Value value = rvalue(operand);
        if (value.type->kind != Type::Number) throw Failure(expression.at, "'" + symbol + "' needs a number");
        if (symbol == "!") {
            const TypeRef type = number_type(Scalar::Bool, value.type->rows);
            return result(type, emit(Op::LogicalNot, type, {convert(value, type, expression.at).id}));
        }
        value = promote(value, expression.at);
        if (symbol == "+") return value;
        if (symbol == "-") return result(value.type, value.type->is_matrix() ? by_columns(value.type, {value.id}, [&](const TypeRef &column, const Words &ids) {
                                      return emit(Op::FNegate, column, ids);
                                  }) : narrow(value.type, emit(is_real(value.type->scalar) ? Op::FNegate : Op::SNegate, value.type, {value.id})));
        if (is_real(value.type->scalar)) throw Failure(expression.at, "'~' needs a whole number");
        return result(value.type, narrow(value.type, emit(Op::Not, value.type, {value.id})));
    }
    // As in C++, single small numbers become int before they are used.
    Value promote(const Value &value, Position at) {
        if (!value.type->is_scalar() || value.type->scalar >= Scalar::Int) return value;
        return convert(value, number_type(Scalar::Int), at);
    }

    uint32_t by_columns(const TypeRef &matrix, const Words &ids, const std::function<uint32_t(const TypeRef &, const Words &)> &each) {
        const TypeRef column = column_of(matrix);
        Words parts;
        for (uint32_t i = 0; i < matrix->columns; i++) {
            Words own;
            for (const uint32_t id : ids) own.push_back(emit(Op::CompositeExtract, column, {id, i}));
            parts.push_back(each(column, own));
        }
        return emit(Op::CompositeConstruct, matrix, parts);
    }

    // The type for two operands: a vector decides over a scalar.
    TypeRef common_type(const TypeRef &a, const TypeRef &b, Position at) {
        if (a->kind != Type::Number || b->kind != Type::Number || a->is_matrix() || b->is_matrix() || (a->rows > 1 && b->rows > 1 && a->rows != b->rows)) {
            throw Failure(at, "invalid operands ('" + name_of(a) + "' and '" + name_of(b) + "')");
        }
        if ((a->rows > 1) != (b->rows > 1)) return a->rows > 1 ? a : b;
        return number_type(std::max(a->scalar, b->scalar), a->rows);
    }

    Value binary(const Expression &expression) {
        const std::string &symbol = expression.text;
        if (symbol == "&&" || symbol == "||") {
            const TypeRef type = number_type(Scalar::Bool);
            const Value first = condition(*expression.operands[0]);
            if (is_simple(*expression.operands[1])) {
                return result(type, emit(symbol == "&&" ? Op::LogicalAnd : Op::LogicalOr, type, {first.id, condition(*expression.operands[1]).id}));
            }
            const Value place = local(type);
            store(place, first, expression.at);
            const uint32_t more = module.next_id(), end = module.next_id();
            act(Op::SelectionMerge, {end, 0});
            act(Op::BranchConditional, {first.id, symbol == "&&" ? more : end, symbol == "&&" ? end : more});
            start(more);
            store(place, condition(*expression.operands[1]), expression.at);
            branch(end);
            start(end);
            return load(place, expression.at);
        }
        const Value first = rvalue(*expression.operands[0]);
        return arithmetic(symbol, first, rvalue(*expression.operands[1]), expression.at);
    }

    Value arithmetic(const std::string &symbol, Value a, Value b, Position at) {
        if (a.type->kind == Type::Number && b.type->kind == Type::Number && (a.type->is_matrix() || b.type->is_matrix())) return matrix_arithmetic(symbol, a, b, at);
        if (symbol == "+" && b.type->kind == Type::Pointer) std::swap(a, b);
        if (a.type->kind == Type::Pointer && (symbol == "+" || symbol == "-") && b.type->is_scalar() && !is_real(b.type->scalar)) {
            return result(a.type, offset_address(a.id, b, stride_of(a.type->element), at, symbol == "+" ? Op::IAdd : Op::ISub));
        }
        if (symbol == "<<" || symbol == ">>") {
            a = promote(a, at);
            if (a.type->kind != Type::Number || is_real(a.type->scalar) || is_real(b.type->scalar)) throw Failure(at, "invalid operands to '" + symbol + "'");
            b = convert(b, number_type(a.type->scalar, a.type->rows), at);
            // Metal uses only the low bits of the distance.
            const uint32_t bits = size_of(a.type->scalar) == 4 ? 31 : 8 * size_of(a.type->scalar) - 1;
            const uint32_t distance = emit(Op::BitwiseAnd, a.type, {b.id, splat_word(a.type, bits)});
            const Op op = symbol == "<<" ? Op::ShiftLeftLogical : is_signed(a.type->scalar) ? Op::ShiftRightArithmetic : Op::ShiftRightLogical;
            return result(a.type, narrow(a.type, emit(op, a.type, {a.id, distance})));
        }
        // Reals, numbers with a sign and without, and bools.
        static const struct {
            const char *symbol;
            bool compares;
            Op real, with_sign, without_sign, logical;
        } operations[] = {
            {"+", false, Op::FAdd, Op::IAdd, Op::IAdd, Op::Unreachable},
            {"-", false, Op::FSub, Op::ISub, Op::ISub, Op::Unreachable},
            {"*", false, Op::FMul, Op::IMul, Op::IMul, Op::Unreachable},
            {"/", false, Op::FDiv, Op::SDiv, Op::UDiv, Op::Unreachable},
            {"%", false, Op::Unreachable, Op::SRem, Op::UMod, Op::Unreachable},
            {"&", false, Op::Unreachable, Op::BitwiseAnd, Op::BitwiseAnd, Op::LogicalAnd},
            {"|", false, Op::Unreachable, Op::BitwiseOr, Op::BitwiseOr, Op::LogicalOr},
            {"^", false, Op::Unreachable, Op::BitwiseXor, Op::BitwiseXor, Op::LogicalNotEqual},
            {"==", true, Op::FOrdEqual, Op::IEqual, Op::IEqual, Op::LogicalEqual},
            {"!=", true, Op::FUnordNotEqual, Op::INotEqual, Op::INotEqual, Op::LogicalNotEqual},
            {"<", true, Op::FOrdLessThan, Op::SLessThan, Op::ULessThan, Op::Unreachable},
            {">", true, Op::FOrdGreaterThan, Op::SGreaterThan, Op::UGreaterThan, Op::Unreachable},
            {"<=", true, Op::FOrdLessThanEqual, Op::SLessThanEqual, Op::ULessThanEqual, Op::Unreachable},
            {">=", true, Op::FOrdGreaterThanEqual, Op::SGreaterThanEqual, Op::UGreaterThanEqual, Op::Unreachable},
        };
        for (const auto &operation : operations) {
            if (symbol != operation.symbol) continue;
            TypeRef type = common_type(a.type, b.type, at);
            // Two bools can stay what they are only where that has a meaning.
            const bool stays = type->scalar == Scalar::Bool && operation.logical != Op::Unreachable && (type->rows > 1 || operation.compares);
            if (!stays && type->scalar < Scalar::Int && (type->rows == 1 || type->scalar == Scalar::Bool)) type = number_type(Scalar::Int, type->rows);
            a = convert(a, type, at);
            b = convert(b, type, at);
            const Op op = stays ? operation.logical : is_real(type->scalar) ? operation.real : is_signed(type->scalar) ? operation.with_sign : operation.without_sign;
            if (op == Op::Unreachable) throw Failure(at, "invalid operands to '" + symbol + "' ('" + name_of(a.type) + "')");
            if (operation.compares) return result(number_type(Scalar::Bool, type->rows), emit(op, number_type(Scalar::Bool, type->rows), {a.id, b.id}));
            return result(type, narrow(type, emit(op, type, {a.id, b.id})));
        }
        throw Failure(at, "unknown operator '" + symbol + "'");
    }
    Value matrix_arithmetic(const std::string &symbol, const Value &a, const Value &b, Position at) {
        const TypeRef &left = a.type, &right = b.type;
        if (symbol == "*") {
            if (left->is_matrix() && right->is_matrix() && left->columns == right->rows) {
                const TypeRef type = number_type(std::max(left->scalar, right->scalar), left->rows, right->columns);
                return result(type, emit(Op::MatrixTimesMatrix, type, {a.id, b.id}));
            }
            if (left->is_matrix() && right->is_vector() && left->columns == right->rows) {
                const TypeRef type = number_type(left->scalar, left->rows);
                return result(type, emit(Op::MatrixTimesVector, type, {a.id, convert(b, number_type(left->scalar, right->rows), at).id}));
            }
            if (left->is_vector() && right->is_matrix() && left->rows == right->rows) {
                const TypeRef type = number_type(right->scalar, right->columns);
                return result(type, emit(Op::VectorTimesMatrix, type, {convert(a, number_type(right->scalar, left->rows), at).id, b.id}));
            }
            if (left->is_scalar() || right->is_scalar()) {
                const Value &matrix = left->is_matrix() ? a : b, &factor = left->is_matrix() ? b : a;
                return result(matrix.type, emit(Op::MatrixTimesScalar, matrix.type, {matrix.id, convert(factor, number_type(matrix.type->scalar), at).id}));
            }
        } else if ((symbol == "+" || symbol == "-") && is_same(left, right)) {
            return result(left, by_columns(left, {a.id, b.id}, [&](const TypeRef &column, const Words &ids) { return emit(symbol == "+" ? Op::FAdd : Op::FSub, column, ids); }));
        }
        throw Failure(at, "invalid operands to '" + symbol + "' ('" + name_of(left) + "' and '" + name_of(right) + "')");
    }

    Value assign(const Expression &expression) {
        const Expression &to = *expression.operands[0], &from = *expression.operands[1];
        if (expression.text == "=") {
            // The value first, as Clang does it.
            if (from.kind == Expression::Braces) {
                const Value place = expression_value(to);
                store(place, initial(place.type, from), expression.at);
                return place;
            }
            const Value value = rvalue(from), place = expression_value(to);
            store(place, value, expression.at);
            return place;
        }
        const Value value = rvalue(from), place = expression_value(to);
        store(place, arithmetic(expression.text.substr(0, expression.text.size() - 1), load(place, expression.at), value, expression.at), expression.at);
        return place;
    }

    // Whether it does no harm to calculate this without need. Reading a buffer can: a
    // program may leave out one that its condition rules out.
    bool is_simple(const Expression &expression) const {
        switch (expression.kind) {
        case Expression::Name:
            for (size_t i = body->scopes.size(); i-- > 0;) {
                const auto found = body->scopes[i].find(expression.text);
                if (found != body->scopes[i].end()) return found->second.where != Value::Memory && found->second.type->kind != Type::Pointer;
            }
            break;
        case Expression::Assign:
        case Expression::Postfix:
        case Expression::Call:
        case Expression::Method:
        case Expression::Index:
        case Expression::Sequence: return false;
        case Expression::Unary:
            if (expression.text == "++" || expression.text == "--" || expression.text == "*") return false;
            break;
        default: break;
        }
        return std::all_of(expression.operands.begin(), expression.operands.end(), [this](const ExpressionRef &each) { return is_simple(*each); });
    }
    Value choice(const Expression &expression) {
        const Expression &first = *expression.operands[1], &second = *expression.operands[2];
        if (const auto known = evaluate(*expression.operands[0])) return rvalue(known->holds() ? first : second);
        const Value decision = condition(*expression.operands[0]);
        const auto type_for = [&](const Value &a, const Value &b) { return is_same(a.type, b.type) ? (a.type->is_writable ? b.type : a.type) : common_type(a.type, b.type, expression.at); };
        if (is_simple(first) && is_simple(second)) {
            Value a = rvalue(first), b = rvalue(second);
            const TypeRef type = type_for(a, b);
            a = convert(a, type, expression.at);
            b = convert(b, type, expression.at);
            // SPIR-V 1.4 and later choose whole values by one bool.
            return result(type, emit(Op::Select, type, {decision.id, a.id, b.id}));
        }
        // The type is known only after both sides, so each is written down for later.
        const uint32_t then = module.next_id(), other = module.next_id(), end = module.next_id();
        act(Op::SelectionMerge, {end, 0});
        act(Op::BranchConditional, {decision.id, then, other});
        Words before;
        std::swap(before, body->code);
        start(then);
        const Value a = rvalue(first);
        Words first_code;
        std::swap(first_code, body->code);
        start(other);
        const Value b = rvalue(second);
        Words second_code;
        std::swap(second_code, body->code);
        const TypeRef type = type_for(a, b);
        const Value place = local(type);
        body->code = std::move(before);
        body->code.insert(body->code.end(), first_code.begin(), first_code.end());
        store(place, a, expression.at);
        body->has_ended = false;
        branch(end);
        body->code.insert(body->code.end(), second_code.begin(), second_code.end());
        store(place, b, expression.at);
        body->has_ended = false;
        branch(end);
        start(end);
        return load(place, expression.at);
    }

    Value member(const Expression &expression) {
        Value from = expression_value(*expression.operands[0]);
        const std::string &name = expression.text;
        if (from.type->kind == Type::Struct) {
            const auto &members = from.type->structure->members;
            for (uint32_t i = 0; i < members.size(); i++) {
                if (members[i].name != name) continue;
                const TypeRef type = from.type->members[i];
                if (from.where == Value::Result) return result(type, emit(Op::CompositeExtract, type, {from.id, i}));
                if (from.where == Value::Memory) return memory(type, add_address(from.id, offset_of(from.type, i)), !from.is_const);
                from.path.push_back(whole(i));
                from.type = type;
                return from;
            }
            throw Failure(expression.at, "no member named '" + name + "' in '" + name_of(from.type) + "'");
        }
        if (!from.type->is_vector()) throw Failure(expression.at, "no member named '" + name + "' in '" + name_of(from.type) + "'");
        std::vector<uint32_t> lanes;
        for (const char *letters : {"xyzw", "rgba"}) {
            lanes.clear();
            for (const char c : name) {
                const char *found = std::strchr(letters, c);
                if (found) lanes.push_back(static_cast<uint32_t>(found - letters));
            }
            if (lanes.size() == name.size()) break;
        }
        const uint32_t rows = from.type->rows;
        if (lanes.size() != name.size() || lanes.size() > 4 || *std::max_element(lanes.begin(), lanes.end()) >= rows) {
            throw Failure(expression.at, "'" + name + "' names no components of '" + name_of(from.type) + "'");
        }
        const TypeRef type = number_type(from.type->scalar, static_cast<uint32_t>(lanes.size()));
        if (from.where == Value::Result) return result(type, pick(from.id, type, lanes));
        // Components of components are those of the vector.
        if (!from.lanes.empty()) {
            for (uint32_t &lane : lanes) lane = from.lanes[lane];
        } else {
            from.whole = from.type;
        }
        from.lanes = lanes;
        from.type = type;
        return from;
    }

    Value index(const Expression &expression) {
        Value from = expression_value(*expression.operands[0]);
        const auto known = evaluate(*expression.operands[1]);
        Value number = known ? constant(*known) : rvalue(*expression.operands[1]);
        if (!number.type->is_scalar() || is_real(number.type->scalar)) throw Failure(expression.at, "an index must be a whole number");
        if (from.type->kind == Type::Pointer) {
            from = load(from, expression.at);
            return memory(from.type->element, offset_address(from.id, number, stride_of(from.type->element), expression.at), from.type->is_writable);
        }
        TypeRef type;
        uint32_t count;
        if (from.type->kind == Type::Array) {
            type = from.type->element;
            count = from.type->count;
        } else if (from.type->is_matrix()) {
            type = column_of(from.type);
            count = from.type->columns;
        } else if (from.type->is_vector()) {
            type = number_type(from.type->scalar);
            count = from.type->rows;
        } else {
            throw Failure(expression.at, "'" + name_of(from.type) + "' has no parts with a number");
        }
        if (known && (known->as_whole() < 0 || known->as_whole() >= count)) throw Failure(expression.at, "the index is outside of '" + name_of(from.type) + "'");
        if (!from.lanes.empty()) from = load(from, expression.at);
        if (from.where == Value::Memory) {
            const uint64_t stride = from.type->is_vector() ? size_of(type->scalar) : stride_of(type);
            return memory(type, offset_address(from.id, number, stride, expression.at), !from.is_const);
        }
        if (from.where == Value::Result && known) return result(type, emit(Op::CompositeExtract, type, {from.id, static_cast<uint32_t>(known->as_whole())}));
        number = convert(number, number_type(Scalar::UInt), expression.at);
        if (from.where == Value::Result && from.type->is_vector()) return result(type, emit(Op::VectorExtractDynamic, type, {from.id, number.id}));
        from = spill(from, expression.at);
        from.path.push_back(number.id);
        from.type = type;
        return from;
    }
    uint32_t offset_address(uint32_t address, const Value &number, uint64_t stride, Position at, Op op = Op::IAdd) {
        // A negative number must keep its sign, so it is multiplied as one of 64 bits.
        const uint32_t wide = address_id();
        uint32_t index;
        if (is_signed(number.type->scalar)) {
            const uint32_t low = convert(number, number_type(Scalar::Int), at).id, uint = scalar_id(Scalar::UInt);
            const uint32_t high = emit(Op::ShiftRightArithmetic, number_type(Scalar::Int), {low, whole(31)});
            const uint32_t pair = emit(Op::CompositeConstruct, vector_id(uint, 2), {emit(Op::Bitcast, uint, {low}), emit(Op::Bitcast, uint, {high})});
            index = emit(Op::Bitcast, wide, {pair});
        } else {
            index = emit(Op::UConvert, wide, {convert(number, number_type(Scalar::UInt), at).id});
        }
        return emit(op, wide, {address, emit(Op::IMul, wide, {index, address_constant(stride)})});
    }

    // ---- Making values ----

    // The first value of a variable.
    Value initial(const TypeRef &type, const Expression &expression) {
        if (expression.kind != Expression::Braces) return convert(rvalue(expression), type, expression.at);
        const auto &items = expression.operands;
        if (items.empty()) return zero(type);
        if (type->kind == Type::Number) return construct(type, items, expression.at);
        if (type->kind != Type::Array && type->kind != Type::Struct) throw Failure(expression.at, "'" + name_of(type) + "' cannot be made from a list");
        const size_t count = type->kind == Type::Array ? type->count : type->members.size();
        if (items.size() > count) throw Failure(expression.at, "too many values for '" + name_of(type) + "'");
        Words parts(count);
        for (size_t i = 0; i < items.size(); i++) {
            size_t place = i;
            if (!expression.names.empty()) {
                if (type->kind != Type::Struct) throw Failure(expression.at, "only structures have members with names");
                const auto &members = type->structure->members;
                for (place = 0; place < count && members[place].name != expression.names[i];) place++;
                if (place == count) throw Failure(items[i]->at, "no member named '" + expression.names[i] + "' in '" + name_of(type) + "'");
            }
            const TypeRef part = type->kind == Type::Array ? type->element : type->members[place];
            parts[place] = load(initial(part, *items[i]), items[i]->at).id;
        }
        for (size_t i = 0; i < count; i++) {
            if (!parts[i]) parts[i] = zero(type->kind == Type::Array ? type->element : type->members[i]).id;
        }
        return result(type, emit(Op::CompositeConstruct, type, parts));
    }

    Value construct(const TypeRef &type, const std::vector<ExpressionRef> &operands, Position at) {
        if (operands.empty()) return zero(type);
        if (operands.size() == 1 && operands[0]->kind == Expression::Braces) return initial(type, *operands[0]);
        if (type->kind != Type::Number) {
            if (operands.size() == 1) return convert(rvalue(*operands[0]), type, at);
            throw Failure(at, "'" + name_of(type) + "' cannot be made this way");
        }
        std::vector<Value> values;
        for (const auto &operand : operands) values.push_back(rvalue(*operand));
        if (type->is_matrix()) return construct_matrix(type, values, at);
        if (values.size() == 1) return convert(values[0], type, at);
        // Scalars and vectors in a row.
        Words parts;
        uint32_t count = 0;
        for (const Value &value : values) {
            if (value.type->kind != Type::Number || value.type->is_matrix()) throw Failure(at, "a vector cannot be made from '" + name_of(value.type) + "'");
            parts.push_back(convert_scalar(value.id, value.type, type->scalar));
            count += value.type->rows;
        }
        if (count != type->rows) throw Failure(at, "'" + name_of(type) + "' needs " + std::to_string(type->rows) + " components, not " + std::to_string(count));
        return result(type, emit(Op::CompositeConstruct, type, parts));
    }
    Value construct_matrix(const TypeRef &type, const std::vector<Value> &values, Position at) {
        const TypeRef column = column_of(type), scalar = number_type(type->scalar);
        Words parts;
        if (values.size() == 1 && values[0].type->is_scalar()) {
            // The number is on the diagonal.
            const uint32_t number = convert(values[0], scalar, at).id, none = real(0);
            for (uint32_t i = 0; i < type->columns; i++) {
                Words rows(type->rows, none);
                if (i < type->rows) rows[i] = number;
                parts.push_back(emit(Op::CompositeConstruct, column, rows));
            }
        } else if (values.size() == 1) {
            return convert(values[0], type, at);
        } else if (values.size() == type->columns) {
            for (const Value &value : values) parts.push_back(convert(value, column, at).id);
        } else if (values.size() == size_t{type->columns} * type->rows) {
            for (uint32_t i = 0; i < type->columns; i++) {
                Words rows;
                for (uint32_t j = 0; j < type->rows; j++) rows.push_back(convert(values[i * type->rows + j], scalar, at).id);
                parts.push_back(emit(Op::CompositeConstruct, column, rows));
            }
        } else {
            throw Failure(at, "wrong number of values for '" + name_of(type) + "'");
        }
        return result(type, emit(Op::CompositeConstruct, type, parts));
    }

    // ---- Calls ----

    Value call(const Expression &expression) {
        const std::string &name = expression.text;
        std::vector<const Function *> own;
        for (const Function &function : source.functions) {
            if (function.name == name && function.parameters.size() == expression.operands.size()) own.push_back(&function);
        }
        if (!own.empty()) return call_own(expression, own);
        if (name == "discard_fragment") {
            if (stage != Stage::Fragment) throw Failure(expression.at, "'discard_fragment' is only for fragment functions");
            // Since Metal 2.3 the fragment goes on without a result, so that derivatives near
            // it stay right. That needs a feature that not every Vulkan driver has.
            act(Op::Kill);
            // What follows is never reached, but it needs a block.
            start(module.next_id());
            body->has_ended = false;
            return result(void_type(), 0);
        }
        std::vector<Value> values;
        for (const auto &operand : expression.operands) {
            values.push_back(rvalue(*operand));
            if (values.back().type->kind != Type::Number) throw Failure(operand->at, "'" + name + "' needs numbers");
        }
        if (name == "as_type") return reinterpret(resolve(expression.type), values, expression.at);
        const Value value = own_math(name, values, expression.at);
        if (!value.type) throw Failure(expression.at, "the function '" + name + "' is unknown or not supported by Idunn");
        return value;
    }

    TypeRef common_type(const std::vector<Value> &values, bool must_be_real, Position at) {
        TypeRef type = values[0].type;
        for (const Value &value : values) type = common_type(type, value.type, at);
        // Here a scalar can also decide, as in max(half3, float) of an engine's own.
        Scalar scalar = type->scalar;
        if (must_be_real && !is_real(scalar)) scalar = Scalar::Float;
        if (type->rows == 1 && scalar < Scalar::Int) scalar = Scalar::Int;
        return number_type(scalar, type->rows);
    }
    Value reinterpret(const TypeRef &type, const std::vector<Value> &values, Position at) {
        if (values.size() != 1 || type->kind != Type::Number || type->is_matrix() || values[0].type->is_matrix()) throw Failure(at, "invalid use of 'as_type'");
        const Value &value = values[0];
        const TypeRef &from = value.type;
        if (size_of(type->scalar) == 4 && size_of(from->scalar) == 4 && type->rows == from->rows) {
            const bool is_alike = type->scalar == from->scalar;
            return result(type, is_alike ? value.id : emit(Op::Bitcast, type, {value.id}));
        }
        const TypeRef word = number_type(Scalar::UInt);
        if (from->scalar == Scalar::Half && from->rows == 2 && type->is_scalar() && size_of(type->scalar) == 4) {
            const uint32_t bits = math(Math::PackHalf2x16, word, {value.id});
            return result(type, type->scalar == Scalar::UInt ? bits : emit(Op::Bitcast, type, {bits}));
        }
        if (type->scalar == Scalar::Half && type->rows == 2 && from->is_scalar() && size_of(from->scalar) == 4) {
            const uint32_t bits = from->scalar == Scalar::UInt ? value.id : emit(Op::Bitcast, word, {value.id});
            return result(type, math(Math::UnpackHalf2x16, type, {bits}));
        }
        throw Failure(at, "'as_type' from '" + name_of(from) + "' to '" + name_of(type) + "' is not supported by Idunn");
    }

    // Metal's own functions. A result without a type means that there is none of this name.
    Value own_math(const std::string &name, std::vector<Value> values, Position at) {
        const size_t count = values.size();
        const auto all_to = [&](const TypeRef &type) {
            Words ids;
            for (const Value &value : values) ids.push_back(convert(value, type, at).id);
            return ids;
        };
        const auto need = [&](size_t wanted) {
            if (count != wanted) throw Failure(at, "'" + name + "' needs " + std::to_string(wanted) + " arguments, not " + std::to_string(count));
        };
        for (const MathCall &each : math_calls) {
            if (name != each.name) continue;
            need(each.count);
            const TypeRef type = common_type(values, each.with_sign == Math::None, at);
            const Words ids = all_to(type);
            const Math function = is_real(type->scalar) ? each.real : is_signed(type->scalar) ? each.with_sign : each.without_sign;
            // Such as the absolute value of a number without a sign.
            return result(type, function == Math::None ? ids[0] : math(function, type, ids));
        }
        for (const VectorCall &each : vector_calls) {
            if (name != each.name) continue;
            need(each.count);
            const TypeRef type = common_type(values, true, at);
            if (each.math == Math::Cross && type->rows != 3) throw Failure(at, "'cross' needs vectors of three");
            const TypeRef given = each.gives_scalar ? number_type(type->scalar) : type;
            return result(given, math(each.math, given, all_to(type)));
        }
        if (name == "dot" || name == "length_squared" || name == "distance_squared") {
            need(name == "length_squared" ? 1 : 2);
            const TypeRef type = common_type(values, true, at), scalar = number_type(type->scalar);
            Words ids = all_to(type);
            if (name == "length_squared") ids.push_back(ids[0]);
            if (name == "distance_squared") ids = Words(2, emit(Op::FSub, type, ids));
            return result(scalar, emit(type->rows == 1 ? Op::FMul : Op::Dot, scalar, ids));
        }
        if (name == "reflect") {
            // Unlike SPIR-V's, it makes the surface's vector as long as 1 first (table 6.11).
            need(2);
            const TypeRef type = common_type(values, true, at);
            const Words ids = all_to(type);
            return result(type, math(Math::Reflect, type, {ids[0], math(Math::Normalize, type, {ids[1]})}));
        }
        if (name == "refract") {
            need(3);
            const Value ratio = convert(values[2], number_type(Scalar::Float), at);
            values.pop_back();
            const TypeRef type = common_type(values, true, at);
            Words ids = all_to(type);
            ids.push_back(ratio.id);
            return result(type, math(Math::Refract, type, ids));
        }
        if (name == "saturate") {
            need(1);
            const TypeRef type = common_type(values, true, at);
            return result(type, math(Math::NClamp, type, {all_to(type)[0], zero(type).id, convert(number(Scalar::Float, 1), type, at).id}));
        }
        if (name == "fmod" || name == "fdim" || name == "copysign") {
            need(2);
            const TypeRef type = common_type(values, true, at);
            const Words ids = all_to(type);
            if (name == "fmod") return result(type, emit(Op::FRem, type, ids));
            if (name == "fdim") return result(type, math(Math::NMax, type, {emit(Op::FSub, type, ids), zero(type).id}));
            const TypeRef words = number_type(Scalar::UInt, type->rows);
            const uint32_t size = emit(Op::BitwiseAnd, words, {emit(Op::Bitcast, words, {ids[0]}), splat_word(words, 0x7fffffff)});
            const uint32_t sign = emit(Op::BitwiseAnd, words, {emit(Op::Bitcast, words, {ids[1]}), splat_word(words, 0x80000000)});
            return result(type, emit(Op::Bitcast, type, {emit(Op::BitwiseOr, words, {size, sign})}));
        }
        if (name == "round") {
            // A half goes away from zero, which SPIR-V's own does not promise.
            need(1);
            const TypeRef type = common_type(values, true, at);
            const uint32_t id = all_to(type)[0], size = math(Math::FAbs, type, {id});
            const uint32_t rounded = math(Math::Floor, type, {emit(Op::FAdd, type, {size, convert(number(Scalar::Float, 0.5), type, at).id})});
            return own_math("copysign", {result(type, rounded), result(type, id)}, at);
        }
        if (name == "exp10" || name == "log10") {
            need(1);
            const TypeRef type = common_type(values, true, at);
            const uint32_t id = all_to(type)[0], factor = convert(number(Scalar::Float, name == "exp10" ? std::log2(10.0) : std::log10(2.0)), type, at).id;
            if (name == "exp10") return result(type, math(Math::Exp2, type, {emit(Op::FMul, type, {id, factor})}));
            return result(type, emit(Op::FMul, type, {math(Math::Log2, type, {id}), factor}));
        }
        if (name == "dfdx" || name == "dfdy" || name == "fwidth") {
            need(1);
            if (stage != Stage::Fragment) throw Failure(at, "'" + name + "' is only for fragment functions");
            const TypeRef type = common_type(values, true, at);
            // "A high precision partial derivative" (table 6.19).
            module.need(Capability::DerivativeControl);
            return result(type, emit(name == "dfdx" ? Op::DPdxFine : name == "dfdy" ? Op::DPdyFine : Op::FwidthFine, type, all_to(type)));
        }
        if (name == "any" || name == "all") {
            need(1);
            const TypeRef type = number_type(Scalar::Bool, values[0].type->rows), one = number_type(Scalar::Bool);
            const uint32_t id = all_to(type)[0];
            return result(one, type->rows == 1 ? id : emit(name == "any" ? Op::Any : Op::All, one, {id}));
        }
        if (name == "isnan" || name == "isinf") {
            need(1);
            const TypeRef type = number_type(Scalar::Bool, values[0].type->rows);
            return result(type, emit(name == "isnan" ? Op::IsNan : Op::IsInf, type, all_to(common_type(values, true, at))));
        }
        if (name == "select") {
            // The second one where the third one holds.
            need(3);
            const Value decision = values[2];
            values.pop_back();
            const TypeRef type = common_type(values, false, at);
            const Words ids = all_to(type);
            Value holds = decision;
            if (decision.type->scalar != Scalar::Bool) {
                // For whole numbers it is the highest bit.
                const TypeRef whole_type = number_type(Scalar::Int, decision.type->rows), bools = number_type(Scalar::Bool, decision.type->rows);
                holds = result(bools, emit(Op::SLessThan, bools, {convert(decision, whole_type, at).id, zero(whole_type).id}));
            }
            return result(type, emit(Op::Select, type, {convert(holds, number_type(Scalar::Bool, type->rows), at).id, ids[1], ids[0]}));
        }
        if (name == "popcount" || name == "reverse_bits") {
            need(1);
            const TypeRef type = common_type(values, false, at);
            if (is_real(type->scalar) || size_of(type->scalar) != 4) throw Failure(at, "'" + name + "' needs whole numbers of 32 bits");
            return result(type, emit(name == "popcount" ? Op::BitCount : Op::BitReverse, type, all_to(type)));
        }
        if ((name == "transpose" || name == "determinant") && count == 1 && values[0].type->is_matrix()) {
            const TypeRef &from = values[0].type;
            if (name == "transpose") {
                const TypeRef type = number_type(from->scalar, from->columns, from->rows);
                return result(type, emit(Op::Transpose, type, {values[0].id}));
            }
            if (from->rows != from->columns) throw Failure(at, "'determinant' needs a square matrix");
            return result(number_type(from->scalar), math(Math::Determinant, number_type(from->scalar), {values[0].id}));
        }
        return {};
    }

    // The program's own functions become functions of the module: one for each set of
    // types and resources that they are called with.
    Value call_own(const Expression &expression, const std::vector<const Function *> &candidates) {
        std::vector<Value> values;
        for (const auto &operand : expression.operands) values.push_back(expression_value(*operand));
        const Function *best = nullptr;
        std::map<std::string, TypeRef> best_types;
        int least = INT32_MAX;
        for (const Function *function : candidates) {
            std::map<std::string, TypeRef> types;
            const int cost = cost_of(*function, values, types);
            if (cost < least) {
                least = cost;
                best = function;
                best_types = types;
            }
        }
        if (!best) throw Failure(expression.at, "no matching function for call to '" + expression.text + "'");
        const Function &function = *best;
        if (!function.stage.empty()) throw Failure(expression.at, "'" + function.name + "' is called by the GPU only");

        std::swap(template_types, best_types);
        std::string key = std::to_string(best - source.functions.data());
        for (const auto &type : template_types) key += " " + name_of(type.second);
        std::vector<TypeRef> types;
        Words arguments;
        std::vector<std::pair<Value, Value>> copies; // back into the caller's variables
        for (size_t i = 0; i < values.size(); i++) {
            const Variable &parameter = function.parameters[i];
            const TypeRef type = with_sizes(resolve(parameter.type), parameter.sizes, nullptr, parameter.at);
            const Position at = expression.operands[i]->at;
            types.push_back(type);
            if (is_left_out(parameter)) {
                key += " -";
            } else if (type->kind == Type::Texture || type->kind == Type::Sampler) {
                if (values[i].where != Value::Resource || !is_same(type, values[i].type)) throw Failure(at, "this argument must be " + name_of(type));
                key += " r" + std::to_string(values[i].id);
            } else if (parameter.type.is_reference && values[i].where == Value::Memory && values[i].lanes.empty() && is_same(type, values[i].type)) {
                key += " m";
                arguments.push_back(values[i].id);
            } else if (parameter.type.is_reference) {
                if (!is_same(type, values[i].type)) throw Failure(at, "this argument must be '" + name_of(type) + "'");
                key += " v";
                const Value copy = local(type);
                store(copy, values[i], at);
                arguments.push_back(copy.id);
                if (!parameter.type.is_const) copies.emplace_back(values[i], copy);
            } else {
                arguments.push_back(load(convert(values[i], type, at), at).id);
            }
        }
        auto instance = instances.find(key);
        if (instance == instances.end()) instance = instances.emplace(key, compile_own(function, types, values, expression.at)).first;
        std::swap(template_types, best_types);
        const auto [id, type] = instance->second;
        Words operands = {id};
        operands.insert(operands.end(), arguments.begin(), arguments.end());
        const uint32_t given = emit(Op::FunctionCall, type, operands);
        for (const auto &[to, from] : copies) store(to, from, expression.at);
        return result(type, given);
    }
    // How many arguments must be converted. INT32_MAX if one cannot be.
    int cost_of(const Function &function, const std::vector<Value> &values, std::map<std::string, TypeRef> &types) {
        const std::set<std::string> names(function.template_types.begin(), function.template_types.end());
        for (size_t i = 0; i < values.size(); i++) {
            const TypeName &type = function.parameters[i].type;
            if (names.count(type.name) && !type.is_pointer && !types.count(type.name)) types[type.name] = values[i].type;
        }
        if (types.size() != names.size()) return INT32_MAX;
        std::swap(template_types, types);
        int cost = 0;
        for (size_t i = 0; i < values.size() && cost != INT32_MAX; i++) {
            const Variable &parameter = function.parameters[i];
            const TypeRef type = with_sizes(resolve(parameter.type), parameter.sizes, nullptr, parameter.at);
            const TypeRef &from = values[i].type;
            const bool drops_const = loses_const(values[i], type) || (parameter.type.is_reference && can_write(parameter.type) && values[i].is_const);
            if (!drops_const && (is_same(type, from) || becomes_pointer(values[i], type))) continue;
            const bool fits = type->kind == Type::Number && from->kind == Type::Number && !type->is_matrix() && !from->is_matrix() &&
                              (from->is_scalar() || from->rows == type->rows) && !parameter.type.is_reference;
            cost = fits ? cost + 1 : INT32_MAX;
        }
        std::swap(template_types, types);
        return cost;
    }
    std::pair<uint32_t, TypeRef> compile_own(const Function &function, const std::vector<TypeRef> &types, const std::vector<Value> &values, Position at) {
        if (!active.insert(function.name + "()").second) throw Failure(at, "recursion is not allowed: '" + function.name + "'");
        Body own;
        Body *const caller = body;
        body = &own;
        own.result = resolve(function.result);
        push_scope();
        Words parameters, signature = {type_id(own.result)};
        const auto add = [&](uint32_t type) {
            const uint32_t id = module.next_id();
            append(parameters, Op::FunctionParameter, {type, id});
            signature.push_back(type);
            return id;
        };
        for (size_t i = 0; i < types.size(); i++) {
            const Variable &parameter = function.parameters[i];
            Value value;
            if (is_left_out(parameter)) {
                value.where = Value::Absent;
                value.type = types[i];
            } else if (types[i]->kind == Type::Texture || types[i]->kind == Type::Sampler) {
                value = values[i];
            } else if (parameter.type.is_reference && values[i].where == Value::Memory && values[i].lanes.empty()) {
                value = memory(types[i], add(address_id()), can_write(parameter.type));
            } else if (parameter.type.is_reference) {
                value = result(types[i], add(module.pointer(Storage::Function, type_id(types[i]))));
                value.where = Value::Local;
                value.is_const = parameter.type.is_const;
            } else {
                value = local(types[i]);
                act(Op::Store, {value.id, add(type_id(types[i]))});
            }
            if (!parameter.name.empty()) own.scopes.back()[parameter.name] = value;
        }
        statement(*function.body);
        if (!own.has_ended) {
            if (own.result->kind != Type::Void) throw Failure(function.at, "control reaches the end of a function with a result");
            act(Op::Return);
        }
        const uint32_t id = module.next_id();
        finish_body(id, type_id(own.result), module.declare(Op::TypeFunction, signature), parameters);
        body = caller;
        active.erase(function.name + "()");
        return {id, own.result};
    }

    // ---- Textures ----

    Value method(const Expression &expression) {
        const Value object = expression_value(*expression.operands[0]);
        const std::string &name = expression.text;
        const Position at = expression.at;
        if (object.where == Value::Absent) throw Failure(at, "an argument is used that a function constant leaves out");
        if (object.type->kind != Type::Texture) throw Failure(at, "'" + name_of(object.type) + "' has no function '" + name + "'");
        if (name == "sample" || name == "sample_compare") return sample(expression, object);
        const TypeRef &type = object.type;
        const uint32_t image = emit(Op::Load, type, {object.id});
        const auto &operands = expression.operands;
        if (name == "read" || name == "write") {
            const bool writes = name == "write", is_storage = type->access != Type::Sample;
            if (type->shape == Type::Cube) throw Failure(at, "reading a cube texture is not supported by Idunn");
            if (writes ? !is_storage : type->access == Type::Write) throw Failure(at, "this texture has no function '" + name + "'");
            const uint32_t dimensions = type->shape == Type::Volume ? 3 : 2;
            size_t next = 1;
            const auto take = [&](const TypeRef &as) {
                if (next >= operands.size()) throw Failure(at, "too few arguments for '" + name + "'");
                const Expression &operand = *operands[next++];
                return convert(rvalue(operand), as, operand.at).id;
            };
            const TypeRef one = number_type(Scalar::Int);
            uint32_t texel = writes ? take(texel_type(type)) : 0;
            uint32_t place = take(number_type(Scalar::Int, dimensions));
            if (type->is_layered) place = emit(Op::CompositeConstruct, number_type(Scalar::Int, 3), {place, take(one)});
            if (is_storage) {
                // Vulkan's view for this has one level.
                const auto level = next < operands.size() ? evaluate(*operands[next++]) : std::optional<Known>(Known());
                if (!level || level->holds()) throw Failure(at, "only the first level of a texture that is written is supported by Idunn");
            }
            const uint32_t level = is_storage ? 0 : next < operands.size() ? take(one) : constant(Known()).id;
            if (next != operands.size()) throw Failure(at, "too many arguments for '" + name + "'");
            if (writes) {
                module.need(Capability::StorageImageWriteWithoutFormat);
                if (is_real(type->scalar)) texel = as_stored(object, texel);
                act(Op::ImageWrite, {image, place, texel});
                return result(void_type(), 0);
            }
            if (is_storage) {
                module.need(Capability::StorageImageReadWithoutFormat);
                return color(type, emit(Op::ImageRead, texel_type(type), {image, place}));
            }
            return color(type, emit(Op::ImageFetch, texel_type(type), {image, place, type->is_multisampled ? 0x40u /* Sample */ : 2u /* Lod */, level}));
        }
        if (name == "get_width" || name == "get_height" || name == "get_depth") {
            if (type->is_multisampled || (name == "get_depth" && type->shape != Type::Volume)) throw Failure(at, "'" + name + "' is not supported here by Idunn");
            module.need(Capability::ImageQuery);
            const uint32_t count = type->shape == Type::Volume || type->is_layered ? 3 : 2;
            const Value level = operands.size() > 1 ? convert(rvalue(*operands[1]), number_type(Scalar::Int), at) : constant(Known());
            const TypeRef all = number_type(Scalar::UInt, count);
            const bool is_storage = type->access != Type::Sample;
            const uint32_t sizes = is_storage ? emit(Op::ImageQuerySize, all, {image}) : emit(Op::ImageQuerySizeLod, all, {image, level.id});
            const TypeRef word = number_type(Scalar::UInt);
            return result(word, emit(Op::CompositeExtract, word, {sizes, name == "get_width" ? 0u : name == "get_height" ? 1u : 2u}));
        }
        throw Failure(at, "the texture function '" + name + "' is not supported by Idunn");
    }
    // Metal encodes what goes to an sRGB texture, but Vulkan writes the bytes as they are. Indium
    // tells for each texture whether it is one (FunctionReflection::TextureFlags).
    uint32_t as_stored(const Value &texture, uint32_t id) {
        size_t index = 0;
        for (const auto &binding : reflection.bindings) {
            if (binding.type == Indium::BindingType::Texture && binding.internalIndex == texture.binding) index = binding.index;
        }
        const TypeRef word = number_type(Scalar::UInt), bools = number_type(Scalar::Bool, 4), colors = number_type(Scalar::Float, 4);
        if (!texture_flags) {
            const uint32_t mask = type_id(number_type(Scalar::UInt, 4));
            texture_flags = module.variable(Storage::PushConstant, module.block({mask, mask}, {0, 16}));
            reflection.textureFlags = Indium::FunctionReflection::TextureFlags{0, 32, 0, 16};
        }
        const uint32_t part = emit(Op::AccessChain, module.pointer(Storage::PushConstant, type_id(word)), {texture_flags, whole(1), whole(static_cast<uint32_t>(index / 32))});
        const uint32_t bit = emit(Op::BitwiseAnd, word, {emit(Op::Load, word, {part}), whole(1u << index % 32)});
        const uint32_t is_encoded = emit(Op::CompositeConstruct, bools, Words(4, emit(Op::INotEqual, number_type(Scalar::Bool), {bit, whole(0)})));
        // Section 8.7.7.
        const auto real_number = [&](double value) { return number(Scalar::Float, value); };
        const Value all = own_math("saturate", {result(colors, id)}, position);
        const Value low = arithmetic("*", all, real_number(12.92), position);
        const Value curve = own_math("powr", {own_math("max", {all, real_number(0.0031308)}, position), real_number(1 / 2.4)}, position);
        const Value high = arithmetic("-", arithmetic("*", curve, real_number(1.055), position), real_number(0.055), position);
        const Value encoded = own_math("select", {high, low, arithmetic("<=", all, real_number(0.0031308), position)}, position);
        const uint32_t with_alpha = emit(Op::VectorShuffle, colors, {encoded.id, id, 0, 1, 2, 7});
        return emit(Op::Select, colors, {is_encoded, with_alpha, id});
    }
    uint32_t texture_flags = 0;

    static TypeRef texel_type(const TypeRef &texture) { return number_type(texture->scalar, 4); }
    // Depth textures give one number.
    Value color(const TypeRef &texture, uint32_t id) {
        const TypeRef type = texel_type(texture);
        const Value all = result(type, narrow(type, id));
        if (!texture->is_depth) return all;
        const TypeRef one = number_type(texture->scalar);
        return result(one, emit(Op::CompositeExtract, one, {all.id, 0}));
    }

    Value sample(const Expression &expression, const Value &object) {
        const TypeRef &type = object.type;
        const Position at = expression.at;
        const bool compares = expression.text == "sample_compare";
        if (type->is_multisampled || type->access != Type::Sample || (compares && !type->is_depth)) throw Failure(at, "this texture has no function '" + expression.text + "'");
        std::vector<ExpressionRef> operands(expression.operands.begin() + 1, expression.operands.end());
        const auto take = [&]() -> const Expression & {
            if (operands.empty()) throw Failure(at, "too few arguments for '" + expression.text + "'");
            const ExpressionRef first = operands.front();
            operands.erase(operands.begin());
            return *first; // the tree keeps it
        };
        const Expression &sampler_operand = take();
        const Value sampler = expression_value(sampler_operand);
        if (sampler.where != Value::Resource || sampler.type->kind != Type::Sampler) throw Failure(sampler_operand.at, "expected a sampler");
        const uint32_t dimensions = type->shape == Type::Plane ? 2 : 3;
        const TypeRef one = number_type(Scalar::Float), coordinates = number_type(Scalar::Float, dimensions);
        uint32_t place = convert(rvalue(take()), coordinates, at).id;
        if (type->is_layered) place = emit(Op::CompositeConstruct, number_type(Scalar::Float, 3), {place, convert(rvalue(take()), one, at).id});
        const uint32_t reference = compares ? convert(rvalue(take()), one, at).id : 0;

        // Without a level the GPU finds it from the neighbors, which only fragments have.
        uint32_t mask = 0;
        Words options;
        bool is_explicit = stage != Stage::Fragment;
        if (!operands.empty() && operands[0]->kind == Expression::Call) {
            const Expression &option = take();
            const size_t wanted = option.text.rfind("gradient", 0) == 0 ? 2 : 1;
            if (option.operands.size() != wanted) throw Failure(option.at, "wrong number of arguments for '" + option.text + "'");
            if (option.text == "level") {
                mask = 2;
                is_explicit = true;
                options = {convert(rvalue(*option.operands[0]), one, option.at).id};
            } else if (option.text == "bias" && stage == Stage::Fragment) {
                mask = 1;
                options = {convert(rvalue(*option.operands[0]), one, option.at).id};
            } else if (option.text == (type->shape == Type::Plane ? "gradient2d" : type->shape == Type::Volume ? "gradient3d" : "gradientcube")) {
                mask = 4;
                is_explicit = true;
                for (const auto &operand : option.operands) options.push_back(convert(rvalue(*operand), coordinates, option.at).id);
            } else {
                throw Failure(option.at, "'" + option.text + "' is not supported here by Idunn");
            }
        }
        if (is_explicit && !mask) {
            mask = 2;
            options = {real(0)};
        }
        if (!operands.empty()) {
            const Expression &offset = take();
            const TypeRef offsets = number_type(Scalar::Int, dimensions);
            Words parts;
            const auto &items = offset.operands;
            for (uint32_t i = 0; i < dimensions; i++) {
                const auto known = offset.kind == Expression::Construct && (items.size() == 1 || items.size() == dimensions)
                                       ? evaluate(*items[items.size() == 1 ? 0 : i])
                                       : std::nullopt;
                if (!known) throw Failure(offset.at, "only constant offsets are supported by Idunn");
                parts.push_back(constant(convert(*known, Scalar::Int)).id);
            }
            mask |= 8;
            options.push_back(module.declare(Op::ConstantComposite, parts, type_id(offsets)));
        }
        if (!operands.empty()) throw Failure(operands[0]->at, "too many arguments for '" + expression.text + "'");

        sampled.insert(object.binding);
        const uint32_t image_type = type_id(type), both_type = module.declare(Op::TypeSampledImage, {image_type});
        const uint32_t both = emit(Op::SampledImage, both_type, {emit(Op::Load, image_type, {object.id}), emit(Op::Load, sampler.type, {sampler.id})});
        Words all = {both, place};
        if (compares) all.push_back(reference);
        if (mask) {
            all.push_back(mask);
            all.insert(all.end(), options.begin(), options.end());
        }
        if (!compares) return color(type, emit(is_explicit ? Op::ImageSampleExplicitLod : Op::ImageSampleImplicitLod, texel_type(type), all));
        const TypeRef given = number_type(type->scalar);
        return result(given, emit(is_explicit ? Op::ImageSampleDrefExplicitLod : Op::ImageSampleDrefImplicitLod, given, all));
    }

    uint32_t resource(const TypeRef &type, Indium::BindingDescriptor binding, Value &value) {
        const uint32_t id = module.variable(Storage::UniformConstant, type_id(type));
        const size_t number = next_binding++;
        module.decorate(id, Decoration::DescriptorSet, {stage == Stage::Fragment ? 1u : 0u});
        module.decorate(id, Decoration::Binding, {static_cast<uint32_t>(number)});
        binding.internalIndex = number;
        reflection.bindings.push_back(binding);
        value.where = Value::Resource;
        value.type = type;
        value.id = id;
        value.binding = number;
        return id;
    }

    // constexpr sampler s(filter::linear, address::repeat);
    Value constant_sampler(const Variable &variable) {
        using State = Indium::EmbeddedSamplerDescriptor;
        State state;
        state.lodMax = 1000; // Metal's default has no limit
        static const std::map<std::string, State::AddressMode> modes = {{"clamp_to_zero", State::AddressMode::ClampToZero},
                                                                       {"clamp_to_edge", State::AddressMode::ClampToEdge},
                                                                       {"repeat", State::AddressMode::Repeat},
                                                                       {"mirrored_repeat", State::AddressMode::MirrorRepeat}};
        static const std::map<std::string, State::CompareFunction> functions = {
            {"never", State::CompareFunction::Never},     {"less", State::CompareFunction::Less},       {"less_equal", State::CompareFunction::LessEqual},
            {"greater", State::CompareFunction::Greater}, {"equal", State::CompareFunction::Equal},     {"greater_equal", State::CompareFunction::GreaterEqual},
            {"always", State::CompareFunction::Always},   {"not_equal", State::CompareFunction::NotEqual}};
        std::vector<ExpressionRef> operands;
        if (variable.value) operands = variable.value->operands;
        if (operands.size() == 1 && operands[0]->kind == Expression::Braces) operands = std::vector<ExpressionRef>(operands[0]->operands);
        for (const auto &operand : operands) {
            const std::string &text = operand->text;
            const size_t split = text.find("::");
            const std::string kind = text.substr(0, split), name = split == std::string::npos ? "" : text.substr(split + 2);
            const bool is_linear = name == "linear", is_nearest = name == "nearest";
            const auto mode = modes.find(name);
            const auto function = functions.find(name);
            if (kind == "coord" && (name == "normalized" || name == "pixel")) {
                state.usesNormalizedCoordinates = name == "normalized";
            } else if ((kind == "address" || kind == "s_address" || kind == "t_address" || kind == "r_address") && mode != modes.end()) {
                if (kind == "address" || kind == "s_address") state.widthAddressMode = mode->second;
                if (kind == "address" || kind == "t_address") state.heightAddressMode = mode->second;
                if (kind == "address" || kind == "r_address") state.depthAddressMode = mode->second;
            } else if ((kind == "filter" || kind == "min_filter" || kind == "mag_filter") && (is_linear || is_nearest)) {
                const auto filter = is_linear ? State::Filter::Linear : State::Filter::Nearest;
                if (kind != "mag_filter") state.minificationFilter = filter;
                if (kind != "min_filter") state.magnificationFilter = filter;
            } else if (kind == "mip_filter" && (is_linear || is_nearest || name == "none")) {
                state.mipmapFilter = is_linear ? State::MipFilter::Linear : is_nearest ? State::MipFilter::Nearest : State::MipFilter::None;
            } else if (kind == "compare_func" && function != functions.end()) {
                state.compareFunction = function->second;
            } else {
                throw Failure(operand->at, "'" + text + "' is not supported in a sampler by Idunn");
            }
        }
        Indium::BindingDescriptor binding;
        binding.type = Indium::BindingType::Sampler;
        binding.index = SIZE_MAX;
        binding.embeddedSamplerIndex = reflection.embeddedSamplers.size();
        reflection.embeddedSamplers.push_back(state);
        Value value;
        auto type = std::make_shared<Type>();
        type->kind = Type::Sampler;
        // A sampler of this name is made once for the whole module.
        const auto made = constant_samplers.find(&variable);
        if (made != constant_samplers.end()) {
            reflection.embeddedSamplers.pop_back();
            return made->second;
        }
        resource(type, binding, value);
        return constant_samplers[&variable] = value;
    }
    std::map<const Variable *, Value> constant_samplers;

    // ---- What goes in and out ----

    static bool is_interpolation(const std::string &name) {
        return name == "flat" || name == "center_perspective" || name == "center_no_perspective" || name == "centroid_perspective" || name == "centroid_no_perspective";
    }
    // The name by which the two stages find each other's values, and the type.
    void add_varying(const Variable &variable, const TypeRef &type, uint32_t id, bool is_input) {
        if (type->kind != Type::Number || type->is_matrix() || type->scalar == Scalar::Bool) {
            throw Failure(variable.at, "'" + name_of(type) + "' between a vertex and a fragment function is not supported by Idunn");
        }
        const Attribute *user = attribute(variable.attributes, "user");
        std::string name = variable.name;
        if (user) {
            if (user->arguments.size() != 1 || user->arguments[0]->kind != Expression::Name) throw Failure(user->at, "'user' needs one name");
            name = user->arguments[0]->text;
        }
        const uint32_t location = static_cast<uint32_t>(reflection.stageInterface.size());
        reflection.stageInterface.push_back({name, name_of(type), location});
        module.decorate(id, Decoration::Location, {location});
        if (!is_input) return;
        bool is_flat = !is_real(type->scalar);
        for (const auto &each : variable.attributes) {
            is_flat |= each.name == "flat";
            if (each.name == "center_no_perspective" || each.name == "centroid_no_perspective") module.decorate(id, Decoration::NoPerspective);
            if (each.name == "centroid_perspective" || each.name == "centroid_no_perspective") module.decorate(id, Decoration::Centroid);
        }
        if (is_flat) module.decorate(id, Decoration::Flat);
    }
    // What the GPU itself gives. Vulkan allows one variable for each.
    Value built_in_value(BuiltIn kind, const TypeRef &type) {
        uint32_t &id = built_in_variables[kind];
        if (!id) {
            id = module.variable(Storage::Input, type_id(type));
            module.decorate(id, Decoration::BuiltIn, {static_cast<uint32_t>(kind)});
        }
        return result(type, emit(Op::Load, type, {id}));
    }
    std::map<BuiltIn, uint32_t> built_in_variables;

    // The sizes of a threadgroup and of the grid. The grid is the largest number if there are
    // only whole threadgroups.
    uint32_t group_size = 0, grid_size = 0;
    static TypeRef grid_type() { return number_type(Scalar::UInt, 3); }

    // Vulkan starts whole threadgroups. The threads outside of the grid end at once.
    void enter_grid() {
        const uint32_t word = scalar_id(Scalar::UInt);
        Words group, grid;
        for (uint32_t i = 0; i < 3; i++) group.push_back(module.late_constant(word, i, 1));
        for (uint32_t i = 0; i < 3; i++) grid.push_back(module.late_constant(word, 3 + i, UINT32_MAX));
        module.set_group_size(group);
        reflection.gridSizeSpecializationIDs = {3, 4, 5};
        group_size = emit(Op::CompositeConstruct, grid_type(), group);
        grid_size = emit(Op::CompositeConstruct, grid_type(), grid);
        const TypeRef bools = number_type(Scalar::Bool, 3);
        const uint32_t below = emit(Op::ULessThan, bools, {built_in_value(BuiltIn::GlobalInvocationId, grid_type()).id, grid_size});
        const uint32_t inside = module.next_id(), outside = module.next_id();
        const uint32_t is_inside = emit(Op::All, number_type(Scalar::Bool), {below});
        act(Op::SelectionMerge, {inside, 0});
        act(Op::BranchConditional, {is_inside, inside, outside});
        start(outside);
        act(Op::Return);
        start(inside);
    }
    // A value without a type if this is no name of a size.
    Value size_in_grid(const std::string &name) {
        const TypeRef type = grid_type();
        if (name == "dispatch_threads_per_threadgroup") return result(type, group_size);
        if (name == "threads_per_grid") {
            const uint32_t all = emit(Op::IMul, type, {group_size, built_in_value(BuiltIn::NumWorkgroups, type).id});
            return result(type, math(Math::UMin, type, {all, grid_size}));
        }
        if (name == "threads_per_threadgroup") {
            // The edge of the grid can cut the last one.
            const uint32_t start = emit(Op::IMul, type, {group_size, built_in_value(BuiltIn::WorkgroupId, type).id});
            return result(type, math(Math::UMin, type, {group_size, emit(Op::ISub, type, {grid_size, start})}));
        }
        return {};
    }
    // Table 5.8: a parameter can have fewer dimensions than the grid.
    Value in_grid(const Value &value, const Variable &variable, const TypeRef &type) {
        const bool fits = type->kind == Type::Number && !type->is_matrix() && (type->scalar == Scalar::UInt || type->scalar == Scalar::UShort) && type->rows <= value.type->rows;
        if (!fits) throw Failure(variable.at, "'" + variable.name + "' cannot be '" + name_of(type) + "'");
        if (type->rows == value.type->rows) return convert(value, type, variable.at);
        std::vector<uint32_t> lanes;
        for (uint32_t i = 0; i < type->rows; i++) lanes.push_back(i);
        const TypeRef part = number_type(value.type->scalar, type->rows);
        return convert(result(part, pick(value.id, part, lanes)), type, variable.at);
    }
    // One value from the stage before, or from the GPU itself.
    Value input(const Variable &variable, const TypeRef &type) {
        static const struct {
            const char *name;
            Stage stage;
            BuiltIn built_in;
            Scalar scalar;
            uint32_t rows;
        } built_ins[] = {
            {"position", Stage::Fragment, BuiltIn::FragCoord, Scalar::Float, 4},     {"front_facing", Stage::Fragment, BuiltIn::FrontFacing, Scalar::Bool, 1},
            {"point_coord", Stage::Fragment, BuiltIn::PointCoord, Scalar::Float, 2}, {"vertex_id", Stage::Vertex, BuiltIn::VertexIndex, Scalar::UInt, 1},
            {"instance_id", Stage::Vertex, BuiltIn::InstanceIndex, Scalar::UInt, 1},
            {"thread_position_in_grid", Stage::Kernel, BuiltIn::GlobalInvocationId, Scalar::UInt, 3},
            {"thread_position_in_threadgroup", Stage::Kernel, BuiltIn::LocalInvocationId, Scalar::UInt, 3},
            {"thread_index_in_threadgroup", Stage::Kernel, BuiltIn::LocalInvocationIndex, Scalar::UInt, 1},
            {"threadgroup_position_in_grid", Stage::Kernel, BuiltIn::WorkgroupId, Scalar::UInt, 3},
            {"threadgroups_per_grid", Stage::Kernel, BuiltIn::NumWorkgroups, Scalar::UInt, 3},
        };
        const Attribute *vertex_attribute = nullptr;
        for (const auto &each : variable.attributes) {
            for (const auto &built_in : built_ins) {
                if (each.name != built_in.name || stage != built_in.stage) continue;
                const TypeRef own = number_type(built_in.scalar, built_in.rows);
                const Value value = built_in_value(built_in.built_in, own);
                return stage == Stage::Kernel ? in_grid(value, variable, type) : convert(value, type, variable.at);
            }
            if (stage == Stage::Kernel) {
                const Value value = size_in_grid(each.name);
                if (value.type) return in_grid(value, variable, type);
            }
            if (each.name == "attribute" && stage == Stage::Vertex) {
                vertex_attribute = &each;
            } else if (!(stage == Stage::Fragment && (each.name == "user" || is_interpolation(each.name))) && each.name != "function_constant" && each.name != "invariant") {
                throw Failure(each.at, "the attribute '" + each.name + "' is not supported here by Idunn");
            }
        }
        if (stage != Stage::Fragment && !vertex_attribute) throw Failure(variable.at, "'" + variable.name + "' needs an attribute");
        if (type->kind != Type::Number || type->is_matrix() || type->scalar == Scalar::Bool) throw Failure(variable.at, "'" + name_of(type) + "' cannot be an input");
        const uint32_t id = module.variable(Storage::Input, type_id(type));
        if (vertex_attribute) {
            const uint32_t location = static_cast<uint32_t>(need_known(*vertex_attribute).as_whole());
            module.decorate(id, Decoration::Location, {location});
            Indium::BindingDescriptor binding;
            binding.type = Indium::BindingType::VertexInput;
            binding.index = binding.internalIndex = location;
            reflection.bindings.push_back(binding);
        } else {
            add_varying(variable, type, id, true);
        }
        return result(type, emit(Op::Load, type, {id}));
    }

    bool uses_constant(const Attribute &from) {
        const bool had_constants = needs_constants;
        needs_constants = false;
        need_known(from);
        const bool result = needs_constants;
        needs_constants |= had_constants;
        return result;
    }
    // Whether a function constant leaves something out.
    bool is_left_out(const Variable &variable) {
        const Attribute *from = attribute(variable.attributes, "function_constant");
        if (!from) return false;
        // As when the program gives no value for the constant (section 5.8.1.2).
        const Variable *constant = from->arguments.size() == 1 ? global(from->arguments[0]->text) : nullptr;
        const Attribute *number = constant ? attribute(constant->attributes, "function_constant") : nullptr;
        return (number && !given(*constant, *number)) || !need_known(*from).holds();
    }

    void inputs(const Function &function) {
        // The buffers first, because they share a block.
        struct Buffer {
            const Variable *variable;
            TypeRef type;
            size_t index;
        };
        std::vector<Buffer> buffers;
        std::map<std::string, std::set<size_t>> taken;
        for (const auto &parameter : function.parameters) {
            for (const char *kind : {"buffer", "texture", "sampler"}) {
                // Numbers that come from function constants do not count (section 5.2.1).
                const Attribute *own = attribute(parameter.attributes, kind);
                if (own && !uses_constant(*own)) taken[kind].insert(static_cast<size_t>(need_known(*own).as_whole()));
            }
        }
        // Without a number, an argument gets the first one that is free.
        const auto index_of = [&](const Variable &parameter, const char *kind) {
            if (const Attribute *own = attribute(parameter.attributes, kind)) return static_cast<size_t>(need_known(*own).as_whole());
            size_t index = 0;
            while (!taken[kind].insert(index).second) index++;
            return index;
        };
        auto &scope = body->scopes.back();
        for (const auto &parameter : function.parameters) {
            const TypeRef type = with_sizes(resolve(parameter.type), parameter.sizes, nullptr, parameter.at);
            Value value;
            value.type = type;
            if (is_left_out(parameter)) {
                value.where = Value::Absent;
            } else if (type->kind == Type::Texture || type->kind == Type::Sampler) {
                Indium::BindingDescriptor binding;
                binding.type = type->kind == Type::Texture ? Indium::BindingType::Texture : Indium::BindingType::Sampler;
                binding.index = index_of(parameter, type->kind == Type::Texture ? "texture" : "sampler");
                if (type->kind == Type::Texture && type->access != Type::Sample) {
                    if (binding.index >= 128) throw Failure(parameter.at, "the number of this texture is too large");
                    binding.textureAccessType = type->access == Type::Write ? Indium::TextureAccessType::Write : Indium::TextureAccessType::ReadWrite;
                }
                resource(type, binding, value);
            } else if (parameter.type.is_pointer || parameter.type.is_reference) {
                if (parameter.type.space != "constant" && parameter.type.space != "device") throw Failure(parameter.at, "this argument needs an address space");
                buffers.push_back({&parameter, type, index_of(parameter, "buffer")});
                continue;
            } else if (attribute(parameter.attributes, "stage_in")) {
                if (type->kind != Type::Struct) throw Failure(parameter.at, "'stage_in' needs a structure");
                Words parts;
                for (size_t i = 0; i < type->members.size(); i++) {
                    const Variable &member = type->structure->members[i];
                    parts.push_back(is_left_out(member) ? zero(type->members[i]).id : input(member, type->members[i]).id);
                }
                value = spill(result(type, emit(Op::CompositeConstruct, type, parts)), parameter.at);
            } else {
                value = spill(input(parameter, type), parameter.at);
            }
            if (!parameter.name.empty()) scope[parameter.name] = value;
        }
        if (buffers.empty()) return;
        const uint32_t address = address_id();
        const uint32_t block = module.declare(Op::TypeStruct, Words(buffers.size(), address));
        module.decorate(block, Decoration::Block);
        const uint32_t variable = module.variable(Storage::Uniform, block);
        module.decorate(variable, Decoration::DescriptorSet, {stage == Stage::Fragment ? 1u : 0u});
        module.decorate(variable, Decoration::Binding, {0});
        for (uint32_t i = 0; i < buffers.size(); i++) {
            module.decorate_member(block, i, Decoration::Offset, 8 * i);
            const uint32_t pointer = emit(Op::AccessChain, module.pointer(Storage::Uniform, address), {variable, whole(i)});
            const uint32_t id = emit(Op::Load, address, {pointer});
            const Buffer &buffer = buffers[i];
            scope[buffer.variable->name] = buffer.variable->type.is_pointer ? spill(result(buffer.type, id), buffer.variable->at) : memory(buffer.type, id, can_write(buffer.variable->type));
            Indium::BindingDescriptor binding;
            binding.type = Indium::BindingType::Buffer;
            binding.index = buffer.index;
            binding.addressBlockMember = i;
            reflection.bindings.push_back(binding);
        }
    }

    void outputs(const Function &function) {
        const TypeRef type = resolve(function.result);
        if (stage == Stage::Kernel) {
            if (type->kind != Type::Void) throw Failure(function.at, "a compute function must return 'void'");
            for (const auto &each : function.attributes) {
                if (each.name != "max_total_threads_per_threadgroup") throw Failure(each.at, "the attribute '" + each.name + "' is not supported here by Idunn");
                reflection.maxTotalThreadsPerThreadgroup = static_cast<size_t>(need_known(each).as_whole());
            }
            return;
        }
        for (const auto &each : function.attributes) {
            if (each.name == "early_fragment_tests" && stage == Stage::Fragment) {
                module.set_mode(Mode::EarlyFragmentTests);
            } else if (type->kind == Type::Struct || type->kind == Type::Void) {
                throw Failure(each.at, "the attribute '" + each.name + "' is not supported here by Idunn");
            }
        }
        if (type->kind == Type::Struct) {
            for (const auto &member : type->structure->members) colors += !is_left_out(member) && !attribute(member.attributes, "depth");
            for (size_t i = 0; i < type->members.size(); i++) {
                if (!is_left_out(type->structure->members[i])) output(type->structure->members[i], type->members[i], i);
            }
        } else if (type->kind != Type::Void) {
            Variable variable;
            variable.at = function.at;
            variable.attributes = function.attributes;
            output(variable, type, SIZE_MAX);
        }
        if (stage == Stage::Vertex && !has_point_size) {
            // Points need a size, and Metal's default is 1.
            const uint32_t id = module.variable(Storage::Output, scalar_id(Scalar::Float));
            module.decorate(id, Decoration::BuiltIn, {static_cast<uint32_t>(BuiltIn::PointSize)});
            act(Op::Store, {id, real(1)});
        }
    }
    bool has_point_size = false;

    void output(const Variable &variable, const TypeRef &type, size_t member) {
        TypeRef own = type;
        const auto &attributes = variable.attributes;
        const auto add = [&](const TypeRef &as) {
            if (as->kind != Type::Number || as->is_matrix() || as->scalar == Scalar::Bool) throw Failure(variable.at, "'" + name_of(as) + "' cannot be an output");
            const uint32_t id = module.variable(Storage::Output, type_id(as));
            output_variables.push_back({member, as, id});
            return id;
        };
        for (const auto &each : attributes) {
            static const std::set<std::string> known = {"position", "invariant", "point_size", "user", "color", "index", "depth", "function_constant"};
            const bool is_known = known.count(each.name) || is_interpolation(each.name) || (member == SIZE_MAX && each.name == "early_fragment_tests");
            if (!is_known) throw Failure(each.at, "the attribute '" + each.name + "' is not supported here by Idunn");
        }
        if (stage == Stage::Vertex) {
            const bool is_position = attribute(attributes, "position") || member == SIZE_MAX;
            if (is_position) {
                const uint32_t id = add(number_type(Scalar::Float, 4));
                module.decorate(id, Decoration::BuiltIn, {static_cast<uint32_t>(BuiltIn::Position)});
                if (attribute(attributes, "invariant")) module.decorate(id, Decoration::Invariant);
            } else if (attribute(attributes, "point_size")) {
                has_point_size = true;
                module.decorate(add(number_type(Scalar::Float)), Decoration::BuiltIn, {static_cast<uint32_t>(BuiltIn::PointSize)});
            } else {
                add_varying(variable, type, add(type), false);
            }
            return;
        }
        if (const Attribute *depth = attribute(attributes, "depth")) {
            const std::string kind = depth->arguments.size() == 1 ? depth->arguments[0]->text : "any";
            module.decorate(add(number_type(Scalar::Float)), Decoration::BuiltIn, {static_cast<uint32_t>(BuiltIn::FragDepth)});
            module.set_mode(Mode::DepthReplacing);
            if (kind == "greater" || kind == "less") module.set_mode(kind == "less" ? Mode::DepthLess : Mode::DepthGreater);
            return;
        }
        const Attribute *slot = attribute(attributes, "color");
        // Only a color that is alone can go without a number (section 5.2.3.5).
        if (!slot && colors > 1) throw Failure(variable.at, "'" + variable.name + "' needs an attribute");
        const int64_t location = slot ? need_known(*slot).as_whole() : 0;
        // Unity gives a color that a pass does not have the number 15.
        if (location >= 8) return;
        const uint32_t id = add(own);
        module.decorate(id, Decoration::Location, {static_cast<uint32_t>(location)});
        if (const Attribute *index = attribute(attributes, "index")) module.decorate(id, Decoration::Index, {static_cast<uint32_t>(need_known(*index).as_whole())});
    }

    void give_back(const Value &value, Position at) {
        for (const Output &output : output_variables) {
            Value part = value;
            if (output.member != SIZE_MAX) {
                const TypeRef &type = value.type->members[output.member];
                part = result(type, emit(Op::CompositeExtract, type, {value.id, static_cast<uint32_t>(output.member)}));
            }
            act(Op::Store, {output.id, convert(part, output.type, at).id});
        }
    }

    // ---- Statements ----

    void statement(const Statement &statement) {
        if (body->has_ended) return;
        switch (statement.kind) {
        case Statement::Block:
            push_scope();
            for (const auto &each : statement.body) this->statement(*each);
            body->scopes.pop_back();
            break;
        case Statement::Declare:
            for (const auto &variable : statement.variables) declare(variable);
            break;
        case Statement::Evaluate: expression_value(*statement.condition); break;
        case Statement::If: choose(statement); break;
        case Statement::While:
        case Statement::Do:
        case Statement::For: repeat(statement); break;
        case Statement::Switch: select(statement); break;
        case Statement::Case:
        case Statement::Default: throw Failure(statement.at, "'case' and 'default' must be directly in a 'switch'");
        case Statement::Break:
        case Statement::Continue: {
            auto &targets = statement.kind == Statement::Break ? body->breaks : body->continues;
            if (targets.empty()) throw Failure(statement.at, "this is not in a loop");
            targets.back().is_used = true;
            branch(targets.back().label);
            break;
        }
        case Statement::Return: give(statement); break;
        }
    }

    void declare(const Variable &variable) {
        const TypeRef type = with_sizes(resolve_auto(variable), variable.sizes, variable.value, variable.at);
        auto &scope = body->scopes.back();
        if (variable.type.space == "threadgroup") throw Failure(variable.at, "threadgroup memory is not supported by Idunn");
        if (type->kind == Type::Sampler) {
            scope[variable.name] = constant_sampler(variable);
            return;
        }
        if (type->kind == Type::Void || type->kind == Type::Texture) throw Failure(variable.at, "a variable cannot be " + name_of(type));
        if (variable.type.is_reference) {
            const Value place = variable.value ? expression_value(*variable.value) : Value();
            if (!place.type || place.where == Value::Result || !is_same(type, place.type)) throw Failure(variable.at, "this reference needs a place of the same type");
            scope[variable.name] = place;
            scope[variable.name].is_const |= variable.type.is_const;
            return;
        }
        Value place = local(type);
        if (variable.value) store(place, initial(type, *variable.value), variable.at);
        place.is_const = variable.type.is_const;
        scope[variable.name] = place;
    }
    TypeRef resolve_auto(const Variable &variable) {
        if (variable.type.name != "auto") return resolve(variable.type);
        throw Failure(variable.at, "'auto' is not supported by Idunn");
    }

    void choose(const Statement &statement) {
        if (const auto known = evaluate(*statement.condition)) {
            if (known->holds()) {
                this->statement(*statement.body[0]);
            } else if (statement.body.size() > 1) {
                this->statement(*statement.body[1]);
            }
            return;
        }
        const Value decision = condition(*statement.condition);
        const bool has_else = statement.body.size() > 1;
        const uint32_t then = module.next_id(), end = module.next_id(), other = has_else ? module.next_id() : end;
        act(Op::SelectionMerge, {end, 0});
        act(Op::BranchConditional, {decision.id, then, other});
        start(then);
        this->statement(*statement.body[0]);
        bool is_reached = branch(end) || !has_else;
        if (has_else) {
            start(other);
            this->statement(*statement.body[1]);
            is_reached = branch(end) || is_reached;
        }
        merge(end, is_reached);
    }

    void repeat(const Statement &statement) {
        const bool is_for = statement.kind == Statement::For, is_do = statement.kind == Statement::Do;
        push_scope();
        if (is_for) this->statement(*statement.body[0]);
        const uint32_t head = module.next_id(), inside = module.next_id(), next = module.next_id(), end = module.next_id();
        branch(head);
        start(head);
        act(Op::LoopMerge, {end, next, 0});
        const Expression *test = statement.condition.get();
        const auto known = test ? evaluate(*test) : std::optional<Known>(convert_bool(true));
        const auto decide = [&](uint32_t yes) {
            if (known && known->holds()) {
                act(Op::Branch, {yes});
                return false;
            }
            act(Op::BranchConditional, {condition(*test).id, yes, end});
            return true;
        };
        bool can_end = false;
        if (is_do) {
            act(Op::Branch, {inside});
        } else {
            // The condition can have blocks of its own, so it is not in the first one.
            const uint32_t check = module.next_id();
            act(Op::Branch, {check});
            start(check);
            can_end = decide(inside);
        }
        body->breaks.push_back({end, false});
        body->continues.push_back({next, false});
        start(inside);
        this->statement(is_for ? *statement.body[1] : *statement.body[0]);
        branch(next);
        start(next);
        if (is_do) {
            can_end = decide(head);
        } else {
            if (statement.step) expression_value(*statement.step);
            act(Op::Branch, {head});
        }
        can_end |= body->breaks.back().is_used;
        body->breaks.pop_back();
        body->continues.pop_back();
        merge(end, can_end);
        body->scopes.pop_back();
    }

    void select(const Statement &statement) {
        const Value value = convert(rvalue(*statement.condition), number_type(Scalar::Int), statement.at);
        // Each part has the labels in front of it.
        struct Part {
            uint32_t label;
            std::vector<StatementRef> body;
        };
        std::vector<Part> parts;
        const uint32_t end = module.next_id();
        uint32_t otherwise = end;
        Words targets;
        bool is_label = false;
        for (const auto &each : statement.body[0]->body) {
            if (each->kind != Statement::Case && each->kind != Statement::Default) {
                if (parts.empty()) throw Failure(each->at, "expected 'case'");
                parts.back().body.push_back(each);
                is_label = false;
                continue;
            }
            if (!is_label) parts.push_back({module.next_id(), {}});
            is_label = true;
            if (each->kind == Statement::Default) {
                otherwise = parts.back().label;
                continue;
            }
            const auto known = evaluate(*each->condition);
            if (!known) throw Failure(each->at, "'case' needs a constant");
            targets.insert(targets.end(), {static_cast<uint32_t>(known->as_whole()), parts.back().label});
        }
        Words operands = {value.id, otherwise};
        operands.insert(operands.end(), targets.begin(), targets.end());
        act(Op::SelectionMerge, {end, 0});
        act(Op::Switch, operands);
        body->breaks.push_back({end, false});
        push_scope();
        bool is_reached = otherwise == end;
        for (size_t i = 0; i < parts.size(); i++) {
            start(parts[i].label);
            for (const auto &each : parts[i].body) this->statement(*each);
            // Without a break it goes on in the next part.
            const bool is_last = i + 1 == parts.size();
            is_reached |= branch(is_last ? end : parts[i + 1].label) && is_last;
        }
        body->scopes.pop_back();
        is_reached |= body->breaks.back().is_used;
        body->breaks.pop_back();
        merge(end, is_reached);
    }

    void give(const Statement &statement) {
        const TypeRef type = body->entry ? resolve(body->entry->result) : body->result;
        if ((type->kind == Type::Void) != !statement.condition) throw Failure(statement.at, "wrong use of 'return' in a function that gives '" + name_of(type) + "'");
        if (!statement.condition) return act(Op::Return);
        const Value value = load(convert(load(initial(type, *statement.condition), statement.at), type, statement.at), statement.at);
        if (!body->entry) return act(Op::ReturnValue, {value.id});
        give_back(value, statement.at);
        act(Op::Return);
    }
};

} // namespace

Library::Library(const std::string &text) : source(parse(text)) {
    for (const Function &function : source.functions) {
        if (!function.stage.empty()) FunctionCompiler(source, nullptr).compile(function);
    }
}

std::vector<std::string> Library::names() const {
    std::vector<std::string> result;
    for (const Function &function : source.functions) {
        if (!function.stage.empty()) result.push_back(function.name);
    }
    return result;
}

const Function *Library::find(const std::string &name) const {
    for (const Function &function : source.functions) {
        if (!function.stage.empty() && function.name == name) return &function;
    }
    return nullptr;
}

Compiled Library::compile(const std::string &name, const std::vector<Constant> *constants) const {
    return FunctionCompiler(source, constants).compile(*find(name));
}

} // namespace Compiler
