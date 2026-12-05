#include "RoomCommon.h"
#include <stddef.h>

_Static_assert(sizeof(RoomVertex) == 48, "RoomVertex must be exactly 48 bytes");
_Static_assert(offsetof(RoomVertex, position) == 0, "position offset must be 0");
_Static_assert(offsetof(RoomVertex, normal) == 12, "normal offset must be 12");
_Static_assert(offsetof(RoomVertex, color) == 24, "color offset must be 24");
_Static_assert(offsetof(RoomVertex, uv) == 40, "uv offset must be 40");
_Static_assert(sizeof(RoomFrameUniforms) == 224, "RoomFrameUniforms must match MSL layout (224 bytes)");
_Static_assert(sizeof(RoomDrawUniforms) == 144, "RoomDrawUniforms must match MSL layout (144 bytes)");
