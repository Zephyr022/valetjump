// ValetJump.m —— 引力域「朋友模式」一键直达注入插件
// 适用：iOS 15 ~ 16.6.1 + TrollStore + TrollFools 注入
// 编译：见 build.sh（macOS + Xcode，clang 直接编 dylib，不需要 theos）
//
// 触发方式（二选一，代码里都支持）：
//   1) 剪贴板：快捷指令先「拷贝」文本 valet-jump，再「打开引力域」→ 本插件检测到后跳转并清空剪贴板
//   2) URL：Info.plist 里给 App 加 scheme "fjump"，用 fjump://valet 唤起（README 有说明）
//
// 日志：App 沙盒 Documents/valetjump.log，可用 Filza 打开查看/导出

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <stdarg.h>

static NSString *const kTriggerText = @"valet-jump";
static NSString *const kValetRoute  = @"/OsValetParking#valetModel";
static NSString *gLogPath = nil;
static NSRecursiveLock *gLock = nil;

static void VJLog(NSString *fmt, ...) {
    if (!gLogPath) return;
    va_list ap;
    va_start(ap, fmt);
    NSString *body = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSString *line = [NSString stringWithFormat:@"[%@] %@\n",
                      [NSDateFormatter localizedStringFromDate:[NSDate date]
                                                     dateStyle:NSDateFormatterNoStyle
                                                     timeStyle:NSDateFormatterMediumStyle], body];
    [gLock lock];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:gLogPath];
    if (!fh) {
        [[NSFileManager defaultManager] createFileAtPath:gLogPath contents:nil attributes:nil];
        fh = [NSFileHandle fileHandleForWritingAtPath:gLogPath];
    }
    @try {
        [fh seekToEndOfFile];
        [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [fh closeFile];
    } @catch (NSException *e) {
    }
    [gLock unlock];
    NSLog(@"[ValetJump] %@", body);
}

#pragma mark - 顶层控制器

static UIViewController *VJTopViewController(void) {
    UIWindow *keyWindow = nil;
    for (UIWindow *w in [UIApplication sharedApplication].windows) {
        if (w.isKeyWindow) { keyWindow = w; break; }
    }
    if (!keyWindow) keyWindow = [UIApplication sharedApplication].windows.firstObject;
    UIViewController *vc = keyWindow.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    if ([vc isKindOfClass:[UINavigationController class]])
        return [(UINavigationController *)vc topViewController];
    if ([vc isKindOfClass:[UITabBarController class]])
        return [(UITabBarController *)vc selectedViewController];
    return vc;
}

#pragma mark - 探针：把可疑类和方法打印出来

static void VJProbeClasses(void) {
    int total = objc_getClassList(NULL, 0);
    if (total <= 0) return;
    Class *classes = (Class *)malloc(sizeof(Class) * total);
    total = objc_getClassList(classes, total);
    VJLog(@"=== 探针开始，共 %d 个类 ===", total);

    NSArray *keyWords = @[@"Router", @"Valet", @"Friend", @"PPFriend", @"OpenPage"];
    int hit = 0;
    for (int i = 0; i < total; i++) {
        const char *cname = class_getName(classes[i]);
        if (!cname) continue;
        NSString *name = [NSString stringWithUTF8String:cname];
        BOOL match = NO;
        for (NSString *kw in keyWords) {
            if ([name rangeOfString:kw options:NSCaseInsensitiveSearch].location != NSNotFound) {
                match = YES; break;
            }
        }
        if (!match) continue;
        hit++;

        // 实例方法
        unsigned int mc = 0;
        Method *methods = class_copyMethodList(classes[i], &mc);
        NSMutableArray *selNames = [NSMutableArray array];
        for (unsigned int j = 0; j < mc; j++) {
            NSString *sn = NSStringFromSelector(method_getName(methods[j]));
            if (sn) [selNames addObject:sn];
        }
        if (methods) free(methods);

        // 类方法
        Class meta = object_getClass(classes[i]);
        unsigned int cmc = 0;
        Method *cmethods = class_copyMethodList(meta, &cmc);
        NSMutableArray *cselNames = [NSMutableArray array];
        for (unsigned int j = 0; j < cmc; j++) {
            NSString *sn = NSStringFromSelector(method_getName(cmethods[j]));
            if (sn) [cselNames addObject:sn];
        }
        if (cmethods) free(cmethods);

        VJLog(@"--- %@  [实例方法 %u / 类方法 %u]", name, mc, cmc);
        if (selNames.count) VJLog(@"    实例: %@", [selNames componentsJoinedByString:@", "]);
        if (cselNames.count) VJLog(@"    类  : %@", [cselNames componentsJoinedByString:@", "]);
    }
    VJLog(@"=== 探针结束，命中 %d 个类，日志: %@ ===", hit, gLogPath);
    free(classes);
}

