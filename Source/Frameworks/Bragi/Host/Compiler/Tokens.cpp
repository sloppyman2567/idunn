// Tokens and the preprocessor.
#include "Syntax.h"

#include <cctype>
#include <cstdlib>

namespace Compiler {
namespace {

using Tokens = std::vector<Token>;

class Reader {
  public:
    explicit Reader(const std::string &source) : text(source) {
        // The default of iOS 17 and macOS 14 is Metal 3.1.
        macros["__METAL_VERSION__"] = {{Token::Number, "310", {}}};
        macros["__METAL__"] = {{Token::Number, "1", {}}};
    }

    Tokens read() {
        Tokens result;
        while (skip_space(true)) {
            if (text[at] == '#' && is_line_start) {
                directive();
                continue;
            }
            is_line_start = false;
            Token token = next();
            if (is_active()) expand(token, result, {});
        }
        if (!conditions.empty()) throw Failure(position(), "unterminated conditional directive");
        result.push_back({Token::End, "", position()});
        return result;
    }

  private:
    enum { MOST_TOKENS = 1 << 22 };
    int expanded = 0;
    const std::string &text;
    size_t at = 0, line_start = 0;
    int line = 1;
    bool is_line_start = true;
    std::map<std::string, Tokens> macros;
    // For each open #if: whether this part counts, and whether an earlier one did.
    struct Condition {
        bool is_active, was_active, is_outer_active;
    };
    std::vector<Condition> conditions;

    Position position() const { return {line, static_cast<int>(at - line_start) + 1}; }
    bool is_active() const { return conditions.empty() || conditions.back().is_active; }
    char peek(size_t after = 0) const { return at + after < text.size() ? text[at + after] : '\0'; }

    void new_line() {
        at++;
        line++;
        line_start = at;
    }

    // Space, comments and continued lines. False at the end of the text, or of the
    // line if that matters.
    bool skip_space(bool over_lines) {
        for (;;) {
            char c = peek();
            if (at >= text.size()) return false;
            if (c == '\n') {
                if (!over_lines) return false;
                new_line();
                is_line_start = true;
            } else if (c == '\\' && (peek(1) == '\n' || (peek(1) == '\r' && peek(2) == '\n'))) {
                at += peek(1) == '\r' ? 2 : 1;
                new_line();
            } else if (std::isspace(static_cast<unsigned char>(c)) || c == '\0') {
                // Clang only warns about a zero, and Unity's own shaders end in one.
                at++;
            } else if (c == '/' && peek(1) == '/') {
                while (at < text.size() && peek() != '\n') at++;
            } else if (c == '/' && peek(1) == '*') {
                const Position start = position();
                at += 2;
                while (!(peek() == '*' && peek(1) == '/')) {
                    if (at >= text.size()) throw Failure(start, "unterminated comment");
                    if (peek() == '\n') {
                        new_line();
                    } else {
                        at++;
                    }
                }
                at += 2;
            } else {
                return true;
            }
        }
    }

    Token next() {
        Token token{Token::Symbol, "", position()};
        const size_t start = at;
        const auto is_word = [](char c) { return std::isalnum(static_cast<unsigned char>(c)) || c == '_'; };
        if (std::isdigit(static_cast<unsigned char>(peek())) || (peek() == '.' && std::isdigit(static_cast<unsigned char>(peek(1))))) {
            token.kind = Token::Number;
            const bool is_hex = peek() == '0' && (peek(1) == 'x' || peek(1) == 'X');
            while (is_word(peek()) || peek() == '.' ||
                   ((peek() == '+' || peek() == '-') && !is_hex && (text[at - 1] == 'e' || text[at - 1] == 'E'))) {
                at++;
            }
        } else if (is_word(peek())) {
            token.kind = Token::Name;
            while (is_word(peek())) at++;
        } else {
            static const char *const symbols[] = {"<<=", ">>=", "...", "<<", ">>", "<=", ">=", "==", "!=", "&&", "||", "+=", "-=",
                                                  "*=",  "/=",  "%=",  "&=", "|=", "^=", "++", "--", "->", "::"};
            size_t length = 1;
            for (const char *symbol : symbols) {
                const std::string candidate = symbol;
                if (text.compare(at, candidate.size(), candidate) == 0) {
                    length = candidate.size();
                    break;
                }
            }
            at += length;
        }
        token.text = text.substr(start, at - start);
        return token;
    }

    // A macro does not expand itself again.
    void expand(const Token &token, Tokens &result, std::set<std::string> inside) {
        // A few macros that repeat each other could take all memory, or all time if they
        // are empty in the end.
        if (++expanded > MOST_TOKENS) throw Failure(token.at, "the source is too long after its macros are replaced");
        const auto macro = token.kind == Token::Name ? macros.find(token.text) : macros.end();
        if (macro == macros.end() || !inside.insert(token.text).second) {
            result.push_back(token);
            return;
        }
        for (Token part : macro->second) {
            part.at = token.at;
            expand(part, result, inside);
        }
    }

