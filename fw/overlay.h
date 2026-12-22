#ifndef OVERLAY_H
#define OVERLAY_H
#include "fatfs/ff.h"
int overlay_load(const char *path);     // an .art file into the SRAM; 0 if it can't (uses scratch)
#endif
