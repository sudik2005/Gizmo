#ifndef CSENSORS_H
#define CSENSORS_H

/// One sensor as macOS lists it.
typedef struct {
    char name[64];
    /// How the SMC stores the value, such as "flt ". Empty for the other kind of sensor.
    char type[5];
    /// NAN if it can't be read as a number.
    double value;
} SensorReading;

/// Every SMC key that starts with this letter: T for temperatures, F for fans. Takes about a tenth of a
/// second, so not for every reading. Returns how many were written to `list`.
int sensors_scan_smc(char first, SensorReading *list, int capacity);

/// Every temperature sensor macOS offers outside the SMC. Just as slow.
int sensors_scan_hid(SensorReading *list, int capacity);

/// Hottest of the sensors outside the SMC whose names start with this, or NAN. Remembers which ones they
/// are, so it is quick after the first time. Only call it from one thread at a time.
double sensors_hottest_hid(const char *prefix);

#endif