    void directive() {
        const Position start = position();
        at++;
        Tokens words;
        while (skip_space(false)) {
            // A name in <> or quotes is no token, and only #include has one.
            if (!words.empty() && words[0].text == "include") {
                at++;
            } else {
                words.push_back(next());
            }
        }
        if (words.empty()) return;
        const std::string name = words[0].text;
        words.erase(words.begin());
        const auto need_name = [&] {
            if (words.empty() || words[0].kind != Token::Name) throw Failure(start, "macro name missing");
            return words[0].text;
        };
        if (name == "if" || name == "ifdef" || name == "ifndef") {
            const bool is_outer = is_active();
            bool holds = false;
            if (is_outer) holds = name == "if" ? evaluate(words, start) : macros.count(need_name()) == (name == "ifdef" ? 1 : 0);
            conditions.push_back({holds, holds, is_outer});
        } else if (name == "else" || name == "elif" || name == "endif") {
            if (conditions.empty()) throw Failure(start, "#" + name + " without #if");
            Condition &condition = conditions.back();
            if (name == "endif") {
                conditions.pop_back();
            } else {
                const bool may = condition.is_outer_active && !condition.was_active;
                condition.is_active = may && (name == "else" || evaluate(words, start));
                condition.was_active |= condition.is_active;
            }
        } else if (!is_active()) {
            return;
        } else if (name == "define") {
            const std::string macro = need_name();
            const bool has_arguments = words.size() > 1 && words[1].text == "(" && words[1].at.line == words[0].at.line &&
                                       words[1].at.column == words[0].at.column + static_cast<int>(macro.size());
            if (has_arguments) throw Failure(start, "macros with arguments are not supported by Idunn");
            macros[macro] = Tokens(words.begin() + 1, words.end());
        } else if (name == "undef") {
            macros.erase(need_name());
        } else if (name == "line") {
            // For the next line.
            if (words.empty() || words[0].kind != Token::Number) throw Failure(start, "#line needs a number");
            line = static_cast<int>(std::strtol(words[0].text.c_str(), nullptr, 10)) - 1;
        } else if (name == "error") {
            throw Failure(start, "#error");
        }
        // #include can only name Metal's own headers, and #pragma asks for nothing that matters here.
    }

    // The condition of #if: whole numbers, and unknown names are zero.
    bool evaluate(const Tokens &words, Position start) {
        Tokens tokens;
        for (size_t i = 0; i < words.size(); i++) {
            if (words[i].text != "defined") {
                expand(words[i], tokens, {});
                continue;
            }
            const bool has_parentheses = i + 1 < words.size() && words[i + 1].text == "(";
            const size_t name = i + (has_parentheses ? 2 : 1);
            if (name >= words.size()) throw Failure(start, "macro name missing");
            tokens.push_back({Token::Number, macros.count(words[name].text) ? "1" : "0", words[name].at});
            i = name + (has_parentheses ? 1 : 0);
        }
        size_t next = 0;
        const long result = operation(tokens, next, 0, start);
        if (next != tokens.size()) throw Failure(start, "invalid preprocessor expression");
        return result != 0;
    }
    long operation(const Tokens &tokens, size_t &next, int least, Position start) {
        if (next >= tokens.size()) throw Failure(start, "expected value in expression");
        const Token &first = tokens[next++];
        long left = 0;
        if (first.text == "!" || first.text == "-") {
            left = operation(tokens, next, 10, start);
            left = first.text == "!" ? !left : -left;
        } else if (first.text == "(") {
            left = operation(tokens, next, 0, start);
            if (next >= tokens.size() || tokens[next++].text != ")") throw Failure(start, "expected ')'");
        } else if (first.kind == Token::Number) {
            left = std::strtol(first.text.c_str(), nullptr, 0);
        }
        static const std::map<std::string, int> levels = {{"||", 1}, {"&&", 2}, {"==", 3}, {"!=", 3}, {"<", 4}, {">", 4},
                                                          {"<=", 4}, {">=", 4}, {"+", 5},  {"-", 5},  {"*", 6}};
        while (next < tokens.size()) {
            const auto level = levels.find(tokens[next].text);
            if (level == levels.end() || level->second <= least) break;
            next++;
            const long right = operation(tokens, next, level->second, start);
            const std::string &symbol = level->first;
            left = symbol == "||"   ? left || right
                   : symbol == "&&" ? left && right
                   : symbol == "==" ? left == right
                   : symbol == "!=" ? left != right
                   : symbol == "<"  ? left < right
                   : symbol == ">"  ? left > right
                   : symbol == "<=" ? left <= right
                   : symbol == ">=" ? left >= right
                   : symbol == "+"  ? left + right
                   : symbol == "-"  ? left - right
                                    : left * right;
        }
        return left;
    }
};

} // namespace

std::vector<Token> read_tokens(const std::string &source) { return Reader(source).read(); }

} // namespace Compiler
