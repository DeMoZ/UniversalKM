#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// A virtual display of the Mac (openspec/changes/add-android-second-display, design D1): CoreGraphics'
/// private CGVirtualDisplay, the same API DeskPad and BetterDisplay use. The display exists while this object
/// lives; releasing it removes the display and brings its windows back to the other monitors.
@interface UKMVirtualDisplay : NSObject

/// nil when the system refused to create it (the private API is gone or changed).
/// `width` and `height` are the size in pixels, which are also its points (no HiDPI: a HiDPI virtual mode comes
/// out twice as big).
+ (nullable instancetype)displayWithName:(NSString *)name
                                   width:(unsigned int)width
                                  height:(unsigned int)height
                                  serial:(unsigned int)serial
                               productID:(unsigned int)productID;

/// True for a display made by this class (by its vendor number), also from another process.
+ (BOOL)isVirtualDisplayID:(CGDirectDisplayID)displayID;

/// True for a display made by this class for a device's external monitor (product 0x4844).
+ (BOOL)isExternalMonitorDisplayID:(CGDirectDisplayID)displayID;

@property(nonatomic, readonly) CGDirectDisplayID displayID;

/// Changes the size in points (the device was rotated or resized); the display and its windows stay.
- (BOOL)setWidth:(unsigned int)width height:(unsigned int)height;

/// Removes the display now.
- (void)invalidate;

@end

NS_ASSUME_NONNULL_END
