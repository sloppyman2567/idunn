// A C++ program against our libc++. The library that LIBRARY makes throws and
// catches across two images. Returns 42, or the line of the check that failed.
#include <algorithm>
#include <any>
#include <atomic>
#include <charconv>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <exception>
#include <filesystem>
#include <format>
#include <fstream>
#include <functional>
#include <future>
#include <iomanip>
#include <iostream>
#include <locale>
#include <map>
#include <memory>
#include <mutex>
#include <numeric>
#include <random>
#include <regex>
#include <shared_mutex>
#include <sstream>
#include <string>
#include <thread>
#include <typeinfo>
#include <unordered_map>
#include <variant>
#include <vector>

struct Shape {
    virtual ~Shape() {}
    virtual int sides() const = 0;
};
struct Square : Shape {
    int sides() const override { return 4; }
};
struct Failure : std::runtime_error {
    int code;
    Failure(const char *text, int code) : std::runtime_error(text), code(code) {}
};
#define EXPORT __attribute__((visibility("default")))
EXPORT Shape *make_square();
EXPORT void throw_failure(int code);
EXPORT int call_and_catch(void (*function)());

#ifdef LIBRARY

Shape *make_square() { return new Square; }
void throw_failure(int code) { throw Failure("from the library", code); }
int call_and_catch(void (*function)()) {
    try {
        function();
    } catch (const std::logic_error &error) {
        return (int)std::string(error.what()).size();
    }
    return -1;
}

#else

#define CHECK(...)                                                                                                     \
    if (!(__VA_ARGS__)) return __LINE__

static std::atomic<int> alive; // threads have objects of their own
struct Counted {
    Counted() { alive++; }
    Counted(const Counted &) { alive++; }
    ~Counted() { alive--; }
};
static std::string order;
struct Early {
    Early() { order += "early"; }
} early;

static void deep(int depth) {
    Counted counted;
    std::string text(100, 'x');
    if (!depth) throw_failure((int)text.size());
    deep(depth - 1);
}

static int check_exceptions() {
    try {
        deep(5);
        return __LINE__;
    } catch (const Failure &failure) {
        CHECK(failure.code == 100 && std::string(failure.what()) == "from the library" && alive == 0);
    }
    CHECK(call_and_catch([] { throw std::invalid_argument("four"); }) == 4);
    CHECK(call_and_catch([] {}) == -1);

    // Kept, thrown again elsewhere, and one inside another.
    std::exception_ptr kept;
    try {
        try {
            throw 7;
        } catch (...) {
            kept = std::current_exception();
            std::throw_with_nested(std::runtime_error("outer"));
        }
    } catch (const std::exception &error) {
        int inner = 0;
        try {
            std::rethrow_if_nested(error);
        } catch (int value) {
            inner = value;
        }
        CHECK(inner == 7);
    }
    int found = 0;
    std::thread([&] {
        try {
            std::rethrow_exception(kept);
        } catch (int value) {
            found = value;
        }
    }).join();
    CHECK(found == 7 && std::uncaught_exceptions() == 0);
    try {
        (void)std::vector<int>().at(3);
        return __LINE__;
    } catch (const std::out_of_range &) {
    }
    try {
        (void)::operator new((size_t)1 << 62);
        return __LINE__;
    } catch (const std::bad_alloc &) {
    }
    return 0;
}

static int check_types() {
    std::unique_ptr<Shape> shape(make_square());
    const Shape &made = *shape;
    CHECK(made.sides() == 4 && dynamic_cast<const Square *>(&made) && typeid(made) == typeid(Square));
    std::any any = std::string("any");
    CHECK(std::any_cast<std::string>(any) == "any" && !std::any_cast<int>(&any));
    std::variant<int, std::string> variant = "text";
    CHECK(variant.index() == 1 && std::get<std::string>(variant) == "text");
    std::function<int(int)> twice = [](int value) { return value * 2; };
    CHECK(twice(21) == 42 && order == "early");
    return 0;
}

