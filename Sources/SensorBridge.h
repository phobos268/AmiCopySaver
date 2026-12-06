#ifndef SensorBridge_h
#define SensorBridge_h
#include <stdint.h>

/// Fills names/values with up to `max` temperature sensors. Returns count.
/// names: buffer of max*64 chars.
int sb_read_temperatures(char *names, double *values, int max);

/// Reads a single SMC key (e.g. "Tp01"). Returns 1 on success.
int sb_smc_read(const char *key, double *value);
/// Lists SMC keys starting with prefix whose value decodes as a number. keys: max*5 chars.
int sb_smc_list(const char prefix, char *keys, double *values, int max);

#endif
