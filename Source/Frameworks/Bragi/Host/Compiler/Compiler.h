// Metal's shading language to SPIR-V, for programs that bring their shaders as text.
//
// This is a part of the language: vertex, fragment and compute functions, and what the shaders
// of game engines use. Everything else is an error that says so, and never a guess.
#pragma once

#include <indium/library.hpp>

#include "Module.h"
#include "Syntax.h"

namespace Compiler {

// The value of a function constant, found by its name, or by its index if it has none.
struct Constant {
    std::string name;
    size_t index = 0;
    Indium::FunctionConstantType type = Indium::FunctionConstantType::Int;
    std::vector<uint64_t> bits; // one for each component
};

struct Compiled {
    Words code;
    Indium::FunctionReflection reflection;
    bool needs_constants = false; // it has function constants
};

class Library {
  public:
    // Throws a Failure. Metal reports mistakes when it makes the library, so every
    // function is compiled once, with zeros for the function constants.
    explicit Library(const std::string &text);
    std::vector<std::string> names() const;
    bool has(const std::string &name) const { return find(name) != nullptr; }
    // Without a list, all function constants are zero.
    Compiled compile(const std::string &name, const std::vector<Constant> *constants) const;

  private:
    Source source;
    const Function *find(const std::string &name) const;
};

} // namespace Compiler