static int check_text() {
    std::ostringstream out;
    out << std::setw(6) << 42 << '|' << std::hex << 255 << '|' << std::fixed << std::setprecision(3) << 3.14159 << '|'
        << std::boolalpha << true << '|' << 1e100L;
    CHECK(out.str().substr(0, 22) == "    42|ff|3.142|true|1");
    std::istringstream in("12 3.5 word 0x1f");
    int whole, hex;
    double real;
    std::string word;
    in >> whole >> real >> word >> std::hex >> hex;
    CHECK(in && whole == 12 && real == 3.5 && word == "word" && hex == 31);
    std::wostringstream wide;
    wide << L"wide " << 1.5 << L' ' << std::to_wstring(7);
    CHECK(wide.str() == L"wide 1.5 7" && std::stoi(L"-12x") == -12 && std::stod(L"2.25") == 2.25);
    CHECK(std::stod("1e-3") == 0.001 && std::to_string(1.5) == "1.500000" && std::to_string(-7) == "-7");
    CHECK(std::format("{:>5}|{:.2f}|{:#x}|{}", "ab", 2.0 / 3, 255, 0.1) == "   ab|0.67|0xff|0.1");
    char buffer[64];
    auto end = std::to_chars(buffer, buffer + sizeof buffer, 0.1 + 0.2).ptr;
    double back = 0;
    auto parsed = std::from_chars(buffer, end, back);
    CHECK(std::string(buffer, end) == "0.30000000000000004" && back == 0.1 + 0.2 && parsed.ptr == end);
    std::smatch match;
    std::string text = "key=value";
    CHECK(std::regex_match(text, match, std::regex("(\\w+)=(\\w+)")) && match[2] == "value");
    CHECK(std::isalpha('x', std::locale()) && std::toupper('x', std::locale::classic()) == 'X');
    CHECK(std::locale().name() == "C" && std::use_facet<std::numpunct<char>>(std::locale()).decimal_point() == '.');
    try {
        std::locale missing("xx_YY");
        return __LINE__;
    } catch (const std::runtime_error &) {
    }
    std::tm date{};
    date.tm_year = 126, date.tm_mon = 11, date.tm_mday = 27;
    std::ostringstream day;
    day << std::put_time(&date, "%Y-%m-%d %b");
    CHECK(day.str() == "2026-12-27 Dec");
    return 0;
}

static int check_containers() {
    std::map<std::string, int> tree;
    std::unordered_map<std::string, int> table;
    for (int i = 0; i < 1000; i++) tree[std::to_string(i)] = table[std::to_string(i)] = i;
    CHECK(tree.size() == 1000 && tree.begin()->first == "0" && tree["999"] == 999 && table["500"] == 500);
    std::mt19937 random(5489);
    random.discard(9999);
    CHECK(random() == 4123659995u);
    std::vector<int> numbers(1000);
    std::iota(numbers.begin(), numbers.end(), 0);
    std::shuffle(numbers.begin(), numbers.end(), random);
    std::sort(numbers.begin(), numbers.end());
    CHECK(numbers[0] == 0 && numbers[999] == 999);
    std::random_device device;
    CHECK(device() != device() || device() != device());
    return 0;
}

static thread_local Counted per_thread;
static Counted &once() {
    static Counted counted;
    return counted;
}

