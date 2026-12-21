#include "qf.h"

struct V3u { float x, y, z; };
struct BoxU { V3u pos; float dist; CGRect rect; float hp; int team; };
extern const void* qf_boxes(int* count);

static UIWindow*      g_win    = nil;
static UIView*        g_canvas = nil;
static UIView*        g_panel  = nil;
static CADisplayLink* g_link   = nil;
static NSMutableArray<UIButton*>* g_btns = nil;

static void refresh_labels(void);
static void toggle_tag(int tag);

// ---------- канвас: боксы/HP/дистанция ----------
@interface QfCanvas : UIView
@end

@implementation QfCanvas
- (id)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = NO;
        self.opaque = NO;
    }
    return self;
}
- (void)drawRect:(CGRect)r {
    int n = 0;
    const BoxU* b = (const BoxU*)qf_boxes(&n);
    if (n <= 0) return;
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGContextSetLineWidth(c, 1.2);
    for (int i = 0; i < n; i++) {
        CGRect box = b[i].rect;
        if (box.size.height < 6) continue;
        UIColor* col = [UIColor colorWithRed:0.35 green:0.95 blue:0.55 alpha:0.95];
        CGContextSetStrokeColorWithColor(c, col.CGColor);
        CGContextStrokeRect(c, box);
        if (cfg.health && b[i].hp > 0) {
            float h = MIN(b[i].hp, 100.f) / 100.f;
            CGRect hb = CGRectMake(CGRectGetMinX(box) - 5,
                                   CGRectGetMaxY(box) - box.size.height * h,
                                   3, box.size.height * h);
            CGContextSetFillColorWithColor(c, [UIColor colorWithRed:1 - 0.7f*h
                                                              green:0.25f + 0.6f*h
                                                               blue:0.2f alpha:0.95f].CGColor);
            CGContextFillRect(c, hb);
        }
        if (cfg.name) {
            NSString* s = [NSString stringWithFormat:@"%.0f m", b[i].dist];
            [s drawAtPoint:CGPointMake(CGRectGetMinX(box), CGRectGetMinY(box) - 13)
            withAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:9 weight:UIFontWeightBold],
                             NSForegroundColorAttributeName: col}];
        }
    }
}
@end

// ---------- меню ----------
static UIButton* mkbtn(NSString* title, NSInteger tag) {
    UIButton* b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    b.backgroundColor = [UIColor colorWithWhite:1 alpha:0.10];
    b.layer.cornerRadius = 6;
    b.tag = tag;
    return b;
}

static void toggle_tag(int tag) {
    switch (tag) {
        case 1: cfg.box = !cfg.box; break;
        case 2: cfg.health = !cfg.health; break;
        case 3: cfg.name = !cfg.name; break;
        case 4: cfg.aim = !cfg.aim; break;
        case 5: cfg.wallbang = !cfg.wallbang; break;
        case 6: cfg.skins = !cfg.skins; break;
        case 7: cfg.aimFov = (cfg.aimFov >= 400) ? 80 : cfg.aimFov + 40; break;
        case 8: qf_write_dump(); break;
        case 9: cfg.aimSmooth = (cfg.aimSmooth >= 8) ? 1 : cfg.aimSmooth + 1; break;
    }
    qf_save_cfg();
    refresh_labels();
}

static void refresh_labels(void) {
    if (!g_btns) return;
    for (UIButton* b in g_btns) {
        NSInteger t = b.tag;
        if (t > 0 && t < 7) {
            bool on = (t==1?cfg.box : t==2?cfg.health : t==3?cfg.name : t==4?cfg.aim : t==5?cfg.wallbang : cfg.skins);
            static const char* names[] = {"", "Скелет", "HP", "Дист", "Аим", "Прострел", "Скины"};
            [b setTitle:[NSString stringWithFormat:@"%s %@", names[t], on ? @"ON" : @"OFF"]
               forState:UIControlStateNormal];
            b.backgroundColor = on ? [UIColor colorWithRed:0.15 green:0.55 blue:0.35 alpha:0.95]
                                  : [UIColor colorWithWhite:1 alpha:0.10];
        } else if (t == 7) {
            [b setTitle:[NSString stringWithFormat:@"FOV %.0f", cfg.aimFov] forState:UIControlStateNormal];
        } else if (t == 9) {
            [b setTitle:[NSString stringWithFormat:@"Плавн %.0f", cfg.aimSmooth] forState:UIControlStateNormal];
        }
    }
}

