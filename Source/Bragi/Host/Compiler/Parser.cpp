// From tokens to a tree.
#include "Syntax.h"

#include <algorithm>
#include <cstdlib>
#include <locale>
#include <sstream>

namespace Compiler {
namespace {

// Deeper than any real shader, and not deep enough to use up the stack.
enum { MOST_NESTED = 200 };

const std::set<std::string> &scalar_names() {
    static const std::set<std::string> names = {"bool",   "char",   "uchar",    "short",    "ushort",   "int",     "uint",    "half",
                                                "float",  "int8_t", "uint8_t",  "int16_t",  "uint16_t", "int32_t", "uint32_t"};
    return names;
}

bool is_own_type(const std::string &name) {
    static const std::set<std::string> others = {
        "void",      "auto",         "sampler",        "vec",         "matrix",          "array",          "texture1d",      "texture1d_array", "texture2d",
        "texture3d", "texturecube",  "texture_buffer", "texture2d_array", "texture2d_ms", "texturecube_array", "texture2d_ms_array", "depth2d", "depth2d_array",
        "depthcube", "depth2d_ms",   "depthcube_array"};
    if (scalar_names().count(name) || others.count(name)) return true;
    // float4, half3x3, packed_float3
    std::string rest = name.rfind("packed_", 0) == 0 ? name.substr(7) : name;
    const size_t digit = rest.find_first_of("234");
    if (digit == std::string::npos || !scalar_names().count(rest.substr(0, digit))) return false;
    rest = rest.substr(digit);
    const auto is_size = [](char c) { return c >= '2' && c <= '4'; };
    return rest.size() == 1 || (rest.size() == 3 && rest[1] == 'x' && is_size(rest[2]));
}

class Parser {
  public:
    explicit Parser(const std::string &text) : tokens(read_tokens(text)) {}

    Source parse() {
        while (!is_at_end()) global();
        return std::move(source);
    }

  private:
    std::vector<Token> tokens;
    size_t next = 0;
    int depth = 0;
    Source source;
    std::set<std::string> template_types;

    // ---- Tokens ----

    const Token &peek(size_t after = 0) const { return tokens[std::min(next + after, tokens.size() - 1)]; }
    bool is_at_end() const { return peek().kind == Token::End; }
    bool is(const char *text, size_t after = 0) const { return peek(after).kind != Token::End && peek(after).text == text; }
    Token take() {
        Token token = peek();
        if (next + 1 < tokens.size()) next++;
        return token;
    }
    bool accept(const char *text) {
        if (!is(text)) return false;
        take();
        return true;
    }
    [[noreturn]] void fail(const std::string &what) const { throw Failure(peek().at, what); }
    void expect(const char *text) {
        if (!accept(text)) fail(std::string("expected '") + text + "'" + (is_at_end() ? "" : " before '" + peek().text + "'"));
    }
    std::string take_name() {
        if (peek().kind != Token::Name) fail("expected a name");
        return take().text;
    }
    // Two of them can close two lists.
    void close_angle() {
        if (is(">>")) {
            tokens[next].text = ">";
            return;
        }
        expect(">");
    }

    struct Nesting {
        Parser &parser;
        explicit Nesting(Parser &own) : parser(own) {
            if (++parser.depth > MOST_NESTED) parser.fail("the source is nested too deeply");
        }
        ~Nesting() { parser.depth--; }
    };

    // ---- Types ----