static int check_threads() {
    std::mutex mutex;
    std::shared_mutex shared;
    std::condition_variable changed;
    std::once_flag flag;
    std::atomic<int> total = 0, calls = 0;
    std::atomic<int> gate = 0;
    std::atomic<long long> wide_gate = 0;
    int plain = 0;
    std::vector<std::thread> threads;
    for (int i = 0; i < 4; i++) {
        threads.emplace_back([&] {
            (void)&per_thread, (void)&once();
            gate.wait(0);
            wide_gate.wait(0);
            std::call_once(flag, [&] { calls++; });
            for (int k = 0; k < 1000; k++) {
                std::lock_guard lock(mutex);
                plain++;
            }
            std::shared_lock lock(shared);
            total += 1;
            changed.notify_all();
        });
    }
    gate = 1;
    gate.notify_all();
    wide_gate = 1;
    wide_gate.notify_all();
    {
        std::unique_lock lock(mutex);
        CHECK(changed.wait_for(lock, std::chrono::seconds(20), [&] { return total == 4 || !lock; }) || total == 4);
    }
    for (auto &thread : threads) thread.join();
    CHECK(plain == 4000 && calls == 1 && alive == 1);
    auto future = std::async(std::launch::async, [] { return 6; });
    std::promise<int> promise;
    std::thread([&] { promise.set_exception(std::make_exception_ptr(Failure("promise", 3))); }).detach();
    int code = 0;
    try {
        (void)promise.get_future().get();
    } catch (const Failure &failure) {
        code = failure.code;
    }
    CHECK(future.get() == 6 && code == 3);
    auto start = std::chrono::steady_clock::now();
    std::this_thread::sleep_for(std::chrono::milliseconds(20));
    CHECK(std::chrono::steady_clock::now() - start >= std::chrono::milliseconds(20));
    std::timed_mutex timed;
    timed.lock();
    bool got = true;
    std::thread([&] { got = timed.try_lock_for(std::chrono::milliseconds(5)); }).join();
    CHECK(!got);
    return 0;
}

static int check_files(const char *folder) {
    namespace fs = std::filesystem;
    fs::path base = fs::path(folder) / "files";
    CHECK(fs::create_directories(base / "a/b") && fs::is_directory(base / "a"));
    std::ofstream(base / "a/text") << "line one\nline two\n";
    CHECK(fs::file_size(base / "a/text") == 18 && fs::copy_file(base / "a/text", base / "copy"));
    std::ifstream in(base / "copy");
    std::string line, last;
    int lines = 0;
    while (std::getline(in, line)) lines++, last = line;
    CHECK(lines == 2 && last == "line two");
    fs::create_symlink("copy", base / "link");
    CHECK(fs::read_symlink(base / "link") == "copy" && fs::equivalent(base / "link", base / "copy"));
    size_t entries = 0;
    for (const auto &entry : fs::recursive_directory_iterator(base)) entries += entry.path().has_filename();
    CHECK(entries == 5);
    auto time = fs::file_time_type::clock::now() - std::chrono::hours(1);
    fs::last_write_time(base / "copy", time);
    auto distance = fs::last_write_time(base / "copy") - time;
    CHECK(distance < std::chrono::milliseconds(1) && distance > std::chrono::milliseconds(-1));
    fs::rename(base / "copy", base / "moved");
    std::error_code error;
    CHECK(!fs::exists(base / "copy") && !fs::remove(base / "nothing", error) && !error);
    (void)fs::file_size(base / "nothing", error);
    CHECK(error == std::errc::no_such_file_or_directory && error.message() == "No such file or directory");
    try {
        fs::rename(base / "nothing", base / "other");
        return __LINE__;
    } catch (const fs::filesystem_error &failure) {
        CHECK(failure.path1() == base / "nothing");
    }
    CHECK(fs::space(base).capacity > 0 && fs::canonical(base / "a/../moved").filename() == "moved");
    CHECK(fs::remove_all(base) == 6 && !fs::exists(base));
    return 0;
}

int main(int count, char **arguments) {
    int line = check_exceptions();
    if (!line) line = check_types();
    if (!line) line = check_text();
    if (!line) line = check_containers();
    if (!line) line = check_threads();
    if (!line) line = check_files(count > 1 ? arguments[1] : ".");
    if (line) std::printf("line %d failed\n", line);
    std::cout << "cout " << 1.25 << std::endl;
    std::wcout << L"wcout" << std::endl;
    return line ? 1 : 42;
}
#endif
