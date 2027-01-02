// The graphics chip through Vulkan 1.3, as a small set of plain C calls for the Swift module named Metal to stand on.
// Calls may come from any thread, but each list of commands belongs to one thread at a time.
// Nothing here counts who still uses a thing: the Swift side keeps whatever a list of commands needs until it is done.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct sky_buffer sky_buffer;
typedef struct sky_texture sky_texture;
typedef struct sky_pipeline sky_pipeline;
typedef struct sky_list sky_list;

/// To draw to a window, say so before sky_open: what the window system needs of Vulkan, and how to make its surface.
void sky_window(const char *const *needed, int count, uint64_t (*surface)(void *instance, void *user), void *user);
/// Puts a picture on the window when the list is handed in, stretched to fit. width, height: the window's, in pixels.
void sky_present(sky_list *, sky_texture *from, int width, int height);
/// Finds the best graphics chip. False, with the reason in `why`, if there is none that will do.
bool sky_open(char *why, size_t room);
const char *sky_name(void);

sky_buffer *sky_buffer_make(size_t length);
void *sky_buffer_memory(sky_buffer *);
void sky_buffer_free(sky_buffer *);

enum { SKY_2D, SKY_2D_SMOOTH, SKY_3D };
enum { SKY_READ = 1, SKY_WRITE = 2, SKY_DRAW = 4 };
/// format: as MTLPixelFormat counts them in Types.swift. passing: never outlives a drawing pass, so needs no memory where the chip allows.
sky_texture *sky_texture_make(int kind, int format, int width, int height, int depth, int sizes, int samples, int usage, bool passing);
/// Copies at once, and reaches the chip with the next list of commands handed in from any thread.
void sky_texture_fill(sky_texture *, int size, int x, int y, int w, int h, const void *from, size_t row);
void sky_texture_free(sky_texture *);

/// What a shader takes: kind 0 numbers, 1 a list in memory, 2 a picture, 3 a picture to write on.
typedef struct { int slot, binding, kind; bool solid; } sky_slot; // solid: a picture with depth
typedef struct { bool repeat_x, repeat_y, smooth_sizes, compares; float steep; } sky_sampler;
typedef struct { const uint32_t *code; size_t bytes; const sky_slot *slots; int slot_count; const sky_sampler *samplers; int sampler_count; const char *name; } sky_shader;
enum { SKY_COPY, SKY_BLEND, SKY_BRIGHTEN };
typedef struct { sky_shader vertex, fragment; bool has_fragment; int colors[4], color_count, depth, samples, mix; bool leafy, set_leafy; } sky_drawing;
sky_pipeline *sky_pipeline_draw(const sky_drawing *, char *why, size_t room);
sky_pipeline *sky_pipeline_compute(const sky_shader *, char *why, size_t room);
void sky_pipeline_free(sky_pipeline *);

sky_list *sky_list_begin(void);
enum { SKY_KEEP, SKY_CLEAR, SKY_ANY };
typedef struct { sky_texture *to, *resolved; int load; bool store; float clear[4]; } sky_target;
void sky_pass_begin(sky_list *, const sky_target *colors, int count, const sky_target *depth);
void sky_pass_end(sky_list *);
void sky_compute_begin(sky_list *);
void sky_compute_end(sky_list *);

void sky_use(sky_list *, sky_pipeline *);
/// compare: 0 always, 1 less, 2 greater, 3 greater or equal
void sky_depth(sky_list *, int compare, bool write);
void sky_cull(sky_list *, bool back, bool counter_clockwise);
void sky_clamp(sky_list *, bool on);
/// stage: 0 vertex or compute, 1 fragment
void sky_set_bytes(sky_list *, int stage, int slot, const void *, size_t);
void sky_set_buffer(sky_list *, int stage, int slot, sky_buffer *, size_t offset);
void sky_set_texture(sky_list *, int stage, int slot, sky_texture *);
void sky_draw(sky_list *, bool strip, int first, int count, int copies);
void sky_draw_indexed(sky_list *, sky_buffer *, size_t offset, bool wide, int count, int copies);
void sky_dispatch(sky_list *, int x, int y, int z);

void sky_sizes(sky_list *, sky_texture *);
void sky_copy(sky_list *, sky_texture *from, int size, int x, int y, int w, int h, sky_texture *to, int to_size, int to_x, int to_y);
void sky_copy_out(sky_list *, sky_texture *from, int size, int w, int h, sky_buffer *to, size_t offset, size_t row);

/// Hands the list in. It must then be waited for, and freed.
bool sky_list_commit(sky_list *);
/// seconds: how long the chip worked on it. False if the chip gave up.
bool sky_list_wait(sky_list *, double *seconds);
void sky_list_free(sky_list *);
#ifdef __cplusplus
}
#endif
