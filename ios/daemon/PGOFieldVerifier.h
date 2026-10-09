#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PGOFieldVerifier : NSObject

// Returns nil when the field cannot be identified. An empty NSString is a
// positive observation of an empty accessibility value, not an OCR guess.
+ (nullable NSString *)exactTextFromElements:(NSArray<NSDictionary *> *)elements;
+ (BOOL)keyboardVisibleInElements:(NSArray<NSDictionary *> *)elements;

// Some Pokémon GO builds expose no enumerable AX tree while a direct hit
// test at the focused edit field still returns its exact user-input label.
// `fieldObserved` distinguishes a positively observed empty field from a
// failed query. The caller must only pass the calibrated name-field point.
+ (nullable NSString *)exactTextFromPointHit:(nullable NSDictionary *)result
                               fieldObserved:(BOOL *)fieldObserved;

// The field remains AX-readable after the keyboard is dismissed, so it must
// never be used as keyboard proof.  This accepts only the calibrated keyboard
// toolbar point and an exact localized Done label.
+ (BOOL)keyboardVisibleFromPointHit:(nullable NSDictionary *)result;

@end

NS_ASSUME_NONNULL_END
