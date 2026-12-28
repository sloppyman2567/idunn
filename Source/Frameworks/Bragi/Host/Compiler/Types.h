// The types of values, and how Metal lays them out in memory.
#pragma once

#include <algorithm>

#include "Syntax.h"

namespace Compiler {

// In the order in which C++ converts one to another.
enum class Scalar { Bool, Char, UChar, Short, UShort, Int, UInt, Half, Float };

inline bool is_real(Scalar scalar) { return scalar >= Scalar::Half; }
inline bool is_signed(Scalar scalar) { return scalar == Scalar::Char || scalar == Scalar::Short || scalar == Scalar::Int; }
inline uint32_t size_of(Scalar scalar) {
    switch (scalar) {
    case Scalar::Bool:
    case Scalar::Char:
    case Scalar::UChar: return 1;
    case Scalar::Short:
    case Scalar::UShort:
    case Scalar::Half: return 2;
    default: return 4;
    }
}
inline const char *name_of(Scalar scalar) {
    static const char *const names[] = {"bool", "char", "uchar", "short", "ushort", "int", "uint", "half", "float"};
    return names[static_cast<int>(scalar)];
}

struct Type;
using TypeRef = std::shared_ptr<const Type>;

struct Type {
    enum Kind { Void, Number, Array, Struct, Pointer, Texture, Sampler } kind = Void;
    // Numbers: a vector has several rows, and a matrix several columns too.
    Scalar scalar = Scalar::Float; // also what a texture gives
    uint32_t rows = 1, columns = 1;
    bool is_packed = false;
    // Arrays and pointers.
    TypeRef element;
    uint32_t count = 0;
    bool is_writable = false; // what a pointer leads to
    // Structures. There is one object for each, so they are the same if this is.
    const Structure *structure = nullptr;
    std::vector<TypeRef> members;
    // Textures.
    enum Shape { Plane, Volume, Cube } shape = Plane;
    bool is_depth = false, is_layered = false, is_multisampled = false;
    enum Access { Sample, Write, ReadWrite } access = Sample; // or it is only read

    bool is_scalar() const { return kind == Number && rows == 1 && columns == 1; }
    bool is_vector() const { return kind == Number && rows > 1 && columns == 1; }
    bool is_matrix() const { return kind == Number && columns > 1; }
};

inline TypeRef number_type(Scalar scalar, uint32_t rows = 1, uint32_t columns = 1, bool is_packed = false) {
    auto type = std::make_shared<Type>();
    type->kind = Type::Number;
    type->scalar = scalar;
    type->rows = rows;
    type->columns = columns;
    type->is_packed = is_packed;
    return type;
}
inline TypeRef with_element(Type::Kind kind, TypeRef element, uint32_t count = 0) {
    auto type = std::make_shared<Type>();
    type->kind = kind;
    type->element = std::move(element);
    type->count = count;
    return type;
}

// Whether values are alike. Packed vectors differ only in memory.
inline bool is_same(const TypeRef &a, const TypeRef &b) {
    if (a->kind != b->kind) return false;
    switch (a->kind) {
    case Type::Number: return a->scalar == b->scalar && a->rows == b->rows && a->columns == b->columns;
    case Type::Array: return a->count == b->count && is_same(a->element, b->element);
    case Type::Pointer: return is_same(a->element, b->element);
    case Type::Struct: return a->structure == b->structure;
    case Type::Texture:
        return a->shape == b->shape && a->is_depth == b->is_depth && a->is_layered == b->is_layered && a->is_multisampled == b->is_multisampled && a->access == b->access &&
               is_real(a->scalar) == is_real(b->scalar) && (is_real(a->scalar) || a->scalar == b->scalar);
    default: return true;
    }
}

inline std::string name_of(const TypeRef &type) {
    switch (type->kind) {
    case Type::Void: return "void";
    case Type::Number: {
        std::string name = name_of(type->scalar);
        if (type->is_matrix()) return name + std::to_string(type->columns) + "x" + std::to_string(type->rows);
        return type->is_vector() ? name + std::to_string(type->rows) : name;
    }
    case Type::Array: return name_of(type->element) + "[" + std::to_string(type->count) + "]";
    case Type::Pointer: return name_of(type->element) + " *";
    case Type::Struct: return type->structure->name;
    case Type::Texture: return "a texture";
    case Type::Sampler: return "sampler";
    }
    return "?";
}

// Metal Shading Language Specification, "Data Types": a vector of three takes the room
// of four unless it is packed.
struct Layout {
    uint64_t size, alignment;
};
inline uint64_t round_up(uint64_t value, uint64_t alignment) { return (value + alignment - 1) / alignment * alignment; }
Layout layout_of(const TypeRef &type);
inline uint64_t stride_of(const TypeRef &type) {
    const Layout layout = layout_of(type);
    return round_up(layout.size, layout.alignment);
}
inline TypeRef column_of(const TypeRef &matrix) { return number_type(matrix->scalar, matrix->rows); }
inline uint64_t offset_of(const TypeRef &type, size_t member) {
    uint64_t offset = 0;
    for (size_t i = 0;; i++) {
        const Layout layout = layout_of(type->members[i]);
        offset = round_up(offset, layout.alignment);
        if (i == member) return offset;
        offset += layout.size;
    }
}
inline Layout layout_of(const TypeRef &type) {
    switch (type->kind) {
    case Type::Number: {
        const uint64_t scalar = size_of(type->scalar);
        if (type->is_matrix()) return {stride_of(column_of(type)) * type->columns, layout_of(column_of(type)).alignment};
        if (type->is_packed) return {scalar * type->rows, scalar};
        const uint64_t size = scalar * (type->rows == 3 ? 4 : type->rows);
        return {size, size};
    }
    case Type::Array: return {stride_of(type->element) * type->count, layout_of(type->element).alignment};
    case Type::Struct: {
        uint64_t alignment = 1;
        for (const auto &member : type->members) alignment = std::max(alignment, layout_of(member).alignment);
        const size_t last = type->members.size();
        const uint64_t end = last ? offset_of(type, last - 1) + layout_of(type->members[last - 1]).size : 1;
        return {round_up(end, alignment), alignment};
    }
    default: return {8, 8};
    }
}

} // namespace Compiler
