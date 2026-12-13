// NUKE BOY original portions only: GPL-2.0-or-later with FBNeo linking exception (Web/legal/FBNeo-Linking-Exception.txt).
#pragma once
#include <stdint.h>
#include <stddef.h>
typedef struct NBArcade NBArcade;
NBArcade *nb_create(const uint8_t *rom, size_t len);
void nb_free(NBArcade *a);
int nb_frame(NBArcade *a, uint32_t input, uint32_t *pixels, float *samples);
size_t nb_state_size(void);
void nb_save(NBArcade *a, void *data);
void nb_load(NBArcade *a, const void *data);
#include <stdbool.h>
bool nf_open(const char *path);
void nf_close(void);
int nf_frame(uint32_t input,uint32_t *pixels,float *samples);
int nf_width(void);
int nf_height(void);
double nf_fps(void);
double nf_rate(void);
size_t nf_size(void);
bool nf_save(void *data,size_t len);
bool nf_load(const void *data,size_t len);
