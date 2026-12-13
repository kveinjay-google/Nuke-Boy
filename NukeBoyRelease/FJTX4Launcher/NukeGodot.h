// NUKE BOY original portions only: GPL-2.0-or-later with FBNeo linking exception (Web/legal/FBNeo-Linking-Exception.txt).
#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
@interface NukeGodot : NSObject
+ (nullable UIViewController *)startAt:(NSString *)directory script:(NSString *)script quiet:(BOOL)quiet error:(NSError **)error;
+ (void)setSaveDirectory:(NSString *)directory;
+ (void)stop;
+ (void)setSuspended:(BOOL)suspended;
@end
NS_ASSUME_NONNULL_END
#import "Arcade.h"
