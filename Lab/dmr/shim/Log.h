// Sustituto mínimo de Log.h de MMDVMHost para el contraste de laboratorio (evita depender de nlohmann/json y MQTT).
#if !defined(LOG_H)
#define LOG_H
#include <ctime>
#include <cstdio>
#include <cstring>
#include <string>
#include <sys/time.h>
#define LogDebug(fmt, ...)   Log(1U, fmt, ##__VA_ARGS__)
#define LogMessage(fmt, ...) Log(2U, fmt, ##__VA_ARGS__)
#define LogInfo(fmt, ...)    Log(3U, fmt, ##__VA_ARGS__)
#define LogWarning(fmt, ...) Log(4U, fmt, ##__VA_ARGS__)
#define LogError(fmt, ...)   Log(5U, fmt, ##__VA_ARGS__)
#define LogFatal(fmt, ...)   Log(6U, fmt, ##__VA_ARGS__)
extern void Log(unsigned int level, const char* fmt, ...);
#endif
