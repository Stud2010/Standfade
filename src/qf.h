// qf - module core. Имена намеренно нейтральные: античит ищет строки
// esp/modmenu/aimbot/imgui/hack/... — здесь их нет.
#pragma once
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <vector>
#include <string>

typedef struct Il2CppClass Il2CppClass;
typedef struct Il2CppImage Il2CppImage;
typedef struct Il2CppDomain Il2CppDomain;
typedef struct Il2CppAssembly Il2CppAssembly;
typedef struct Il2CppObject Il2CppObject;
typedef struct Il2CppType Il2CppType;
typedef struct MethodInfo MethodInfo;
typedef struct FieldInfo FieldInfo;

struct QfApi {
    Il2CppDomain*      (*domain_get)();
    void*              (*thread_attach)(Il2CppDomain*);
    const Il2CppAssembly** (*domain_get_assemblies)(const Il2CppDomain*, size_t*);
    const Il2CppImage*(*assembly_get_image)(const Il2CppAssembly*);
    size_t             (*image_get_class_count)(const Il2CppImage*);
    Il2CppClass*       (*image_get_class)(const Il2CppImage*, size_t);
    const char*        (*class_get_name)(Il2CppClass*);
    const char*        (*class_get_namespace)(Il2CppClass*);
    FieldInfo*         (*class_get_fields)(Il2CppClass*, void**);
    const char*        (*field_get_name)(FieldInfo*);
    size_t             (*field_get_offset)(FieldInfo*);
    const Il2CppType*  (*field_get_type)(FieldInfo*);
    const MethodInfo*  (*class_get_methods)(Il2CppClass*, void**);
    const char*        (*method_get_name)(const MethodInfo*);
    uint32_t           (*method_get_param_count)(const MethodInfo*);
    Il2CppClass*       (*class_from_name)(const Il2CppImage*, const char*, const char*);
    FieldInfo*         (*class_get_field_from_name)(Il2CppClass*, const char*);
    const MethodInfo*  (*class_get_method_from_name)(Il2CppClass*, const char*, int);
    const char*        (*type_get_name)(const Il2CppType*);
    Il2CppClass*       (*object_get_class)(Il2CppObject*);
    void               (*field_static_get_value)(FieldInfo*, void*);
    void               (*field_get_value)(Il2CppObject*, FieldInfo*, void*);
    Il2CppObject*      (*object_new)(Il2CppClass*);
    Il2CppObject*      (*runtime_invoke)(const MethodInfo*, void*, void**, Il2CppObject**);
    const char*        (*method_get_param_name)(const MethodInfo*, uint32_t);
};

extern QfApi api;
extern NSString* kQfLogPath;

struct QfCfg {
    bool box, health, name, skeleton, aim, aimVisibleOnly, wallbang, skins;
    float aimFov, aimSmooth;
    int  skinId;
    bool dumpOnStart;
};
extern QfCfg cfg;

bool     qf_api_init();
void     qf_log(NSString* fmt, ...);
void     qf_write_dump();
std::vector<Il2CppClass*> qf_all_classes();
Il2CppClass* qf_class(const char* shortName);
void*    qf_method_ptr(const MethodInfo* m);
void*    qf_hook(void* target, void* replace);
void*    qf_patch_branch(void* target, void* replace); // хук без трамплина (оригинал не вызывается)
void     qf_unhook(void* target);
const void* qf_boxes(int* count);

// игровая часть
bool     qf_game_bind();          // ищет Camera.main, список игроков
int      qf_esp_frame();          // считает экранные боксы, возвращает кол-во
void     qf_aim_tick();
void     qf_install_game_hooks(); // keyword-хуки (скины, прострел)
void     qf_save_cfg();
void     qf_load_cfg();

// оверлей/меню
void     qf_ui_start();
void     qf_ui_stop();
