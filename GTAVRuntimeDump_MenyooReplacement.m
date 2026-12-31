#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <dispatch/dispatch.h>
#import <dlfcn.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

static BOOL MPIsSystemImage(const char *imagePath) {
    return imagePath &&
        (strncmp(imagePath, "/System/", 8) == 0 ||
         strncmp(imagePath, "/usr/lib/", 9) == 0);
}

static NSString *MPFormatIMP(IMP imp) {
    if (!imp) return @"IMP=0x0";
    Dl_info info = {0};
    if (!dladdr((const void *)imp, &info) || !info.dli_fbase) {
        return [NSString stringWithFormat:@"IMP=%p", (void *)imp];
    }

    uintptr_t address = (uintptr_t)imp;
    uintptr_t imageBase = (uintptr_t)info.dli_fbase;
    NSString *imageOffset = address >= imageBase
        ? [NSString stringWithFormat:@"imageOffset=0x%llx",
           (unsigned long long)(address - imageBase)]
        : @"imageOffset=unavailable";

    NSString *symbol = @"";
    if (info.dli_sname && info.dli_saddr) {
        uintptr_t symbolAddress = (uintptr_t)info.dli_saddr;
        NSString *symbolOffset = symbolAddress >= imageBase
            ? [NSString stringWithFormat:@"symbolOffset=0x%llx",
               (unsigned long long)(symbolAddress - imageBase)]
            : @"symbolOffset=unavailable";
        symbol = [NSString stringWithFormat:
            @" | nearestSymbol=%s | symbolAddress=%p | %@ | exact=%d",
            info.dli_sname, info.dli_saddr, symbolOffset,
            info.dli_saddr == (void *)imp];
    }

    return [NSString stringWithFormat:
        @"IMP=%p | %@ | base=%p | image=%s%@",
        (void *)imp, imageOffset, info.dli_fbase,
        info.dli_fname ?: "?", symbol];
}

static void MPAppendMethods(NSMutableString *output, Class cls, BOOL classMethods) {
    Class target = classMethods ? object_getClass(cls) : cls;
    unsigned int count = 0;
    Method *methods = class_copyMethodList(target, &count);

    [output appendFormat:@"  %@ METHODS (%u)\n",
        classMethods ? @"CLASS" : @"INSTANCE", count];

    for (unsigned int i = 0; i < count; i++) {
        Method method = methods[i];
        [output appendFormat:@"    %@ | %s | %@\n",
            NSStringFromSelector(method_getName(method)),
            method_getTypeEncoding(method) ?: "?",
            MPFormatIMP(method_getImplementation(method))];
    }
    free(methods);
}

static void MPAppendClass(NSMutableString *output, Class rootClass) {
    for (Class cls = rootClass; cls != Nil; cls = class_getSuperclass(cls)) {
        const char *imagePath = class_getImageName(cls);
        if (cls != rootClass && MPIsSystemImage(imagePath)) {
            [output appendFormat:
                @"\n[STOPPED AT SYSTEM SUPERCLASS: %s | image=%s]\n",
                class_getName(cls), imagePath ?: "?"];
            break;
        }

        [output appendFormat:
            @"\n================================\nCLASS: %s | %p | instanceSize=%zu | image=%s\n",
            class_getName(cls), (__bridge void *)cls,
            class_getInstanceSize(cls), imagePath ?: "?"];

        unsigned int count = 0;
        Protocol *__unsafe_unretained *protocols = class_copyProtocolList(cls, &count);
        [output appendFormat:@"PROTOCOLS (%u)\n", count];
        for (unsigned int i = 0; i < count; i++) {
            [output appendFormat:@"  %s\n", protocol_getName(protocols[i]) ?: "?"];
        }
        free(protocols);

        count = 0;
        Ivar *ivars = class_copyIvarList(cls, &count);
        [output appendFormat:@"IVARS (%u)\n", count];
        for (unsigned int i = 0; i < count; i++) {
            Ivar ivar = ivars[i];
            [output appendFormat:@"  %s | type=%s | offset=%td\n",
                ivar_getName(ivar) ?: "?",
                ivar_getTypeEncoding(ivar) ?: "?",
                ivar_getOffset(ivar)];
        }
        free(ivars);

        count = 0;
        objc_property_t *properties = class_copyPropertyList(cls, &count);
        [output appendFormat:@"PROPERTIES (%u)\n", count];
        for (unsigned int i = 0; i < count; i++) {
            [output appendFormat:@"  %s | %s\n",
                property_getName(properties[i]) ?: "?",
                property_getAttributes(properties[i]) ?: "?"];
        }
        free(properties);

        MPAppendMethods(output, cls, NO);
        MPAppendMethods(output, cls, YES);
    }
}

static BOOL MPClassDeclaresInstanceSelector(Class cls, SEL selector) {
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    BOOL found = NO;
    for (unsigned int i = 0; i < count; i++) {
        if (method_getName(methods[i]) == selector) {
            found = YES;
            break;
        }
    }
    free(methods);
    return found;
}

