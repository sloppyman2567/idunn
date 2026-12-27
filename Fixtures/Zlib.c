// Compresses and decompresses with our zlib. The first argument is the name of a
// new file. Returns 42, or 1 after printing the line of a failed check.
typedef unsigned long size_t;
typedef struct {
    const unsigned char *next_in;
    unsigned avail_in;
    unsigned long total_in;
    unsigned char *next_out;
    unsigned avail_out;
    unsigned long total_out;
    const char *msg;
    void *state, *zalloc, *zfree, *opaque;
    int data_type;
    unsigned long adler, reserved;
} z_stream;
typedef struct gzFile_s *gzFile;
typedef unsigned read_function(void *argument, const unsigned char **data);
typedef int write_function(void *argument, unsigned char *data, unsigned size);
int printf(const char *pattern, ...);
void *memset(void *to, int value, size_t size);
void *memcpy(void *to, const void *from, size_t size);
int memcmp(const void *left, const void *right, size_t size);
int strcmp(const char *left, const char *right);
int deflateInit2_(z_stream *stream, int level, int method, int window_bits, int memory_level,
                  int strategy, const char *version, int size);
int deflate(z_stream *stream, int flush);
int deflateEnd(z_stream *stream);
int deflateSetDictionary(z_stream *stream, const void *data, unsigned size);
int inflateInit2_(z_stream *stream, int window_bits, const char *version, int size);
int inflate(z_stream *stream, int flush);
int inflateEnd(z_stream *stream);
int inflateCopy(z_stream *to, z_stream *from);
int inflateSetDictionary(z_stream *stream, const void *data, unsigned size);
int inflateBackInit_(z_stream *stream, int window_bits, void *window, const char *version, int size);
int inflateBack(z_stream *stream, read_function *read, void *read_argument, write_function *write,
                void *write_argument);
int inflateBackEnd(z_stream *stream);
unsigned long compressBound(unsigned long size);
int compress2(void *out, unsigned long *out_size, const void *in, unsigned long size, int level);
int uncompress(void *out, unsigned long *out_size, const void *in, unsigned long size);
unsigned long crc32(unsigned long value, const void *data, unsigned size);
unsigned long adler32(unsigned long value, const void *data, unsigned size);
unsigned long crc32_combine(unsigned long first, unsigned long second, long size);
unsigned long adler32_combine(unsigned long first, unsigned long second, long size);
gzFile gzopen(const char *path, const char *mode);
int gzclose(gzFile file);
int gzread(gzFile file, void *buffer, unsigned size);
int gzwrite(gzFile file, const void *data, unsigned size);
int gzprintf(gzFile file, const char *pattern, ...);
char *gzgets(gzFile file, char *text, int size);
int gzungetc(int c, gzFile file);
long gzseek(gzFile file, long offset, int from);
int gzeof(gzFile file);
int gzdirect(gzFile file);

