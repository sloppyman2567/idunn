// Terminal settings and pseudo-terminals (termios.h, util.h). The kernel does
// the work through ioctl (sys/ttycom.h).
#include "LibSystem.h"

enum { TCSASOFT = 0x10, CIGNORE = 1 };
#define TIOCFLUSH 0x80047410
#define TIOCGETA 0x40487413
#define TIOCSETA 0x80487414
#define TIOCPTYUNLK 0x20007452
#define TIOCPTYGNAME 0x40807453
#define TIOCPTYGRANT 0x20007454
#define TIOCDRAIN 0x2000745e
#define TIOCSCTTY 0x20007461
#define TIOCGSID 0x40047463
#define TIOCSWINSZ 0x80087467
#define TIOCSPGRP 0x80047476
#define TIOCGPGRP 0x40047477
#define TIOCCBRK 0x2000747a
#define TIOCSBRK 0x2000747b

struct termios {
    unsigned long input, output, control, local; // flags
    unsigned char characters[20];
    unsigned long input_speed, output_speed;
};

EXPORT int tcgetattr(int fd, struct termios *settings) { return ioctl(fd, TIOCGETA, settings); }
EXPORT int tcsetattr(int fd, int when, const struct termios *settings) {
    struct termios copy = *settings;
    if (when & TCSASOFT) copy.control |= CIGNORE;
    when &= ~TCSASOFT;
    if (when < 0 || when > 2) {
        errno = EINVAL;
        return -1;
    }
    // Now, after all output, or after it without the waiting input.
    return ioctl(fd, TIOCSETA + (unsigned)when, &copy);
}

EXPORT unsigned long cfgetispeed(const struct termios *settings) { return settings->input_speed; }
EXPORT unsigned long cfgetospeed(const struct termios *settings) { return settings->output_speed; }
EXPORT int cfsetispeed(struct termios *settings, unsigned long speed) {
    settings->input_speed = speed;
    return 0;
}
EXPORT int cfsetospeed(struct termios *settings, unsigned long speed) {
    settings->output_speed = speed;
    return 0;
}
EXPORT int cfsetspeed(struct termios *settings, unsigned long speed) {
    settings->input_speed = settings->output_speed = speed;
    return 0;
}
// Every byte passes as it is, one at a time, and no key does anything special.
EXPORT void cfmakeraw(struct termios *settings) {
    enum { IGNBRK = 1, OTHER_INPUT = 0x27fe, OPOST = 1, CSIZE = 0x300, PARENB = 0x1000 };
    enum { CS8 = 0x300, CREAD = 0x800, VMIN = 16, VTIME = 17 };
    settings->input = (settings->input & ~(unsigned long)OTHER_INPUT) | IGNBRK;
    settings->output &= ~(unsigned long)OPOST;
    settings->control = (settings->control & ~(unsigned long)(CSIZE | PARENB)) | CS8 | CREAD;
    // ECHO, ECHOE, ECHOK, ECHONL, ISIG, ICANON, IEXTEN, TOSTOP, PENDIN, NOFLSH
    settings->local &= ~0xa040059eul;
    settings->characters[VMIN] = 1;
    settings->characters[VTIME] = 0;
}

EXPORT int tcdrain(int fd) { return ioctl(fd, TIOCDRAIN, 0L); }
EXPORT int tcflush(int fd, int which) {
    if (which < 1 || which > 3) {
        errno = EINVAL;
        return -1;
    }
    return ioctl(fd, TIOCFLUSH, &which); // TCIFLUSH and so on are FREAD and FWRITE
}
EXPORT int tcflow(int fd, int action) {
    static const unsigned requests[] = {0x2000746f, 0x2000746e, 0x20007480, 0x20007481};
    if (action < 1 || action > 4) {
        errno = EINVAL;
        return -1;
    }
    return ioctl(fd, requests[action - 1], 0L);
}
EXPORT int tcsendbreak(int fd, int length) {
    (void)length;
    if (ioctl(fd, TIOCSBRK, 0L)) return -1;
    sleep_for(0, 400000000);
    return ioctl(fd, TIOCCBRK, 0L);
}

EXPORT int tcgetpgrp(int fd) {
    int group;
    return ioctl(fd, TIOCGPGRP, &group) ? -1 : group;
}
EXPORT int tcsetpgrp(int fd, int group) { return ioctl(fd, TIOCSPGRP, &group); }
EXPORT int tcgetsid(int fd) {
    int session;
    return ioctl(fd, TIOCGSID, &session) ? -1 : session;
}

static char own_terminal[] = "/dev/tty";
EXPORT char *ctermid(char *name) {
    return name ? memcpy(name, own_terminal, sizeof own_terminal) : own_terminal;
}

EXPORT int posix_openpt(int flags) { return open("/dev/ptmx", flags); }
EXPORT int grantpt(int fd) { return ioctl(fd, TIOCPTYGRANT, 0L); }
EXPORT int unlockpt(int fd) { return ioctl(fd, TIOCPTYUNLK, 0L); }
EXPORT int ptsname_r(int fd, char *name, size_t size) {
    char path[128];
    if (!name) errno = EINVAL;
    if (!name || ioctl(fd, TIOCPTYGNAME, path)) return -1;
    if (strlen(path) >= size) {
        errno = ERANGE;
        return -1;
    }
    memcpy(name, path, strlen(path) + 1);
    return 0;
}
EXPORT char *ptsname(int fd) {
    static char name[128];
    return ptsname_r(fd, name, sizeof name) ? NULL : name;
}

EXPORT int openpty(int *main, int *other, char *name, const struct termios *settings,
                   const void *size) {
    enum { O_NOCTTY = 0x20000 };
    char path[128];
    int first = posix_openpt(O_RDWR | O_NOCTTY), second = -1;
    if (first < 0) return -1;
    if (!grantpt(first) && !unlockpt(first) && !ptsname_r(first, path, sizeof path))
        second = open(path, O_RDWR | O_NOCTTY);
    if (second < 0) {
        int error = errno;
        close(first);
        errno = error;
        return -1;
    }
    if (settings) tcsetattr(second, 2, settings);
    if (size) ioctl(second, TIOCSWINSZ, size);
    if (name) memcpy(name, path, strlen(path) + 1);
    *main = first;
    *other = second;
    return 0;
}
int setsid(void);
int fork(void);
// Make a terminal the one of this process, for a new session.
EXPORT int login_tty(int fd) {
    setsid();
    if (ioctl(fd, TIOCSCTTY, 0L)) return -1;
    for (int standard = 0; standard < 3; standard++) dup2(fd, standard);
    if (fd > 2) close(fd);
    return 0;
}
EXPORT int forkpty(int *main, char *name, const struct termios *settings, const void *size) {
    int other;
    if (openpty(main, &other, name, settings, size)) return -1;
    int child = fork();
    if (!child) {
        close(*main);
        if (login_tty(other)) _exit(1);
        return 0;
    }
    int error = errno;
    close(other);
    if (child < 0) close(*main);
    errno = error;
    return child;
}
