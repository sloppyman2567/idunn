// getopt and getopt_long, with the rules of the macOS manual pages.
#include "LibSystem.h"

EXPORT char *optarg;
EXPORT int optind = 1, opterr = 1, optopt = '?', optreset;

enum { NO_ARGUMENT, REQUIRED_ARGUMENT, OPTIONAL_ARGUMENT };
struct option {
    const char *name;
    int has_argument;
    int *flag;
    int value;
};

static char *rest; // of a group of short options such as -xvf

static void complain(const char *format, const char *text, int size) {
    if (!opterr) return;
    fprintf(__stderrp, "%s: ", getprogname());
    fprintf(__stderrp, format, size, text);
    fputc('\n', __stderrp);
}

// `quiet` starts with ':': no messages, and ':' for a missing argument.
static int parse_short(int count, char *const *arguments, const char *known, int quiet) {
    optopt = (unsigned char)*rest++;
    const char *option = optopt == ':' ? NULL : strchr(known, optopt);
    if (!option || optopt == ';' || optopt == '-') {
        if (!*rest) optind++, rest = NULL;
        char letter = (char)optopt;
        if (!quiet) complain("illegal option -- %.*s", &letter, 1);
        return '?';
    }
    if (option[1] != ':') {
        if (!*rest) optind++, rest = NULL;
        return optopt;
    }
    optarg = NULL;
    if (*rest) {
        optarg = rest;
    } else if (option[2] != ':') {
        if (++optind >= count) {
            rest = NULL;
            char letter = (char)optopt;
            if (!quiet) complain("option requires an argument -- %.*s", &letter, 1);
            return quiet ? ':' : '?';
        }
        optarg = arguments[optind];
    }
    optind++;
    rest = NULL;
    return optopt;
}

static int start(void) {
    if (optreset || optind == 0) {
        optreset = 0;
        rest = NULL;
        if (!optind) optind = 1;
        return 1;
    }
    return 0;
}

EXPORT int getopt(int count, char *const *arguments, const char *known) {
    start();
    optarg = NULL;
    if (!rest) {
        if (optind >= count) return -1;
        char *argument = arguments[optind];
        if (argument[0] != '-' || !argument[1]) return -1;
        if (argument[1] == '-' && !argument[2]) {
            optind++;
            return -1;
        }
        rest = argument + 1;
    }
    return parse_short(count, arguments, known, known[0] == ':');
}

static int parse_long(int count, char *const *arguments, const struct option *options, int *index,
                      const char *name, int quiet, int only) {
    size_t size = 0;
    while (name[size] && name[size] != '=') size++;
    int found = -1, exact = 0, ambiguous = 0;
    for (int i = 0; options[i].name; i++) {
        if (strncmp(options[i].name, name, size)) continue;
        if (strlen(options[i].name) == size) {
            found = i;
            exact = 1;
            break;
        }
        // A short form may stand for only one meaning.
        if (found < 0) {
            found = i;
        } else if (options[i].has_argument != options[found].has_argument ||
                   options[i].flag != options[found].flag ||
                   options[i].value != options[found].value) {
            ambiguous = 1;
        }
    }
    if (found < 0 && only) return -2; // perhaps short options
    optind++;
    optopt = 0;
    if (ambiguous && !exact) {
        if (!quiet) complain("option `%.*s' is ambiguous", name, (int)size);
        return '?';
    }
    if (found < 0) {
        if (!quiet) complain("unrecognized option `--%.*s'", name, (int)size);
        return '?';
    }
    const struct option *option = &options[found];
    optopt = option->flag ? 0 : option->value;
    if (name[size] == '=') {
        if (option->has_argument == NO_ARGUMENT) {
            if (!quiet) complain("option `--%.*s' doesn't allow an argument", name, (int)size);
            return '?';
        }
        optarg = (char *)name + size + 1;
    } else if (option->has_argument == REQUIRED_ARGUMENT) {
        if (optind >= count) {
            if (!quiet) complain("option `--%.*s' requires an argument", name, (int)size);
            return quiet ? ':' : '?';
        }
        optarg = arguments[optind++];
    }
    if (index) *index = found;
    if (!option->flag) return option->value;
    *option->flag = option->value;
    return 0;
}

// Move the arguments from..middle behind middle..end.
static void swap_blocks(char **arguments, int from, int middle, int end) {
    for (; middle < end; from++, middle++) {
        char *moved = arguments[middle];
        memmove(&arguments[from + 1], &arguments[from], (size_t)(middle - from) * sizeof(char *));
        arguments[from] = moved;
    }
}

static int parse(int count, char *const *constant, const char *known, const struct option *options,
                 int *index, int only) {
    // Other arguments that stand before options move behind them, unless the
    // program or the user asks for the POSIX order.
    static int skipped_from = -1, skipped_to = -1;
    char **arguments = (char **)constant;
    if (start()) skipped_from = skipped_to = -1;
    int in_order = *known == '-';
    int stop = *known == '+' || getenv("POSIXLY_CORRECT") != NULL;
    if (*known == '-' || *known == '+') known++;
    int quiet = *known == ':';
    optarg = NULL;

    if (!rest) {
        if (skipped_from >= 0 && optind > skipped_to) {
            // Options were read after the skipped ones: bring them forward.
            int options_read = optind - skipped_to;
            swap_blocks(arguments, skipped_from, skipped_to, optind);
            skipped_from += options_read;
            skipped_to = optind;
        }
        while (optind < count && (arguments[optind][0] != '-' || !arguments[optind][1])) {
            if (in_order) {
                optarg = arguments[optind++];
                return 1;
            }
            if (stop) break;
            if (skipped_from < 0) skipped_from = optind;
            skipped_to = ++optind;
        }
        int at_end = optind >= count || arguments[optind][0] != '-' || !arguments[optind][1];
        if (!at_end && strcmp(arguments[optind], "--") == 0) {
            optind++;
            if (skipped_from >= 0) {
                swap_blocks(arguments, skipped_from, skipped_to, optind);
                skipped_from += optind - skipped_to;
            }
            at_end = 1;
        }
        if (at_end) {
            if (skipped_from >= 0) optind = skipped_from;
            skipped_from = skipped_to = -1;
            return -1;
        }
        char *argument = arguments[optind];
        if (options && (argument[1] == '-' || only)) {
            int two = argument[1] == '-';
            int result = parse_long(count, arguments, options, index, argument + 1 + two, quiet,
                                    only && !two);
            if (result != -2) return result;
        }
        rest = argument + 1;
    }
    return parse_short(count, arguments, known, quiet);
}

EXPORT int getopt_long(int count, char *const *arguments, const char *known,
                       const struct option *options, int *index) {
    return parse(count, arguments, known, options, index, 0);
}
EXPORT int getopt_long_only(int count, char *const *arguments, const char *known,
                            const struct option *options, int *index) {
    return parse(count, arguments, known, options, index, 1);
}
