//
//  Use this file to import your target's public headers that you would like to expose to Swift.
//

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

@class CGVirtualDisplaySettings;

@interface CGVirtualDisplayDescriptor : NSObject

@property(nonatomic) unsigned int vendorID;
@property(nonatomic) unsigned int productID;
@property(nonatomic) unsigned int serialNum;
@property(nonatomic) unsigned int serialNumber;

@property(nonatomic, strong) NSString *name;
@property(nonatomic) CGSize sizeInMillimeters;

@property(nonatomic) unsigned int maxPixelsWide;
@property(nonatomic) unsigned int maxPixelsHigh;

@property(nonatomic) CGPoint redPrimary;
@property(nonatomic) CGPoint greenPrimary;
@property(nonatomic) CGPoint bluePrimary;
@property(nonatomic) CGPoint whitePoint;

@property(nonatomic, strong) dispatch_queue_t queue;

@end

@interface CGVirtualDisplayMode : NSObject

- (nullable instancetype)initWithWidth:(unsigned int)width
                              height:(unsigned int)height
                         refreshRate:(double)refreshRate;

@end

@interface CGVirtualDisplaySettings : NSObject

@property(nonatomic, strong) NSArray<CGVirtualDisplayMode *> *modes;
@property(nonatomic) unsigned int hiDPI;
@property(nonatomic) unsigned int rotation;

@end

@interface CGVirtualDisplay : NSObject

@property(nonatomic, readonly) CGDirectDisplayID displayID;

- (nullable instancetype)initWithDescriptor:
    (CGVirtualDisplayDescriptor *)descriptor;

- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;

@end

NS_ASSUME_NONNULL_END
