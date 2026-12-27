// Start and end, errors, time, events, input devices and locks.
#include "Sdl2.h"

// Errors of our own functions. A call to the host replaces them.
static const char *own_error;

int set_error(const char *text) {
    own_error = text;
    return -1;
}

EXPORT const char *SDL_GetError(void) {
    static char text[1024];
    if (own_error) return own_error;
    return (const char *)HOST_WITH_TEXT(SDL_GetError, text, sizeof text).first;
}

EXPORT void SDL_ClearError(void) { own_error = ""; }

// Events that carry a pointer to the host's memory stay off.
static int start(int result) {
    enum { DROPFILE = 0x1000, DROPCOMPLETE = 0x1003, SYSWMEVENT = 0x201 };
    for (int type = DROPFILE; type <= DROPCOMPLETE; type++) HOST(SDL_EventState, type, 0);
    HOST(SDL_EventState, SYSWMEVENT, 0);
    own_error = NULL;
    return result;
}

EXPORT int SDL_Init(uint32_t flags) { return start((int)HOST(SDL_Init, flags)); }
EXPORT int SDL_InitSubSystem(uint32_t flags) { return start((int)HOST(SDL_InitSubSystem, flags)); }
EXPORT uint32_t SDL_WasInit(uint32_t flags) { return (uint32_t)HOST(SDL_WasInit, flags); }
EXPORT void SDL_QuitSubSystem(uint32_t flags) { HOST(SDL_QuitSubSystem, flags); }
EXPORT void SDL_Quit(void) {
    close_audio();
    HOST(SDL_Quit);
}

EXPORT int SDL_SetHint(const char *name, const char *value) {
    return (int)HOST(SDL_SetHint, (long)name, (long)value);
}

EXPORT int SDL_ShowSimpleMessageBox(uint32_t flags, const char *title, const char *message,
                                    void *window) {
    return (int)HOST(SDL_ShowSimpleMessageBox, flags, (long)title, (long)message, (long)window);
}

EXPORT char *SDL_GetPrefPath(const char *organization, const char *program) {
    char *path = malloc(4096);
    if (path && !HOST_WITH_TEXT(SDL_GetPrefPath, path, 4096, (long)organization, (long)program)
                     .first) {
        free(path);
        path = NULL;
    }
    return path;
}

EXPORT void SDL_free(void *memory) { free(memory); }

// Time

EXPORT uint32_t SDL_GetTicks(void) { return (uint32_t)HOST(SDL_GetTicks); }

EXPORT void SDL_Delay(uint32_t milliseconds) {
    // In steps, so that sound goes on during a long wait.
    uint32_t start = SDL_GetTicks();
    for (;;) {
        pump_audio();
        uint32_t passed = SDL_GetTicks() - start;
        if (passed >= milliseconds) break;
        uint32_t rest = milliseconds - passed;
        HOST(SDL_Delay, rest < 10 ? rest : 10);
    }
}

// Events

EXPORT void SDL_PumpEvents(void) {
    pump_audio();
    HOST(SDL_PumpEvents);
}

EXPORT int SDL_PollEvent(SDL_Event *event) {
    pump_audio();
    return (int)HOST(SDL_PollEvent, (long)event);
}

EXPORT int SDL_WaitEvent(SDL_Event *event) {
    while (!SDL_PollEvent(event)) SDL_Delay(5);
    return 1;
}

EXPORT int SDL_PeepEvents(SDL_Event *events, int count, int action, uint32_t first,
                          uint32_t last) {
    if (count < 0) return set_error("a negative number of events");
    return (int)HOST(SDL_PeepEvents, (long)events, count, action, first, last);
}

EXPORT int SDL_GetKeyFromScancode(int scancode) {
    return (int)HOST(SDL_GetKeyFromScancode, scancode);
}
EXPORT const char *SDL_GetKeyName(int key) {
    static char text[64];
    return (const char *)HOST_WITH_TEXT(SDL_GetKeyName, text, sizeof text, key).first;
}
EXPORT int SDL_GetModState(void) { return (int)HOST(SDL_GetModState); }
EXPORT uint32_t SDL_GetMouseState(int *x, int *y) {
    return (uint32_t)HOST(SDL_GetMouseState, (long)x, (long)y);
}
EXPORT uint32_t SDL_GetRelativeMouseState(int *x, int *y) {
    return (uint32_t)HOST(SDL_GetRelativeMouseState, (long)x, (long)y);
}
EXPORT int SDL_SetRelativeMouseMode(int enabled) {
    return (int)HOST(SDL_SetRelativeMouseMode, enabled);
}
EXPORT void SDL_WarpMouseInWindow(void *window, int x, int y) {
    HOST(SDL_WarpMouseInWindow, (long)window, x, y);
}
EXPORT int SDL_IsTextInputActive(void) { return (int)HOST(SDL_IsTextInputActive); }
EXPORT void SDL_StartTextInput(void) { HOST(SDL_StartTextInput); }
EXPORT void SDL_StopTextInput(void) { HOST(SDL_StopTextInput); }

