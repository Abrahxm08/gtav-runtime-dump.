#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <dispatch/dispatch.h>
#import <dlfcn.h>
#import <stdint.h>
#import <stdlib.h>
#import <string.h>

static NSString *GTAVImageForClass(Class cls) {
    const char *p = class_getImageName(cls);
    return p ? [NSString stringWithUTF8String:p] : @"<unknown>";
}

static NSString *GTAVMethodAddress(IMP imp) {
    Dl_info info;
    memset(&info, 0, sizeof(info));
    if (!imp || dladdr((const void *)imp, &info) == 0) return @"IMP=<unresolved>";
    uintptr_t address = (uintptr_t)imp;
    uintptr_t base = (uintptr_t)info.dli_fbase;
    NSString *image = info.dli_fname ? [NSString stringWithUTF8String:info.dli_fname] : @"<unknown-image>";
    NSString *symbol = info.dli_sname ? [NSString stringWithUTF8String:info.dli_sname] : @"<no-symbol>";
    if (base && address >= base) {
        return [NSString stringWithFormat:@"%@ + 0x%llx (%@)", image,
                (unsigned long long)(address - base), symbol];
    }
    return [NSString stringWithFormat:@"%@ (%@)", image, symbol];
}

static BOOL GTAVIsSystemImage(NSString *image) {
    if (image.length == 0 || [image isEqualToString:@"<unknown>"]) return NO;
    return [image hasPrefix:@"/System/"] || [image hasPrefix:@"/usr/lib/"];
}

static void GTAVAppendMethods(NSMutableString *out, Class cls, NSString *kind) {
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    [out appendFormat:@"  %@ methods (%u):\n", kind, count];
    for (unsigned int i = 0; i < count; i++) {
        Method method = methods[i];
        SEL selector = method_getName(method);
        IMP imp = method_getImplementation(method);
        const char *types = method_getTypeEncoding(method);
        [out appendFormat:@"    %@ | types=%s | %@\n",
         NSStringFromSelector(selector), types ? types : "<null>", GTAVMethodAddress(imp)];
    }
    free(methods);
}

static void GTAVAppendClass(NSMutableString *out, Class cls) {
    NSString *name = NSStringFromClass(cls);
    [out appendFormat:@"\n============================================================\n"];
    [out appendFormat:@"CLASS %@\n", name];
    [out appendFormat:@"image: %@\n", GTAVImageForClass(cls)];
    [out appendFormat:@"instanceSize: %lu bytes\n", (unsigned long)class_getInstanceSize(cls)];
    Class superclass = class_getSuperclass(cls);
    [out appendFormat:@"superclass: %@\n", superclass ? NSStringFromClass(superclass) : @"<none>"];

    unsigned int ivarCount = 0;
    Ivar *ivars = class_copyIvarList(cls, &ivarCount);
    [out appendFormat:@"ivars (%u):\n", ivarCount];
    for (unsigned int i = 0; i < ivarCount; i++) {
        Ivar ivar = ivars[i];
        const char *type = ivar_getTypeEncoding(ivar);
        [out appendFormat:@"  %@ | type=%s | offset=%td\n",
         [NSString stringWithUTF8String:ivar_getName(ivar) ?: "<unnamed>"],
         type ? type : "<null>", ivar_getOffset(ivar)];
    }
    free(ivars);

    unsigned int propertyCount = 0;
    objc_property_t *properties = class_copyPropertyList(cls, &propertyCount);
    [out appendFormat:@"properties (%u):\n", propertyCount];
    for (unsigned int i = 0; i < propertyCount; i++) {
        const char *propertyName = property_getName(properties[i]);
        const char *attributes = property_getAttributes(properties[i]);
        [out appendFormat:@"  %s | %s\n", propertyName ? propertyName : "<unnamed>",
         attributes ? attributes : "<null>"];
    }
    free(properties);

    unsigned int protocolCount = 0;
    __unsafe_unretained Protocol **protocols = class_copyProtocolList(cls, &protocolCount);
    [out appendFormat:@"protocols (%u):\n", protocolCount];
    for (unsigned int i = 0; i < protocolCount; i++) {
        const char *protocolName = protocol_getName(protocols[i]);
        [out appendFormat:@"  %s\n", protocolName ? protocolName : "<unnamed>"];
    }
    free(protocols);

    GTAVAppendMethods(out, cls, @"instance");
    Class metaclass = object_getClass((id)cls);
    if (metaclass) GTAVAppendMethods(out, metaclass, @"class");
}

