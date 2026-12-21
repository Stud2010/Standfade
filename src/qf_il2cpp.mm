#include "qf.h"

QfApi api = {};
static Il2CppDomain* g_domain = nullptr;
static bool g_attached = false;
static NSMutableArray<NSString*>* g_logBuf = nil;
static NSLock* g_logLock = nil;

static void* qf_unity_handle() {
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char* n = _dyld_get_image_name(i);
        if (!n) continue;
        if (strstr(n, "UnityFramework")) {
            void* h = dlopen(n, RTLD_NOLOAD | RTLD_LAZY);
            if (h) return h;
        }
    }
    return nullptr;
}

bool qf_api_init() {
    void* h = qf_unity_handle();
    if (!h) { qf_log(@"qf: UnityFramework не найден в dyld"); return false; }
#define QF_SYM(field, name) do { \
        *(void**)(&api.field) = dlsym(h, name); \
        if (!api.field) { qf_log(@"qf: нет символа %s", name); return false; } \
    } while (0)
    QF_SYM(domain_get, "il2cpp_domain_get");
    QF_SYM(thread_attach, "il2cpp_thread_attach");
    QF_SYM(domain_get_assemblies, "il2cpp_domain_get_assemblies");
    QF_SYM(assembly_get_image, "il2cpp_assembly_get_image");
    QF_SYM(image_get_class_count, "il2cpp_image_get_class_count");
    QF_SYM(image_get_class, "il2cpp_image_get_class");
    QF_SYM(class_get_name, "il2cpp_class_get_name");
    QF_SYM(class_get_namespace, "il2cpp_class_get_namespace");
    QF_SYM(class_get_fields, "il2cpp_class_get_fields");
    QF_SYM(field_get_name, "il2cpp_field_get_name");
    QF_SYM(field_get_offset, "il2cpp_field_get_offset");
    QF_SYM(field_get_type, "il2cpp_field_get_type");
    QF_SYM(class_get_methods, "il2cpp_class_get_methods");
    QF_SYM(method_get_name, "il2cpp_method_get_name");
    QF_SYM(method_get_param_count, "il2cpp_method_get_param_count");
    QF_SYM(class_from_name, "il2cpp_class_from_name");
    QF_SYM(class_get_field_from_name, "il2cpp_class_get_field_from_name");
    QF_SYM(class_get_method_from_name, "il2cpp_class_get_method_from_name");
    QF_SYM(type_get_name, "il2cpp_type_get_name");
    QF_SYM(object_get_class, "il2cpp_object_get_class");
    QF_SYM(field_static_get_value, "il2cpp_field_static_get_value");
    QF_SYM(field_get_value, "il2cpp_field_get_value");
    QF_SYM(object_new, "il2cpp_object_new");
    QF_SYM(runtime_invoke, "il2cpp_runtime_invoke");
#undef QF_SYM
    g_domain = api.domain_get();
    if (!g_domain) { qf_log(@"qf: домен il2cpp пуст"); return false; }
    api.thread_attach(g_domain);
    g_attached = true;
    qf_log(@"qf: il2cpp подключён, домен %p", g_domain);
    return true;
}

std::vector<Il2CppClass*> qf_all_classes() {
    std::vector<Il2CppClass*> out;
    if (!g_domain) return out;
    size_t n = 0;
    const Il2CppAssembly** as = api.domain_get_assemblies(g_domain, &n);
    for (size_t i = 0; i < n; i++) {
        const Il2CppImage* img = api.assembly_get_image(as[i]);
        if (!img) continue;
        size_t cc = api.image_get_class_count(img);
        for (size_t c = 0; c < cc; c++) {
            Il2CppClass* k = api.image_get_class(img, c);
            if (k) out.push_back(k);
        }
    }
    return out;
}

