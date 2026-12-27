// Colors and pairs of them.
#include "Curses.h"

EXPORT int COLORS, COLOR_PAIRS;

static const short basic[8][3] = {{0, 0, 0},     {680, 0, 0},   {0, 680, 0},   {680, 680, 0},
                                  {0, 0, 680},   {680, 0, 680}, {0, 680, 680}, {680, 680, 680}};

API(_Bool, has_colors)(void) {
    return cur_term && VALUE(max_colors) > 0 && VALUE(max_pairs) > 0 &&
           (TEXT(set_a_foreground) || TEXT(set_foreground)) &&
           (TEXT(set_a_background) || TEXT(set_background)) && TEXT(orig_pair);
}
API(_Bool, can_change_color)(void) {
    return cur_term && FLAG(can_change) && TEXT(initialize_color);
}
API(int, start_color)(void) {
    if (!screen) return ERR;
    if (screen->has_colors) return OK;
    if (!has_colors()) return ERR;
    int colors = VALUE(max_colors), pairs = VALUE(max_pairs);
    screen->pairs = calloc((size_t)pairs, sizeof *screen->pairs);
    screen->colors = calloc((size_t)colors, sizeof *screen->colors);
    if (!screen->pairs || !screen->colors) return ERR;
    for (int i = 0; i < colors; i++) {
        memcpy(screen->colors[i], basic[i % 8], sizeof *screen->colors);
        // The second eight are the bright ones.
        for (int j = 0; j < 3 && i % 16 >= 8; j++) screen->colors[i][j] = basic[i % 8][j] ? 1000 : 0;
    }
    screen->pairs[0] = screen->standard_pair;
    screen->has_colors = 1;
    screen->foreground = screen->background = 0; // not known
    COLORS = screen->color_count = colors;
    COLOR_PAIRS = screen->pair_count = pairs;
    send_capability(TEXT(orig_pair));
    screen->foreground = screen->background = -1;
    return OK;
}
API(int, assume_default_colors)(int foreground, int background) {
    if (!screen || !has_colors()) return ERR;
    screen->own_default = 1;
    screen->standard_pair = (struct color_pair){(short)foreground, (short)background};
    if (screen->has_colors) screen->pairs[0] = screen->standard_pair;
    return OK;
}
API(int, use_default_colors)(void) { return assume_default_colors(-1, -1); }

API(int, init_pair)(short pair, short foreground, short background) {
    if (!screen || !screen->has_colors || pair < 1 || pair >= screen->pair_count) return ERR;
    int least = screen->own_default ? -1 : 0;
    if (foreground < least || background < least || foreground >= screen->color_count ||
        background >= screen->color_count)
        return ERR;
    struct color_pair new = {foreground, background}, *old = &screen->pairs[pair];
    if (old->foreground == foreground && old->background == background) return OK;
    *old = new;
    // What is on the screen with this pair has to change too.
    for (int y = 0; y < screen->lines; y++) {
        for (int x = 0; x < screen->columns; x++) {
            struct cell *cell = &screen->current->_line[y].cells[x];
            if (cell->pair != pair) continue;
            cell->pair = -2;
            touch(screen->current, y, x, x);
        }
    }
    return OK;
}
API(int, pair_content)(short pair, short *foreground, short *background) {
    if (!screen || !screen->has_colors || pair < 0 || pair >= screen->pair_count) return ERR;
    *foreground = screen->pairs[pair].foreground;
    *background = screen->pairs[pair].background;
    return OK;
}
API(int, init_color)(short color, short red, short green, short blue) {
    if (!screen || !can_change_color() || color < 0 || color >= screen->color_count || red < 0 ||
        green < 0 || blue < 0 || red > 1000 || green > 1000 || blue > 1000)
        return ERR;
    memcpy(screen->colors[color], (short[]){red, green, blue}, sizeof *screen->colors);
    send_capability(
        tparm(TEXT(initialize_color), (long)color, (long)red, (long)green, (long)blue));
    return OK;
}
API(int, color_content)(short color, short *red, short *green, short *blue) {
    if (!screen || !screen->has_colors || color < 0 || color >= screen->color_count) return ERR;
    *red = screen->colors[color][0];
    *green = screen->colors[color][1];
    *blue = screen->colors[color][2];
    return OK;
}

API(int, PAIR_NUMBER)(int attributes) { return (int)(((attr_t)attributes & A_COLOR) >> 8); }
int color_pair(int pair) __asm__("_COLOR_PAIR");
EXPORT int color_pair(int pair) { return (int)COLOR_PAIR(pair); }