@interface QfMenu : UIView
@end

@implementation QfMenu
- (id)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        self.backgroundColor = [UIColor colorWithWhite:0 alpha:0.72];
        self.layer.cornerRadius = 14;
        g_btns = [NSMutableArray array];
        NSArray* titles = @[@"", @"Скелет", @"HP", @"Дист", @"Аим", @"Прострел", @"Скины", @"FOV", @"Дамп", @"Плавн"];
        CGFloat w = (f.size.width - 36) / 3.0, h = 30;
        for (int i = 1; i <= 9; i++) {
            int col = (i - 1) % 3, row = (i - 1) / 3;
            UIButton* b = mkbtn(titles[i], i);
            b.frame = CGRectMake(9 + col * (w + 9), 9 + row * (h + 9), w, h);
            [b addTarget:self action:@selector(onTap:) forControlEvents:UIControlEventTouchUpInside];
            [self addSubview:b];
            [g_btns addObject:b];
        }
        UIButton* close = mkbtn(@"×", 99);
        close.frame = CGRectMake(f.size.width - 34, 4, 30, 26);
        [close addTarget:self action:@selector(onTap:) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:close];
        refresh_labels();
    }
    return self;
}
- (void)onTap:(UIButton*)b {
    if (b.tag == 99) { g_panel.hidden = YES; return; }
    toggle_tag((int)b.tag);
}
@end

// ---------- тик ----------
@interface QfTicker : NSObject
- (void)tick:(CADisplayLink*)l;
@end
@implementation QfTicker
- (void)tick:(CADisplayLink*)l {
    @autoreleasepool {
        qf_esp_frame();
        qf_aim_tick();
        [g_canvas setNeedsDisplay];
    }
}
@end

void qf_ui_start() {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (g_win) return;
        g_win = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
        g_win.windowLevel = UIWindowLevelAlert + 200;
        UIViewController* vc = [UIViewController new];
        g_win.rootViewController = vc;
        g_win.hidden = NO;

        g_canvas = [[QfCanvas alloc] initWithFrame:g_win.bounds];
        [vc.view addSubview:g_canvas];

        UIButton* fab = mkbtn(@"≡", 0);
        fab.frame = CGRectMake(8, 60, 34, 34);
        fab.layer.cornerRadius = 17;
        fab.backgroundColor = [UIColor colorWithWhite:0 alpha:0.5];
        [fab addAction:[UIAction actionWithHandler:^(__kindof UIAction* a) {
            g_panel.hidden = !g_panel.hidden;
        }] forControlEvents:UIControlEventTouchUpInside];
        [vc.view addSubview:fab];

        CGFloat pw = MIN(300.f, g_win.bounds.size.width - 20);
        g_panel = [[QfMenu alloc] initWithFrame:CGRectMake(10, 100, pw, 130)];
        g_panel.hidden = YES;
        [vc.view addSubview:g_panel];

        static QfTicker* ticker = nil;
        ticker = [QfTicker new];
        g_link = [CADisplayLink displayLinkWithTarget:ticker selector:@selector(tick:)];
        [g_link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
        qf_log(@"qf: оверлей запущен");
    });
}

void qf_ui_stop() {
    dispatch_async(dispatch_get_main_queue(), ^{
        [g_link invalidate]; g_link = nil;
        g_win.hidden = YES; g_win = nil;
    });
}