static BOOL GTAVIsRelevantClassName(NSString *name) {
    return [name isEqualToString:@"MPLauncherViewController"] ||
           [name isEqualToString:@"MPLTile"] ||
           [name isEqualToString:@"MPLSetting"] ||
           [name hasPrefix:@"MP"] ||
           [name hasPrefix:@"MPL"] ||
           [name hasPrefix:@"Macport"];
}

static NSString *GTAVBuildReport(void) {
    NSMutableString *out = [NSMutableString string];
    NSBundle *bundle = [NSBundle mainBundle];
    [out appendString:@"GTAV Runtime Map - diagnostic build\n"];
    [out appendFormat:@"date: %@\n", [NSDate date]];
    [out appendFormat:@"process: %@\n", NSProcessInfo.processInfo.processName ?: @"<unknown>"];
    [out appendFormat:@"bundleIdentifier: %@\n", bundle.bundleIdentifier ?: @"<unknown>"];
    [out appendFormat:@"executable: %@\n", bundle.executablePath ?: @"<unknown>"];
    [out appendFormat:@"device: %@\n", UIDevice.currentDevice.model ?: @"<unknown>"];
    [out appendFormat:@"iOS: %@\n", UIDevice.currentDevice.systemVersion ?: @"<unknown>"];

    unsigned int classCount = 0;
    Class *classes = objc_copyClassList(&classCount);
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSValue *> *byName = [NSMutableDictionary dictionary];
    for (unsigned int i = 0; i < classCount; i++) {
        Class cls = classes[i];
        NSString *name = NSStringFromClass(cls);
        if (name.length && GTAVIsRelevantClassName(name)) {
            [names addObject:name];
            byName[name] = [NSValue valueWithPointer:(__bridge const void *)cls];
        }
    }
    free(classes);
    [names sortUsingSelector:@selector(localizedStandardCompare:)];

    [out appendFormat:@"\nobjc runtime classes scanned: %u\n", classCount];
    [out appendFormat:@"relevant classes found: %lu\n", (unsigned long)names.count];
    for (NSString *name in names) {
        Class cls = (__bridge Class)[byName[name] pointerValue];
        GTAVAppendClass(out, cls);
    }
    [out appendString:@"\nEND OF REPORT\n"];
    return out;
}

static void GTAVWriteReport(void) {
    @autoreleasepool {
        NSArray<NSURL *> *documents = [[NSFileManager defaultManager]
            URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask];
        NSURL *directory = documents.firstObject;
        if (!directory) {
            NSLog(@"[GTAVRuntimeDump] Documents directory unavailable");
            return;
        }
        NSURL *destination = [directory URLByAppendingPathComponent:@"GTAV-runtime-map.txt"];
        NSError *error = nil;
        NSString *report = GTAVBuildReport();
        BOOL ok = [report writeToURL:destination atomically:YES
                            encoding:NSUTF8StringEncoding error:&error];
        if (ok) NSLog(@"[GTAVRuntimeDump] Report written: %@", destination.path);
        else NSLog(@"[GTAVRuntimeDump] Write failed: %@", error.localizedDescription);
    }
}

static void GTAVScheduleAttempt(NSUInteger attempt) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        @autoreleasepool {
            NSString *report = GTAVBuildReport();
            BOOL found = [report containsString:@"relevant classes found: 0"] == NO;
            if (found || attempt >= 30) {
                NSArray<NSURL *> *documents = [[NSFileManager defaultManager]
                    URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask];
                NSURL *directory = documents.firstObject;
                if (directory) {
                    NSURL *destination = [directory URLByAppendingPathComponent:@"GTAV-runtime-map.txt"];
                    NSError *error = nil;
                    if (![report writeToURL:destination atomically:YES
                                   encoding:NSUTF8StringEncoding error:&error]) {
                        NSLog(@"[GTAVRuntimeDump] Write failed: %@", error.localizedDescription);
                    } else {
                        NSLog(@"[GTAVRuntimeDump] Report written after attempt %lu: %@",
                              (unsigned long)attempt, destination.path);
                    }
                }
            } else {
                GTAVScheduleAttempt(attempt + 1);
            }
        }
    });
}

__attribute__((constructor))
static void GTAVRuntimeDumpInitialize(void) {
    @autoreleasepool {
        NSLog(@"[GTAVRuntimeDump] Loaded; initial report in 2 seconds.");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            GTAVScheduleAttempt(1);
        });
    }
}