#define CHECK(condition)                                                                           \
    do {                                                                                           \
        if (!(condition)) {                                                                        \
            printf("line %d: %s\n", __LINE__, #condition);                                         \
            return 0;                                                                              \
        }                                                                                          \
    } while (0)
#define VERSION "1.2.12", (int)sizeof(z_stream)
enum { FINISH = 4, STREAM_END = 1, NEED_DICTIONARY = 2, DATA_ERROR = -3, BUFFER_ERROR = -5 };

// Larger than the parts that the host copies. Half shrinks and half does not.
enum { SIZE = 300000, ROOM = SIZE + SIZE / 4 };
static unsigned char data[SIZE], packed[ROOM], result[SIZE + 1];

static int check_checksums(void) {
    CHECK(crc32(0, "123456789", 9) == 0xcbf43926 && adler32(1, "Wikipedia", 9) == 0x11e60398);
    CHECK(crc32(0, 0, 0) == 0 && adler32(0, 0, 0) == 1);
    CHECK(crc32_combine(crc32(0, data, 1000), crc32(0, data + 1000, SIZE - 1000), SIZE - 1000) ==
          crc32(0, data, SIZE));
    CHECK(adler32_combine(adler32(1, data, 1000), adler32(1, data + 1000, SIZE - 1000),
                          SIZE - 1000) == adler32(1, data, SIZE));
    return 1;
}

static int check_blocks(void) {
    for (int level = 0; level < 10; level++) {
        unsigned long size = compressBound(SIZE / 2), all = SIZE;
        CHECK(size < ROOM && compress2(packed, &size, data + SIZE / 2, SIZE / 2, level) == 0);
        CHECK(uncompress(result, &all, packed, size) == 0 && all == SIZE / 2);
        CHECK(memcmp(result, data + SIZE / 2, all) == 0);
        all = SIZE / 2 - 1;
        CHECK(uncompress(result, &all, packed, size) == BUFFER_ERROR);
        all = SIZE;
        CHECK(uncompress(result, &all, packed, size - 5) == DATA_ERROR);
    }
    return 1;
}

static unsigned read_part(void *place, const unsigned char **part) {
    *part = packed + *(unsigned long *)place;
    *(unsigned long *)place += 1000;
    return 1000;
}
static int write_part(void *place, unsigned char *part, unsigned size) {
    memcpy(result + *(unsigned long *)place, part, size);
    *(unsigned long *)place += size;
    return 0;
}

// Small buffers, a dictionary, a copied stream and damaged data. The window bits
// choose the format: zlib, gzip or neither.
static int check_streams(int window_bits) {
    z_stream stream, copy, *in = &stream;
    memset(&stream, 0, sizeof stream);
    CHECK(deflateInit2_(&stream, 6, 8, window_bits, 8, 0, VERSION) == 0);
    if (window_bits == 15) CHECK(deflateSetDictionary(&stream, data, 5000) == 0);
    stream.next_in = data;
    stream.avail_in = SIZE;
    stream.next_out = packed;
    int code;
    do {
        stream.avail_out = 777;
        code = deflate(&stream, FINISH);
    } while (code == 0);
    unsigned long size = stream.total_out;
    // zlib counts the dictionary too.
    CHECK(code == STREAM_END && stream.total_in == SIZE + (window_bits == 15 ? 5000 : 0));
    CHECK(size < SIZE && stream.data_type == 0 && stream.next_in == data + SIZE);
    CHECK(stream.next_out == packed + size && deflateEnd(&stream) == 0 && !stream.state);
    CHECK(deflateEnd(&stream) == -2);

    memset(&stream, 0, sizeof stream);
    CHECK(inflateInit2_(&stream, window_bits, VERSION) == 0);
    in->next_in = packed;
    in->next_out = result;
    do {
        unsigned long left = packed + size - in->next_in;
        if (!in->avail_in) in->avail_in = left < 999 ? left : 999;
        in->avail_out = 5000;
        code = inflate(in, 0);
        if (code == NEED_DICTIONARY) {
            CHECK(inflateSetDictionary(in, data, 4999) == DATA_ERROR);
            code = inflateSetDictionary(in, data, 5000);
        }
        if (in == &stream && in->total_out > SIZE / 3) {
            CHECK(inflateCopy(&copy, in) == 0 && inflateEnd(in) == 0);
            in = &copy;
        }
    } while (code == 0);
    CHECK(code == STREAM_END && in->total_out == SIZE && in->next_in == packed + size);
    CHECK(memcmp(result, data, SIZE) == 0 && inflateEnd(in) == 0);

    if (window_bits < 0) {
        unsigned char window[32768];
        unsigned long from = 0, to = 0;
        memset(&stream, 0, sizeof stream);
        memset(result, 0, SIZE);
        CHECK(inflateBackInit_(&stream, 15, window, VERSION) == 0);
        CHECK(inflateBack(&stream, read_part, &from, write_part, &to) == STREAM_END);
        CHECK(to == SIZE && memcmp(result, data, SIZE) == 0 && inflateBackEnd(&stream) == 0);
        return 1;
    }
    packed[0] ^= 1;
    memset(&stream, 0, sizeof stream);
    CHECK(inflateInit2_(&stream, window_bits, VERSION) == 0);
    stream.next_in = packed;
    stream.avail_in = 100;
    stream.next_out = result;
    stream.avail_out = SIZE;
    CHECK(inflate(&stream, 0) == DATA_ERROR && strcmp(stream.msg, "incorrect header check") == 0);
    CHECK(inflateEnd(&stream) == 0);
    return 1;
}

static int check_files(const char *path) {
    char line[32];
    gzFile file = gzopen(path, "wb9");
    CHECK(file && gzwrite(file, data, SIZE) == SIZE && gzseek(file, 10, 1) == SIZE + 10);
    CHECK(gzprintf(file, "%d %s\nlast", 42, "lines") == 13 && gzclose(file) == 0);
    file = gzopen(path, "ab"); // a second member
    CHECK(file && gzwrite(file, " line", 5) == 5 && gzclose(file) == 0);

    file = gzopen(path, "rb");
    CHECK(file && gzread(file, result, SIZE) == SIZE && memcmp(result, data, SIZE) == 0);
    CHECK(gzread(file, line, 10) == 10 && !line[0] && !line[9]);
    CHECK(gzungetc('!', file) == '!' && gzgets(file, line, 32) && strcmp(line, "!42 lines\n") == 0);
    CHECK(gzgets(file, line, 32) && strcmp(line, "last line") == 0 && gzeof(file));
    CHECK(gzseek(file, 1000, 0) == 1000 && gzread(file, line, 9) == 9);
    CHECK(memcmp(line, data + 1000, 9) == 0 && !gzeof(file) && !gzdirect(file) && gzclose(file) == 0);

    file = gzopen(path, "wT"); // not compressed
    CHECK(file && gzwrite(file, "plain", 5) == 5 && gzclose(file) == 0);
    file = gzopen(path, "r");
    CHECK(gzdirect(file) && gzgets(file, line, 32) && strcmp(line, "plain") == 0);
    return gzclose(file) == 0;
}

int main(int count, char **arguments) {
    unsigned long random = 88172645463325252;
    for (int i = 0; i < SIZE; i++) {
        random ^= random << 13;
        random ^= random >> 7;
        random ^= random << 17;
        data[i] = i < SIZE / 2 ? "\1\2compress me"[random % 14] : random >> 20;
    }
    return count == 2 && check_checksums() && check_blocks() && check_streams(15) &&
                   check_streams(31) && check_streams(-15) && check_files(arguments[1])
               ? 42
               : 1;
}
