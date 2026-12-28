// Host.c: one device of the host's for each queue. Numbers of formats are SDL's.
#pragma once

typedef __UINT8_TYPE__ uint8_t;
typedef __UINT16_TYPE__ uint16_t;
typedef __UINT32_TYPE__ uint32_t;

enum { SOUND_FLOAT = 0x100, SOUND_BIG_ENDIAN = 0x1000, SOUND_SIGNED = 0x8000 }; // and the bits of a sample

// Returns 0 if the computer has no sound.
uint32_t audio_open(int rate, uint16_t format, uint8_t channels, uint16_t frames);
void audio_close(uint32_t device);
void audio_pause(uint32_t device, _Bool pauses); // a new one is paused
void audio_write(uint32_t device, const void *bytes, uint32_t size);
uint32_t audio_waiting(uint32_t device); // bytes that it has not taken yet
void audio_clear(uint32_t device);
