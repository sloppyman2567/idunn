// The text of a Metal shader, taken apart: first into tokens, then into a tree.
//
// Only names are kept for types, because a type can depend on a template's argument.
// Compiler.cpp finds out what they mean.
#pragma once

#include <cstdint>
#include <map>
#include <memory>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>

namespace Compiler {

struct Position {
    int line = 0, column = 0;
};

// What is wrong with a shader, in the form that programs know from Apple's compiler.
struct Failure : std::runtime_error {
    Failure(Position at, const std::string &what)
        : std::runtime_error("program_source:" + std::to_string(at.line) + ":" + std::to_string(at.column) + ": error: " + what) {}
};

struct Token {
    enum Kind { End, Name, Number, Symbol } kind = End;
    std::string text;
    Position at;
};

// Also does what `#define` and `#if` ask for. Metal's own headers are left out.
std::vector<Token> read_tokens(const std::string &source);

struct Expression;
struct Statement;
using ExpressionRef = std::shared_ptr<Expression>;
using StatementRef = std::shared_ptr<Statement>;

// Such as `constant float4 &` or `texture2d<half, access::sample>`.
struct TypeName {
    std::string name;
    std::vector<TypeName> arguments; // a number or `access::...` is only a name
    std::string space;               // constant, device, thread, threadgroup or nothing
    bool is_const = false, is_pointer = false, is_reference = false;
    Position at;
};

struct Attribute {
    std::string name;
    std::vector<ExpressionRef> arguments;
    Position at;
};

struct Expression {
    enum Kind {
        Number,    // `number` or `real`
        Name,      // `text`
        Unary,     // `text` is the operator, before its operand
        Postfix,   // ++ or -- after it
        Binary,    //
        Assign,    // `text` is =, += and so on
        Choice,    // a ? b : c
        Sequence,  // a, b
        Call,      // `text` is the function
        Method,    // the first operand is the object
        Member,    // `text` of the operand
        Index,     //
        Construct, // of `type`, from the operands
        Braces,    // a list for a variable, maybe with names
    } kind = Number;
    Position at;
    std::string text;
    TypeName type; // of a constructor or cast, and what is in <> of a call
    std::vector<ExpressionRef> operands;
    std::vector<std::string> names; // of members in Braces, or empty
    uint64_t number = 0;
    double real = 0;
    enum { IsInt, IsUInt, IsFloat, IsHalf, IsBool } literal = IsInt;
};

struct Variable {
    TypeName type;
    std::string name;
    std::vector<ExpressionRef> sizes; // of an array
    std::vector<Attribute> attributes;
    ExpressionRef value; // or null
    Position at;
};

struct Statement {
    enum Kind { Block, Declare, Evaluate, If, While, Do, For, Switch, Case, Default, Break, Continue, Return } kind = Block;
    Position at;
    std::vector<StatementRef> body; // of If: then and else; of For: the start and what is repeated
    std::vector<Variable> variables;
    ExpressionRef condition, step; // the condition is also the value of Evaluate, Return and Case
};

struct Structure {
    std::string name;
    std::vector<Variable> members;
};

struct Function {
    std::string stage; // vertex, fragment, kernel or nothing
    std::string name;
    TypeName result;
    std::vector<Attribute> attributes; // of the result
    std::vector<Variable> parameters;
    std::vector<std::string> template_types;
    StatementRef body;
    Position at;
};

struct Source {
    std::map<std::string, Structure> structures;
    std::map<std::string, Variable> constants;
    std::map<std::string, TypeName> aliases; // from `using` and `typedef`
    std::vector<Function> functions;
};

Source parse(const std::string &text);

} // namespace Compiler