static void MPAppendSelector(NSMutableString *output, Class cls, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    Method method = class_getInstanceMethod(cls, selector);
    if (!method) {
        [output appendFormat:@"SELECTOR %@: NOT FOUND\n", name];
        return;
    }

    BOOL declaredHere = MPClassDeclaresInstanceSelector(cls, selector);
    [output appendFormat:
        @"SELECTOR %@ | declaredHere=%d | inherited=%d | encoding=%s | %@\n",
        name, declaredHere, !declaredHere,
        method_getTypeEncoding(method) ?: "?",
        MPFormatIMP(method_getImplementation(method))];
}

static void MPAppendFallbackClasses(NSMutableString *output) {
    [output appendString:@"\n--- FALLBACK CLASSES (MP* / *Macport*) ---\n"];
    unsigned int count = 0;
    Class *allClasses = objc_copyClassList(&count);

    for (unsigned int i = 0; i < count; i++) {
        const char *name = class_getName(allClasses[i]);
        const char *image = class_getImageName(allClasses[i]);
        if (name && !MPIsSystemImage(image) &&
            (strncmp(name, "MP", 2) == 0 || strstr(name, "Macport") != NULL)) {
            [output appendFormat:@"  %s | image=%s\n", name, image ?: "?"];
        }
    }
    free(allClasses);
}

static void MPDumpRuntime(BOOL allTargetsFound) {
    NSArray<NSString *> *classNames = @[
        @"MPLauncherViewController", @"MPLTile", @"MPLSetting"
    ];
    NSMutableString *output = [NSMutableString string];
    NSBundle *bundle = NSBundle.mainBundle;
    [output appendString:@"GTAV RUNTIME MAP\n"];
    [output appendFormat:@"Date: %@\nProcess: %@\nBundle: %@\nExecutable: %@\nDevice: %@\niOS: %@\nAllTargetClassesFound: %d\n",
        [NSDate date], NSProcessInfo.processInfo.processName,
        bundle.bundleIdentifier ?: @"?",
        bundle.executablePath ?: @"?",
        UIDevice.currentDevice.model ?: @"?",
        UIDevice.currentDevice.systemVersion ?: @"?",
        allTargetsFound];

    for (NSString *name in classNames) {
        Class cls = objc_getClass(name.UTF8String);
        if (!cls) {
            [output appendFormat:@"\nCLASS %@ NOT FOUND\n", name];
            continue;
        }

        MPAppendClass(output, cls);
        if ([name isEqualToString:@"MPLauncherViewController"]) {
            [output appendString:@"\n--- IMPORTANT SELECTORS ---\n"];
            for (NSString *selector in @[
                @"buildGames", @"layoutGames:safe:", @"refreshPresets",
                @"tileTapped:", @"launch:"
            ]) MPAppendSelector(output, cls, selector);
        } else if ([name isEqualToString:@"MPLTile"]) {
            [output appendString:@"\n--- IMPORTANT SELECTORS ---\n"];
            MPAppendSelector(output, cls, @"initWithPreset:");
            MPAppendSelector(output, cls, @"setActive:");
        } else if ([name isEqualToString:@"MPLSetting"]) {
            [output appendString:@"\n--- IMPORTANT SELECTORS ---\n"];
            MPAppendSelector(output, cls, @"choose:");
        }
    }

    if (!allTargetsFound) MPAppendFallbackClasses(output);

    NSString *documents = NSSearchPathForDirectoriesInDomains(
        NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    if (documents.length == 0) {
        NSLog(@"[GTAV-DUMP] Documents directory unavailable.");
        return;
    }

    NSString *path = [documents stringByAppendingPathComponent:@"GTAV-runtime-map.txt"];
    NSError *error = nil;
    BOOL saved = [output writeToFile:path atomically:YES
                             encoding:NSUTF8StringEncoding error:&error];
    NSLog(@"[GTAV-DUMP] Saved=%d AllFound=%d Path=%@ Error=%@",
        saved, allTargetsFound, path, error);
}

static void MPWaitForClasses(NSUInteger attempt) {
    NSTimeInterval delay = (attempt == 0) ? 2.0 : 1.0;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
        (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        @autoreleasepool {
            BOOL ready =
                objc_getClass("MPLauncherViewController") != Nil &&
                objc_getClass("MPLTile") != Nil &&
                objc_getClass("MPLSetting") != Nil;
            if (ready) MPDumpRuntime(YES);
            else if (attempt < 30) MPWaitForClasses(attempt + 1);
            else MPDumpRuntime(NO);
        }
    });
}

__attribute__((constructor))
static void MPDumpInit(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool { MPWaitForClasses(0); }
    });
}

// ScriptHookV loads .shv.dylib plugins and resolves this entry point.
// The diagnostic runs from the constructor; this entry point intentionally
// does not invoke or modify Menyoo, ScriptHookV, or game settings.
__attribute__((visibility("default"), used))
int DllMain(void *module, unsigned int reason, void *reserved) {
    (void)module; (void)reason; (void)reserved;
    return 1;
}
