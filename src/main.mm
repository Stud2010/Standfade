#include "qf.h"

QfCfg cfg = { true, true, true, false, false, true, false, false, 180.f, 3.f, 0, true };

static NSString* qf_dir() {
    NSString* d = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents"];
    [[NSFileManager defaultManager] createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil];
    return d;
}
static NSString* cfgPath(void) { return [qf_dir() stringByAppendingPathComponent:@"qf.cfg"]; }
NSString* kQfLogPath = nil;

void qf_save_cfg() {
    NSDictionary* d = @{@"box":@(cfg.box), @"hp":@(cfg.health), @"nm":@(cfg.name), @"sk":@(cfg.skeleton),
                        @"aim":@(cfg.aim), @"fov":@(cfg.aimFov), @"sm":@(cfg.aimSmooth),
                        @"wall":@(cfg.wallbang), @"skin":@(cfg.skins), @"sid":@(cfg.skinId)};
    [d writeToFile:cfgPath() atomically:YES];
}
void qf_load_cfg() {
    NSDictionary* d = [NSDictionary dictionaryWithContentsOfFile:cfgPath()];
    if (!d) return;
    cfg.box = [d[@"box"] boolValue]; cfg.health = [d[@"hp"] boolValue];
    cfg.name = [d[@"nm"] boolValue];  cfg.skeleton = [d[@"sk"] boolValue];
    cfg.aim = [d[@"aim"] boolValue];  cfg.aimFov = [d[@"fov"] floatValue];
    cfg.aimSmooth = [d[@"sm"] floatValue]; cfg.wallbang = [d[@"wall"] boolValue];
    cfg.skins = [d[@"skin"] boolValue]; cfg.skinId = [d[@"sid"] intValue];
}

__attribute__((constructor))
static void qf_init(void) {
    @autoreleasepool {
        kQfLogPath = [qf_dir() stringByAppendingPathComponent:@"qf_log.txt"];
        [[NSFileManager defaultManager] createFileAtPath:kQfLogPath contents:nil attributes:nil];
        qf_log(@"qf: старт модуля");
        // Unity грузится не сразу — пробуем несколько раз
        for (int i = 1; i <= 30; i++) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(i * 1.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                static bool booted = false;
                if (booted) return;
                if (!qf_api_init()) return;
                booted = true;
                qf_load_cfg();
                qf_game_bind();
                qf_install_game_hooks();
                qf_ui_start();
                if (cfg.dumpOnStart) qf_write_dump();
            });
        }
    }
}
