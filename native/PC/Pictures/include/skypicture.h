// Reads a PNG or JPEG with the computer's own libraries: libpng and libjpeg-turbo on Linux, Windows' reader there.
#pragma once
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
/// Rows from the top, four bytes a pixel in red, green, blue, alpha order, alpha not multiplied in. Null if unreadable.
uint8_t *sky_picture_read(const uint8_t *data, size_t length, int *width, int *height);
void sky_picture_free(uint8_t *pixels);
#ifdef __cplusplus
}
#endif