    static bool is_qualifier(const std::string &text) {
        static const std::set<std::string> names = {"const", "constexpr", "static", "inline", "constant", "device", "thread", "threadgroup", "volatile", "struct"};
        return names.count(text) != 0;
    }
    bool is_type_name(const std::string &name) const {
        return is_own_type(name) || source.structures.count(name) || source.aliases.count(name) || template_types.count(name);
    }
    bool is_type_next(size_t after = 0) const {
        if (is("metal", after) && is("::", after + 1)) after += 2;
        return peek(after).kind == Token::Name && (is_qualifier(peek(after).text) || is_type_name(peek(after).text));
    }
    void qualifiers(TypeName &type) {
        while (peek().kind == Token::Name && is_qualifier(peek().text)) {
            const std::string word = take().text;
            if (word == "const" || word == "constexpr") type.is_const = true;
            if (word == "constant" || word == "device" || word == "thread" || word == "threadgroup") type.space = word;
        }
    }
    TypeName type_name() {
        Nesting nesting(*this);
        TypeName type;
        type.at = peek().at;
        qualifiers(type);
        if (is("metal") && is("::", 1)) next += 2;
        if (!is_type_name(peek().text)) fail("unknown type name '" + peek().text + "'");
        type.name = take().text;
        if (accept("<")) {
            do {
                if (is("access") && is("::", 1)) {
                    next += 2;
                    TypeName access;
                    access.name = "access::" + take_name();
                    type.arguments.push_back(access);
                } else if (peek().kind == Token::Number) {
                    TypeName number;
                    number.name = take().text;
                    type.arguments.push_back(number);
                } else {
                    type.arguments.push_back(type_name());
                }
            } while (accept(","));
            close_angle();
        }
        qualifiers(type);
        if (is("*") || is("&")) (take().text == "*" ? type.is_pointer : type.is_reference) = true;
        qualifiers(type);
        if (is("*") || is("&")) fail("pointers to pointers are not supported by Idunn");
        return type;
    }

    std::vector<Attribute> attributes() {
        std::vector<Attribute> result;
        while (is("[") && is("[", 1)) {
            next += 2;
            while (!is("]")) {
                Attribute attribute;
                attribute.at = peek().at;
                attribute.name = take_name();
                if (accept("(")) {
                    if (!is(")")) {
                        do {
                            attribute.arguments.push_back(assignment());
                        } while (accept(","));
                    }
                    expect(")");
                }
                result.push_back(attribute);
                if (!accept(",")) break;
            }
            expect("]");
            expect("]");
        }
        return result;
    }

    // What comes after a type: the name with its array sizes and attributes, and a value.
    Variable declarator(const TypeName &type, bool may_have_value) {
        Variable variable;
        variable.type = type;
        variable.at = peek().at;
        variable.name = take_name();
        const auto rest = [&] {
            for (auto &attribute : attributes()) variable.attributes.push_back(attribute);
        };
        rest();
        while (is("[")) {
            take();
            variable.sizes.push_back(is("]") ? nullptr : assignment());
            expect("]");
            rest();
        }
        if (!may_have_value) return variable;
        if (accept("=")) {
            variable.value = is("{") ? braces() : assignment();
        } else if (is("{")) {
            variable.value = braces();
        } else if (is("(")) {
            // float4 a(1.0);
            auto value = make(Expression::Construct);
            value->type = type;
            value->operands = call_arguments();
            variable.value = value;
        }
        return variable;
    }

    // ---- Globals ----

