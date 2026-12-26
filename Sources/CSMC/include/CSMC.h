#ifndef CSMC_H
#define CSMC_H

#include <stdbool.h>
#include <stdint.h>

/// Opens the connection to the SMC. Safe to call more than once.
bool smc_open(void);

/// Reads a sensor as a number. `key` is a four-character SMC name such as "F0Ac".
/// Returns false if the sensor doesn't exist or isn't numeric.
bool smc_read(const char *key, double *value);

/// Changes a setting. macOS only allows this for root, so only the fan helper uses it.
/// Returns 0 on success, otherwise the error code from the kernel or the SMC.
int32_t smc_write(const char *key, double value);

#endif