#pragma mark - 跳转：多策略依次尝试

static BOOL VJPushController(UIViewController *vc) {
    UIViewController *top = VJTopViewController();
    if (!vc || !top) return NO;
    @try {
        if (top.navigationController) {
            [top.navigationController pushViewController:vc animated:YES];
            VJLog(@"跳转成功：push %@", NSStringFromClass([vc class]));
            return YES;
        }
        vc.modalPresentationStyle = UIModalPresentationFullScreen;
        [top presentViewController:vc animated:YES completion:nil];
        VJLog(@"跳转成功：present %@", NSStringFromClass([vc class]));
        return YES;
    } @catch (NSException *e) {
        VJLog(@"跳转异常：%@", e.reason);
        return NO;
    }
}

// 策略 1：直接实例化朋友模式页面控制器
static BOOL VJTryInstantiatePage(void) {
    NSArray *candidates = @[
        @"PPFriendModeViewController",
        @"PPFriendModeVC",
        @"UNIFriendModeViewController",
        @"OsValetParkingViewController",
        @"UNIValetModelViewController",
        @"ValetModelViewController"
    ];
    for (NSString *name in candidates) {
        Class cls = NSClassFromString(name);
        if (!cls) continue;
        VJLog(@"命中候选页面类：%@", name);
        @try {
            UIViewController *vc = nil;
            if ([cls respondsToSelector:@selector(sharedInstance)]) {
                id shared = [cls performSelector:@selector(sharedInstance)];
                if ([shared isKindOfClass:[UIViewController class]]) vc = shared;
            }
            if (!vc) {
                vc = [[cls alloc] init];
            }
            if (vc && VJPushController(vc)) return YES;
        } @catch (NSException *e) {
            VJLog(@"实例化 %@ 异常：%@", name, e.reason);
        }
    }
    return NO;
}

// 策略 2：调用路由单例（可能是 Swift 类，用反射试常见方法）
static BOOL VJTryRouter(void) {
    NSArray *routerNames = @[
        @"_TtC13HYUNIAppModul16UNIRouterManager",
        @"UNIRouterManager",
        @"UNIOpenPageManager",
        @"CARouterManager",
        @"JLRRouteRequest"
    ];
    NSArray *selNames = @[
        @"openUrl:", @"openURL:", @"openWithUrl:", @"open:",
        @"pushUrl:", @"pushWithUrl:", @"jumpToUrl:", @"jumpWithUrl:",
        @"openPageWithUrl:", @"handleOpenUrl:", @"routeWithUrl:",
        @"openUrl:params:", @"openWithUrl:params:"
    ];
    NSArray *selNoArg = @[@"sharedInstance", @"shared", @"defaultManager", @"manager"];

    for (NSString *rn in routerNames) {
        Class cls = NSClassFromString(rn);
        if (!cls) continue;
        VJLog(@"命中候选路由类：%@", rn);
        id target = nil;
        for (NSString *s in selNoArg) {
            SEL sel = NSSelectorFromString(s);
            if ([cls respondsToSelector:sel]) {
                @try { target = ((id (*)(id, SEL))objc_msgSend)(cls, sel); } @catch (NSException *e) {}
                if (target) { VJLog(@"  取到单例：%@ -> %@", s, target); break; }
            }
        }
        if (!target) target = cls;
        for (NSString *s in selNames) {
            SEL sel = NSSelectorFromString(s);
            if ([target respondsToSelector:sel]) {
                VJLog(@"  尝试调用 %@ %@", rn, s);
                @try {
                    ((void (*)(id, SEL, id))objc_msgSend)(target, sel, kValetRoute);
                    VJLog(@"  调用返回，未崩溃，视为成功：%@", s);
                    return YES;
                } @catch (NSException *e) {
                    VJLog(@"  调用 %@ 异常：%@", s, e.reason);
                }
            }
        }
    }
    return NO;
}

