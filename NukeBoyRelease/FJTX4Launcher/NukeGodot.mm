// NUKE BOY original portions only: GPL-2.0-or-later with FBNeo linking exception (Web/legal/FBNeo-Linking-Exception.txt).
#import "NukeGodot.h"
#include <vector>
#include <string>
#include <unistd.h>
#include <fcntl.h>
#include <cstdio>
#import <CoreText/CoreText.h>
@interface GDTView:UIView
- (void)stopRendering;
- (void)startRendering;
@end
@interface GDTViewController:UIViewController
@property(nonatomic,readonly) GDTView *godotView;
@end
@interface GDTAppDelegateService:NSObject
@property(class,nonatomic,strong) GDTViewController *viewController;
@end
@interface NukeGodotController:GDTViewController
@end
@implementation NukeGodotController
- (void)propagateUIPreferencesToRootViewController {}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.view.window && UIApplication.sharedApplication.applicationState == UIApplicationStateActive) {
        [self.godotView startRendering];
    }
}
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures {return UIRectEdgeAll;}
- (BOOL)prefersHomeIndicatorAutoHidden {return YES;}
- (BOOL)prefersStatusBarHidden {return YES;}
- (BOOL)shouldAutorotate {return YES;}
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {return UIInterfaceOrientationMaskAllButUpsideDown;}
@end
extern int apple_embedded_main(int,char **);
extern void apple_embedded_finish();
extern "C" void nuke_godot_set_focus(bool);
extern "C" void nuke_godot_request_exit() {dispatch_async(dispatch_get_main_queue(), ^{[[NSNotificationCenter defaultCenter] postNotificationName:@"NukeGodotExited" object:nil];});}
void godot_apple_embedded_plugins_initialize() {}
void godot_apple_embedded_plugins_deinitialize() {}
static BOOL active=NO;
static NSString *previousDirectory;
static NSString *configuredSaveDirectory;
static int savedOut=-1,savedErr=-1;
@implementation NukeGodot
+ (UIViewController *)startAt:(NSString *)directory script:(NSString *)script quiet:(BOOL)quiet error:(NSError **)error {
    NSAssert([NSThread isMainThread],@"Godot must start on main thread");
    if(active) return GDTAppDelegateService.viewController;
    NSURL *font=[[NSBundle mainBundle] URLForResource:@"NotoSansCJKtc-Regular" withExtension:@"otf" subdirectory:@"Web/NativeFonts"];
    if(font) CTFontManagerRegisterFontsForURL((__bridge CFURLRef)font,kCTFontManagerScopeProcess,nullptr);
    NSString *saves=configuredSaveDirectory ?: [directory stringByAppendingPathComponent:@"Saves"];
    [[NSFileManager defaultManager] createDirectoryAtPath:saves withIntermediateDirectories:YES attributes:nil error:nil];
    setenv("NUKE_GODOT_USER_DIR",saves.UTF8String,1);
    setenv("NUKE_GODOT_RUNTIME_DIR",directory.fileSystemRepresentation,1);
    setenv("NUKE_GODOT_HOST","1",1);
    previousDirectory=NSFileManager.defaultManager.currentDirectoryPath;
    GDTViewController *controller=[NukeGodotController new];
    GDTAppDelegateService.viewController=controller;
    std::vector<std::string> args={std::string(directory.UTF8String)+"/NukeGodot","--path",directory.UTF8String,"--main-pack",std::string(directory.UTF8String)+"/game.pck","--script",script.UTF8String,"--rendering-method","gl_compatibility","--max-fps","60","--log-file",std::string(directory.UTF8String)+"/godot.log"};
    if(quiet){args.push_back("--audio-driver");args.push_back("Dummy");}
    std::vector<char *> argv;for(auto &s:args)argv.push_back(s.data());argv.push_back(nullptr);
    savedOut=dup(STDOUT_FILENO);savedErr=dup(STDERR_FILENO);
    int log=open([[directory stringByAppendingPathComponent:@"boot.log"] fileSystemRepresentation],O_WRONLY|O_CREAT|O_APPEND,0600);
    if(log>=0){dup2(log,STDOUT_FILENO);dup2(log,STDERR_FILENO);close(log);}
    setbuf(stdout,nullptr);setbuf(stderr,nullptr);
    fprintf(stderr,"NUKE native engine setup begin\n");
    int result=apple_embedded_main((int)args.size(),argv.data());
    fprintf(stderr,"NUKE native engine setup result=%d\n",result);
    if(result!=0){dup2(savedOut,STDOUT_FILENO);dup2(savedErr,STDERR_FILENO);close(savedOut);close(savedErr);savedOut=savedErr=-1;GDTAppDelegateService.viewController=nil; if(error)*error=[NSError errorWithDomain:@"NukeGodot" code:result userInfo:@{NSLocalizedDescriptionKey:@"Godot 初始化失败，请导出诊断日志。"}];return nil;}
    [controller loadViewIfNeeded];
    UITapGestureRecognizer *shot=[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(screenshotTap:)];
    shot.numberOfTouchesRequired=3;shot.cancelsTouchesInView=YES;[controller.view addGestureRecognizer:shot];
    controller.view.accessibilityIdentifier=@"nativeGodotSurface";
    controller.view.isAccessibilityElement=YES;
    controller.view.accessibilityLabel=@"Godot 游戏画面";
    active=YES;
    return controller;
}
+ (void)setSaveDirectory:(NSString *)directory {
    NSAssert([NSThread isMainThread],@"Godot save directory must change on main thread");
    configuredSaveDirectory=[directory copy];
    setenv("NUKE_GODOT_USER_DIR",directory.UTF8String,1);
}
+ (void)screenshotTap:(UITapGestureRecognizer *)gesture {if(gesture.state==UIGestureRecognizerStateRecognized)[[NSNotificationCenter defaultCenter] postNotificationName:@"NukeThreeFingerScreenshot" object:nil];}
+ (void)setSuspended:(BOOL)suspended {if(active)nuke_godot_set_focus(!suspended);}
+ (void)stop {if(active)nuke_godot_set_focus(false);}

@end