    void global() {
        if (accept(";")) return;
        if (accept("using")) return use();
        if (accept("typedef")) {
            const TypeName type = type_name();
            source.aliases[take_name()] = type;
            return expect(";");
        }
        if (is("struct") && (is("{", 2) || is(";", 2))) return structure();
        if (is("namespace") || is("class") || is("enum") || is("union")) fail("'" + peek().text + "' is not supported by Idunn");

        Function function;
        function.at = peek().at;
        if (accept("template")) {
            expect("<");
            do {
                if (!accept("typename") && !accept("class")) fail("only types are supported as template arguments by Idunn");
                function.template_types.push_back(take_name());
            } while (accept(","));
            close_angle();
        }
        template_types = {function.template_types.begin(), function.template_types.end()};
        for (auto &attribute : attributes()) {
            // [[vertex]] is another way to write vertex.
            if (attribute.name == "vertex" || attribute.name == "fragment" || attribute.name == "kernel") {
                function.stage = attribute.name;
            } else {
                function.attributes.push_back(attribute);
            }
        }
        if (is("vertex") || is("fragment") || is("kernel")) function.stage = take().text;
        const TypeName type = type_name();
        if (is("(", 1)) {
            function.at = peek().at;
            function.name = take_name();
            function.result = type;
            parameters(function);
            for (auto &attribute : attributes()) function.attributes.push_back(attribute);
            // A declaration alone says nothing that its definition does not.
            if (!accept(";")) {
                if (!is("{")) fail("expected a function body");
                function.body = block();
                source.functions.push_back(function);
            }
        } else {
            if (!function.stage.empty()) fail("expected a function");
            do {
                const Variable variable = declarator(type, true);
                source.constants[variable.name] = variable;
            } while (accept(","));
            expect(";");
        }
        template_types.clear();
    }
    void use() {
        if (accept("namespace")) {
            take_name();
        } else {
            const std::string name = take_name();
            if (accept("=")) source.aliases[name] = type_name();
            // using metal::max;
            while (accept("::")) take_name();
        }
        expect(";");
    }
    void structure() {
        expect("struct");
        Structure result;
        result.name = take_name();
        if (accept(";")) return;
        expect("{");
        while (!accept("}")) {
            const TypeName type = type_name();
            do {
                result.members.push_back(declarator(type, false));
            } while (accept(","));
            if (is("(")) fail("functions in structures are not supported by Idunn");
            expect(";");
        }
        expect(";");
        source.structures[result.name] = result;
    }
    void parameters(Function &function) {
        expect("(");
        if (accept(")")) return;
        if (is("void") && is(")", 1)) next++;
        while (!is(")")) {
            const TypeName type = type_name();
            // The name can be left out.
            if (peek().kind == Token::Name) {
                function.parameters.push_back(declarator(type, false));
            } else {
                Variable unnamed;
                unnamed.type = type;
                unnamed.at = peek().at;
                unnamed.attributes = attributes();
                function.parameters.push_back(unnamed);
            }
            if (!accept(",")) break;
        }
        expect(")");
    }

    // ---- Statements ----

    StatementRef make(Statement::Kind kind) const {
        auto statement = std::make_shared<Statement>();
        statement->kind = kind;
        statement->at = peek().at;
        return statement;
    }
    StatementRef block() {
        auto result = make(Statement::Block);
        expect("{");
        while (!accept("}")) {
            if (is_at_end()) fail("expected '}'");
            result->body.push_back(statement());
        }
        return result;
    }
    StatementRef declaration() {
        auto result = make(Statement::Declare);
        const TypeName type = type_name();
        do {
            result->variables.push_back(declarator(type, true));
        } while (accept(","));
        expect(";");
        return result;
    }
    // A type starts a declaration, unless it is a constructor.
    bool is_declaration_next() const {
        size_t after = is("metal") && is("::", 1) ? 2 : 0;
        return is_type_next() && !is("(", after + 1) && !is("{", after + 1);
    }
    StatementRef statement() {
        Nesting nesting(*this);
        if (is("{")) return block();
        if (is_declaration_next()) return declaration();
        if (is("if")) {
            auto result = make(Statement::If);
            take();
            result->condition = in_parentheses();
            result->body.push_back(statement());
            if (accept("else")) result->body.push_back(statement());
            return result;
        }
        if (is("while")) {
            auto result = make(Statement::While);
            take();
            result->condition = in_parentheses();
            result->body.push_back(statement());
            return result;
        }
        if (is("do")) {
            auto result = make(Statement::Do);
            take();
            result->body.push_back(statement());
            expect("while");
            result->condition = in_parentheses();
            expect(";");
            return result;
        }
        if (is("for")) {
            auto result = make(Statement::For);
            take();
            expect("(");
            if (is(";")) {
                result->body.push_back(make(Statement::Block));
                take();
            } else {
                result->body.push_back(is_declaration_next() ? declaration() : evaluation());
            }
            if (!is(";")) result->condition = expression();
            expect(";");
            if (!is(")")) result->step = expression();
            expect(")");
            result->body.push_back(statement());
            return result;
        }
        if (is("switch")) {
            auto result = make(Statement::Switch);
            take();
            result->condition = in_parentheses();
            result->body.push_back(block());
            return result;
        }
        if (is("case") || is("default")) {
            auto result = make(is("case") ? Statement::Case : Statement::Default);
            if (take().text == "case") result->condition = assignment();
            expect(":");
            return result;
        }
        if (is("break") || is("continue") || is("return")) {
            auto result = make(is("break") ? Statement::Break : is("continue") ? Statement::Continue : Statement::Return);
            if (take().text == "return" && !is(";")) result->condition = is("{") ? braces() : expression();
            expect(";");
            return result;
        }
        if (is(";")) {
            auto result = make(Statement::Block);
            take();
            return result;
        }
        return evaluation();
    }
    StatementRef evaluation() {
        auto result = make(Statement::Evaluate);
        result->condition = expression();
        expect(";");
        return result;
    }
    ExpressionRef in_parentheses() {
        expect("(");
        auto result = expression();
        expect(")");
        return result;
    }

