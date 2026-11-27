// Use opaque native handles to avoid platform header dependencies.
#define EGL_NO_PLATFORM_SPECIFIC_TYPES
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES3/gl3.h>
#ifdef __APPLE__
#include <dlfcn.h>
#endif
