// Lab-only shim: YSFGateway's Log.h includes nlohmann/json.hpp for its MQTT/JSON logger, which the FCS cross-check
// does not use. This declares just enough for Log.h to compile; nothing of it is linked into the application.
#pragma once
namespace nlohmann { struct json {}; }