// Joysticks and game controllers

typedef struct {
    uint8_t data[16];
} SDL_JoystickGUID;

EXPORT int SDL_NumJoysticks(void) { return (int)HOST(SDL_NumJoysticks); }
EXPORT void *SDL_JoystickOpen(int index) { return (void *)HOST(SDL_JoystickOpen, index); }
EXPORT void SDL_JoystickClose(void *joystick) { HOST(SDL_JoystickClose, (long)joystick); }
EXPORT int SDL_JoystickEventState(int state) { return (int)HOST(SDL_JoystickEventState, state); }
EXPORT int16_t SDL_JoystickGetAxis(void *joystick, int axis) {
    return (int16_t)HOST(SDL_JoystickGetAxis, (long)joystick, axis);
}
EXPORT uint8_t SDL_JoystickGetButton(void *joystick, int button) {
    return (uint8_t)HOST(SDL_JoystickGetButton, (long)joystick, button);
}
EXPORT uint8_t SDL_JoystickGetHat(void *joystick, int hat) {
    return (uint8_t)HOST(SDL_JoystickGetHat, (long)joystick, hat);
}
EXPORT int SDL_JoystickNumAxes(void *joystick) {
    return (int)HOST(SDL_JoystickNumAxes, (long)joystick);
}
EXPORT int SDL_JoystickNumHats(void *joystick) {
    return (int)HOST(SDL_JoystickNumHats, (long)joystick);
}
EXPORT const char *SDL_JoystickName(void *joystick) {
    static char text[256];
    return (const char *)HOST_WITH_TEXT(SDL_JoystickName, text, sizeof text, (long)joystick).first;
}

static SDL_JoystickGUID guid_from(struct pair halves) {
    SDL_JoystickGUID guid;
    memcpy(&guid, &halves, sizeof guid);
    return guid;
}
EXPORT SDL_JoystickGUID SDL_JoystickGetDeviceGUID(int index) {
    return guid_from(HOST_WITH_TEXT(SDL_JoystickGetDeviceGUID, NULL, 0, index));
}
EXPORT SDL_JoystickGUID SDL_JoystickGetGUIDFromString(const char *text) {
    return guid_from(HOST_WITH_TEXT(SDL_JoystickGetGUIDFromString, NULL, 0, (long)text));
}
EXPORT void SDL_JoystickGetGUIDString(SDL_JoystickGUID guid, char *text, int size) {
    long halves[2];
    memcpy(halves, &guid, sizeof guid);
    if (size > 0) HOST(SDL_JoystickGetGUIDString, halves[0], halves[1], (long)text, size);
}

EXPORT int SDL_IsGameController(int index) { return (int)HOST(SDL_IsGameController, index); }
EXPORT void *SDL_GameControllerOpen(int index) {
    return (void *)HOST(SDL_GameControllerOpen, index);
}
EXPORT void SDL_GameControllerClose(void *controller) {
    HOST(SDL_GameControllerClose, (long)controller);
}
EXPORT int SDL_GameControllerEventState(int state) {
    return (int)HOST(SDL_GameControllerEventState, state);
}
EXPORT int16_t SDL_GameControllerGetAxis(void *controller, int axis) {
    return (int16_t)HOST(SDL_GameControllerGetAxis, (long)controller, axis);
}
EXPORT uint8_t SDL_GameControllerGetButton(void *controller, int button) {
    return (uint8_t)HOST(SDL_GameControllerGetButton, (long)controller, button);
}
EXPORT const char *SDL_GameControllerName(void *controller) {
    static char text[256];
    return (const char *)HOST_WITH_TEXT(SDL_GameControllerName, text, sizeof text,
                                        (long)controller)
        .first;
}
EXPORT int SDL_GameControllerTypeForIndex(int index) {
    return (int)HOST(SDL_GameControllerTypeForIndex, index);
}

// Locks. The guest has one thread, so a lock is always free. What another
// thread would signal comes from a sound callback, so waiting runs those.

EXPORT void *SDL_CreateMutex(void) { return malloc(1); }
EXPORT void SDL_DestroyMutex(void *mutex) { free(mutex); }
EXPORT int SDL_LockMutex(void *mutex) {
    (void)mutex;
    return 0;
}
EXPORT int SDL_UnlockMutex(void *mutex) {
    (void)mutex;
    return 0;
}
EXPORT void *SDL_CreateCond(void) { return malloc(1); }
EXPORT void SDL_DestroyCond(void *condition) { free(condition); }
EXPORT int SDL_CondSignal(void *condition) {
    (void)condition;
    return 0;
}
EXPORT int SDL_CondWait(void *condition, void *mutex) {
    (void)condition;
    (void)mutex;
    SDL_Delay(1); // callers check what they wait for again, as SDL2 asks
    return 0;
}
