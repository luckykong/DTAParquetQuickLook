// Settings stored in config.json, shared by the settings window (Host) and the
// render service. Resources/data_preview.py keeps the same defaults and ranges
// for the settings it uses; tests/test_data_preview.py checks that they match.

#import <Foundation/Foundation.h>

// X(key, type, default, minimum, maximum)
#define PREVIEW_NUMBER_SETTINGS(X) \
    X(timeout_seconds, int, 15, 5, 60) \
    X(initial_rows, int, 50, 10, 1000) \
    X(extended_rows, int, 500, 50, 10000) \
    X(max_full_rows, int, 2000, 0, 50000) \
    X(max_full_cells, int, 100000, 1000, 500000) \
    X(significant_digits, int, 10, 3, 17) \
    X(max_text_width, int, 32, 8, 400) \
    X(stats_top_n, int, 5, 1, 50) \
    X(font_size, float, 11.5, 8, 24) \
    X(window_width, int, 1200, 500, 3000) \
    X(window_height, int, 760, 300, 2000)

// X(key, default)
#define PREVIEW_BOOL_SETTINGS(X) \
    X(show_metadata, YES) \
    X(show_stats, YES) \
    X(highlight_missing, NO)

// X(key, default); the choices are listed where they are used.
#define PREVIEW_CHOICE_SETTINGS(X) \
    X(value_label_mode, "code") \
    X(theme, "auto")

typedef struct {
    const char *key;
    BOOL isInteger;
    double defaultValue;
    double minimum;
    double maximum;
} PreviewNumberSetting;

#define PREVIEW_IS_INTEGER_int YES
#define PREVIEW_IS_INTEGER_float NO
#define PREVIEW_NUMBER_ENTRY(key, type, def, min, max) \
    { #key, PREVIEW_IS_INTEGER_##type, def, min, max },

static const PreviewNumberSetting PreviewNumberSettings[] = {
    PREVIEW_NUMBER_SETTINGS(PREVIEW_NUMBER_ENTRY)
};
static const NSUInteger PreviewNumberSettingCount =
    sizeof(PreviewNumberSettings) / sizeof(PreviewNumberSettings[0]);

static inline PreviewNumberSetting PreviewNumberSettingForKey(NSString *key) {
    for (NSUInteger index = 0; index < PreviewNumberSettingCount; index++) {
        if (strcmp(PreviewNumberSettings[index].key, key.UTF8String) == 0) {
            return PreviewNumberSettings[index];
        }
    }
    NSCAssert(NO, @"Unknown setting %@", key);
    return (PreviewNumberSetting){0};
}

// The configured number, clamped to its range; the default when it is absent
// or not a number.
static inline double PreviewNumberValue(NSDictionary *config, NSString *key) {
    PreviewNumberSetting setting = PreviewNumberSettingForKey(key);
    id value = config[key];
    if (![value isKindOfClass:[NSNumber class]]) return setting.defaultValue;
    double number = MIN(MAX([value doubleValue], setting.minimum), setting.maximum);
    return setting.isInteger ? floor(number) : number;
}