Il2CppClass* qf_class(const char* shortName) {
    if (!g_domain || !shortName) return nullptr;
    size_t n = 0;
    const Il2CppAssembly** as = api.domain_get_assemblies(g_domain, &n);
    for (size_t i = 0; i < n; i++) {
        const Il2CppImage* img = api.assembly_get_image(as[i]);
        if (!img) continue;
        Il2CppClass* k = api.class_from_name(img, "", shortName);
        if (k) return k;
        // некоторые типы лежат в других namespace — ищем по короткому имени
        size_t cc = api.image_get_class_count(img);
        for (size_t c = 0; c < cc; c++) {
            Il2CppClass* cand = api.image_get_class(img, c);
            if (cand && api.class_get_name(cand) && !strcmp(api.class_get_name(cand), shortName))
                return cand;
        }
    }
    return nullptr;
}

void* qf_method_ptr(const MethodInfo* m) {
    if (!m) return nullptr;
    return *(void**)m; // первый член MethodInfo — methodPointer
}

void qf_log(NSString* fmt, ...) {
    @autoreleasepool {
        va_list ap; va_start(ap, fmt);
        NSString* s = [[NSString alloc] initWithFormat:fmt arguments:ap];
        va_end(ap);
        NSLog(@"[qf] %@", s);
        if (!g_logLock) g_logLock = [NSLock new];
        [g_logLock lock];
        if (!g_logBuf) g_logBuf = [NSMutableArray array];
        [g_logBuf addObject:s];
        if (g_logBuf.count > 4000) [g_logBuf removeObjectsInRange:NSMakeRange(0, 1000)];
        [g_logLock unlock];
        if (kQfLogPath) {
            NSFileHandle* fh = [NSFileHandle fileHandleForWritingAtPath:kQfLogPath];
            if (!fh) {
                [[NSFileManager defaultManager] createFileAtPath:kQfLogPath contents:nil attributes:nil];
                fh = [NSFileHandle fileHandleForWritingAtPath:kQfLogPath];
            }
            [fh seekToEndOfFile];
            [fh writeData:[[s stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding]];
            [fh closeFile];
        }
    }
}

// Дамп: только то, что нужно для наводки модуля на реальные классы клиента.
void qf_write_dump() {
    @autoreleasepool {
        NSString* path = kQfLogPath;
        NSMutableString* out = [NSMutableString string];
        [out appendFormat:@"=== qf dump %@ ===\n", [NSDate date]];
        const char* keys[] = {"Player","Weapon","Hit","Camera","Match","Skin","Team","Bullet","Damage","Health","Aim","Trace","Kernel","Room","Avatar","Shot","Hitbox","Recoil","Spread","Penetrat","Visible","Transform","Character"};
        auto all = qf_all_classes();
        [out appendFormat:@"всего классов: %zu\n", all.size()];
        for (auto k : all) {
            const char* cn = api.class_get_name(k);
            if (!cn) continue;
            bool hit = false;
            for (auto key : keys) if (strcasestr(cn, key)) { hit = true; break; }
            if (!hit) continue;
            const char* nsp = api.class_get_namespace(k);
            [out appendFormat:@"\nCLASS %s%s%s\n", nsp && *nsp ? nsp : "", nsp && *nsp ? "." : "", cn];
            void* it = nullptr;
            FieldInfo* f = nullptr;
            int fc = 0;
            while ((f = api.class_get_fields(k, &it)) && fc < 80) {
                const char* fn = api.field_get_name(f);
                const Il2CppType* t = api.field_get_type ? api.field_get_type(f) : nullptr;
                [out appendFormat:@"  F %-28s off=0x%zx type=%s\n", fn ? fn : "?",
                    api.field_get_offset(f), t && api.type_get_name ? api.type_get_name(t) : "?"];
                fc++;
            }
            it = nullptr; const MethodInfo* m = nullptr; int mc = 0;
            while ((m = api.class_get_methods(k, &it)) && mc < 200) {
                const char* mn = api.method_get_name(m);
                [out appendFormat:@"  M %s(%u) ptr=%p\n", mn ? mn : "?", api.method_get_param_count(m), qf_method_ptr(m)];
                mc++;
            }
        }
        [out writeToFile:path atomically:NO encoding:NSUTF8StringEncoding error:nil];
        qf_log(@"qf: dump готов (%lu байт) -> %@", (unsigned long)out.length, path);
    }
}