// 策略 3：全类扫描，找带 Url/Page 语义的跳转方法
static BOOL VJTryGlobalScan(void) {
    int total = objc_getClassList(NULL, 0);
    if (total <= 0) return NO;
    Class *classes = (Class *)malloc(sizeof(Class) * total);
    total = objc_getClassList(classes, total);
    BOOL done = NO;
    for (int i = 0; i < total && !done; i++) {
        NSString *name = [NSString stringWithUTF8String:class_getName(classes[i])];
        if (!name) continue;
        if (!([name containsString:@"Router"] || [name containsString:@"PageManager"] ||
              [name containsString:@"Navigator"])) continue;

        Class cls = classes[i];
        id target = cls;
        for (NSString *s in @[@"sharedInstance", @"shared", @"defaultManager"]) {
            SEL sel = NSSelectorFromString(s);
            if ([cls respondsToSelector:sel]) {
                @try {
                    id obj = ((id (*)(id, SEL))objc_msgSend)(cls, sel);
                    if (obj) target = obj;
                } @catch (NSException *e) {}
                break;
            }
        }
        for (NSString *s in @[@"openUrl:", @"openURL:", @"pushUrl:", @"jumpToUrl:", @"openPageWithUrl:"]) {
            SEL sel = NSSelectorFromString(s);
            if ([target respondsToSelector:sel]) {
                VJLog(@"全局扫描命中：%@ %@", name, s);
                @try {
                    ((void (*)(id, SEL, id))objc_msgSend)(target, sel, kValetRoute);
                    done = YES;
                } @catch (NSException *e) {
                    VJLog(@"  异常：%@", e.reason);
                }
                break;
            }
        }
    }
    free(classes);
    return done;
}

static void VJPerformJump(void) {
    VJLog(@"--- 开始跳转朋友模式，路由 %@ ---", kValetRoute);
    if (VJTryInstantiatePage()) return;
    VJLog(@"策略1（实例化页面）未成功");
    if (VJTryRouter()) return;
    VJLog(@"策略2（路由单例）未成功");
    if (VJTryGlobalScan()) return;
    VJLog(@"策略3（全局扫描）未成功 —— 请把本日志发给开发者，按日志里的类/方法名补一次");
}

#pragma mark - 触发

static void VJCheckTrigger(NSString *reason) {
    NSString *pb = [UIPasteboard generalPasteboard].string;
    if (pb && [pb isEqualToString:kTriggerText]) {
        VJLog(@"检测到剪贴板触发（%@）", reason);
        [UIPasteboard generalPasteboard].string = @"";
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            VJPerformJump();
        });
        return;
    }
    VJLog(@"未检测到触发（%@），剪贴板内容长度 %lu", reason, (unsigned long)(pb.length ?: 0));
}

__attribute__((constructor))
static void VJInit(void) {
    gLock = [NSRecursiveLock new];
    NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
    gLogPath = [docs stringByAppendingPathComponent:@"valetjump.log"];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        VJLog(@"==== ValetJump 加载，build %s %s ====", __DATE__, __TIME__);
        VJLog(@"日志路径：%@", gLogPath);
        VJProbeClasses();     // 先把家底打出来，失败也有据可查
        VJCheckTrigger(@"冷启动");
    });

    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                      object:nil
                                                       queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *note) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            VJCheckTrigger(@"回到前台");
        });
    }];
}