    // ---- Expressions ----

    ExpressionRef make(Expression::Kind kind) const {
        auto expression = std::make_shared<Expression>();
        expression->kind = kind;
        expression->at = peek().at;
        return expression;
    }
    // An operator in front of the token after it, with its operands.
    static ExpressionRef join(Expression::Kind kind, const Token &symbol, std::vector<ExpressionRef> operands) {
        auto expression = std::make_shared<Expression>();
        expression->kind = kind;
        expression->at = symbol.at;
        expression->text = symbol.text;
        expression->operands = std::move(operands);
        return expression;
    }

    ExpressionRef expression() {
        auto left = assignment();
        while (is(",")) {
            const Token symbol = take();
            left = join(Expression::Sequence, symbol, {left, assignment()});
        }
        return left;
    }
    ExpressionRef assignment() {
        Nesting nesting(*this);
        auto left = binary(0);
        if (is("?")) {
            const Token symbol = take();
            auto first = assignment();
            expect(":");
            return join(Expression::Choice, symbol, {left, first, assignment()});
        }
        static const std::set<std::string> symbols = {"=", "+=", "-=", "*=", "/=", "%=", "&=", "|=", "^=", "<<=", ">>="};
        if (peek().kind == Token::Symbol && symbols.count(peek().text)) {
            const Token symbol = take();
            return join(Expression::Assign, symbol, {left, is("{") ? braces() : assignment()});
        }
        return left;
    }
    ExpressionRef binary(int least) {
        static const std::map<std::string, int> levels = {{"||", 1}, {"&&", 2}, {"|", 3},  {"^", 4},  {"&", 5},  {"==", 6}, {"!=", 6}, {"<", 7}, {">", 7},
                                                          {"<=", 7}, {">=", 7}, {"<<", 8}, {">>", 8}, {"+", 9},  {"-", 9},  {"*", 10}, {"/", 10}, {"%", 10}};
        auto left = unary();
        for (;;) {
            const auto level = peek().kind == Token::Symbol ? levels.find(peek().text) : levels.end();
            if (level == levels.end() || level->second <= least) return left;
            const Token symbol = take();
            left = join(Expression::Binary, symbol, {left, binary(level->second)});
        }
    }
    ExpressionRef unary() {
        Nesting nesting(*this);
        static const std::set<std::string> symbols = {"+", "-", "!", "~", "++", "--", "*", "&"};
        if (peek().kind == Token::Symbol && symbols.count(peek().text)) {
            const Token symbol = take();
            return join(Expression::Unary, symbol, {unary()});
        }
        // (float4)a, and (Vertex){a, b}
        if (is("(") && is_type_next(1)) {
            size_t after = is("metal", 1) ? 4 : 2;
            if (is(")", after)) {
                auto cast = make(Expression::Construct);
                take();
                cast->type = type_name();
                expect(")");
                cast->operands = {is("{") ? braces() : unary()};
                return postfix(cast);
            }
        }
        return postfix(primary());
    }
    ExpressionRef postfix(ExpressionRef left) {
        for (;;) {
            if (is(".") || is("->")) {
                const bool is_pointer = is("->");
                Token symbol = take();
                if (is_pointer) left = join(Expression::Unary, {Token::Symbol, "*", symbol.at}, {left});
                symbol.text = take_name();
                left = join(is("(") ? Expression::Method : Expression::Member, symbol, {left});
                if (is("(")) {
                    for (auto &argument : call_arguments()) left->operands.push_back(argument);
                }
            } else if (is("[")) {
                const Token symbol = take();
                left = join(Expression::Index, symbol, {left, expression()});
                expect("]");
            } else if (is("++") || is("--")) {
                const Token symbol = take();
                left = join(Expression::Postfix, symbol, {left});
            } else {
                return left;
            }
        }
    }
    std::vector<ExpressionRef> call_arguments() {
        std::vector<ExpressionRef> result;
        expect("(");
        if (accept(")")) return result;
        do {
            result.push_back(is("{") ? braces() : assignment());
        } while (accept(","));
        expect(")");
        return result;
    }
    ExpressionRef braces() {
        Nesting nesting(*this);
        auto result = make(Expression::Braces);
        expect("{");
        while (!is("}")) {
            if (accept(".")) {
                result->names.push_back(take_name());
                expect("=");
            }
            result->operands.push_back(is("{") ? braces() : assignment());
            if (!accept(",")) break;
        }
        expect("}");
        if (!result->names.empty() && result->names.size() != result->operands.size()) throw Failure(result->at, "either all or no members can have names");
        return result;
    }
    ExpressionRef primary() {
        if (is("(")) return in_parentheses();
        if (peek().kind == Token::Number) return number();
        if (peek().kind != Token::Name) fail("expected an expression" + (is_at_end() ? std::string() : " before '" + peek().text + "'"));
        if (is("true") || is("false")) {
            auto result = make(Expression::Number);
            result->literal = Expression::IsBool;
            result->number = take().text == "true";
            return result;
        }
        if (is_type_next()) {
            auto result = make(Expression::Construct);
            result->type = type_name();
            if (is("{")) {
                result->operands = {braces()};
            } else {
                result->operands = call_arguments();
            }
            return result;
        }
        auto result = make(Expression::Name);
        result->text = take_name();
        // Names such as coord::normalized keep the last two parts. There is only one
        // kind of each function here, which is neither the fast nor the precise one.
        while (accept("::")) {
            const bool is_known = result->text == "metal" || result->text == "fast" || result->text == "precise";
            result->text = (is_known ? "" : result->text + "::") + take_name();
        }
        if (result->text == "as_type" && accept("<")) {
            result->type = type_name();
            close_angle();
        }
        if (is("(")) {
            result->kind = Expression::Call;
            result->operands = call_arguments();
        }
        return result;
    }
    ExpressionRef number() {
        auto result = make(Expression::Number);
        const Token token = take();
        std::string text = token.text;
        const bool is_hex = text.size() > 1 && (text[1] == 'x' || text[1] == 'X');
        const auto cut = [&](const char *letters) {
            const bool has = !text.empty() && std::string(letters).find(text.back()) != std::string::npos;
            if (has) text.pop_back();
            return has;
        };
        const bool is_real = !is_hex && text.find_first_of(".eEfFhH") != std::string::npos;
        bool is_valid;
        if (is_real) {
            result->literal = cut("hH") ? Expression::IsHalf : Expression::IsFloat;
            cut("fF");
            // Not strtod, because the user's language may write numbers with a comma.
            std::istringstream stream(text);
            stream.imbue(std::locale::classic());
            stream >> result->real;
            is_valid = !stream.fail() && stream.peek() == std::istringstream::traits_type::eof();
        } else {
            if (cut("uU")) result->literal = Expression::IsUInt;
            if (cut("lL")) throw Failure(token.at, "numbers of 64 bits are not supported by Idunn");
            char *end;
            result->number = std::strtoull(text.c_str(), &end, 0);
            is_valid = end != text.c_str() && !*end;
            // As in C++, a hexadecimal number that is too large for int has no sign.
            if (result->number > INT32_MAX) result->literal = Expression::IsUInt;
            if (result->number > UINT32_MAX) throw Failure(token.at, "numbers of 64 bits are not supported by Idunn");
        }
        if (!is_valid) throw Failure(token.at, "invalid number '" + token.text + "'");
        return result;
    }
};

} // namespace

Source parse(const std::string &text) { return Parser(text).parse(); }

} // namespace Compiler
