#include "qf.h"
#include <math.h>

struct V3 { float x, y, z; };
struct Qt { float x, y, z, w; };

static Il2CppObject* g_cam = nullptr;
static Il2CppClass*  g_camCls = nullptr;
static Il2CppClass*  g_trCls = nullptr;
static bool g_bound = false;

struct Box { V3 pos; float dist; CGRect rect; float hp; int team; };
static Box g_boxes[32];
static int g_boxCount = 0;

// ---------- прямые вызовы il2cpp-методов (ABI совпадает для этих сигнатур) ----------
static V3  tr_pos(void* tr)            { static void* f; if (!f) { auto m = api.class_get_method_from_name(g_trCls, "get_position", 0); f = qf_method_ptr(m); } return ((V3(*)(void*))f)(tr); }
static void tr_set_rot(void* tr, Qt q) { static void* f; if (!f) { auto m = api.class_get_method_from_name(g_trCls, "set_rotation", 1); f = qf_method_ptr(m); } ((void(*)(void*, Qt))f)(tr, q); }
static void* obj_transform(void* o)    { static void* f; if (!f) { auto m = api.class_get_method_from_name(api.object_get_class((Il2CppObject*)o), "get_transform", 0); f = qf_method_ptr(m); } return f ? ((void*(*)(void*))f)(o) : nullptr; }
static V3  cam_w2s(V3 w)               { static void* f; if (!f) { auto m = api.class_get_method_from_name(g_camCls, "WorldToScreenPoint", 1); f = qf_method_ptr(m); } return ((V3(*)(void*, V3))f)(g_cam, w); }
static V3  cam_pos()                   { void* tr = obj_transform(g_cam); return tr ? tr_pos(tr) : V3{0,0,0}; }

static Il2CppObject* cam_main() {
    g_camCls = qf_class("Camera");
    if (!g_camCls) return nullptr;
    FieldInfo* f = api.class_get_field_from_name(g_camCls, "main");
    if (!f) return nullptr;
    Il2CppObject* v = nullptr;
    api.field_static_get_value(f, &v);
    return v;
}

// ---------- список игроков: ищем статическое поле List<...Player...> ----------
static Il2CppObject* g_list = nullptr;
static Il2CppClass*  g_playerCls = nullptr;

static Il2CppObject* find_player_list() {
    Il2CppClass* mc = qf_class("Match");
    Il2CppClass* holders[3] = { mc, qf_class("PlayerController"), qf_class("MatchController") };
    for (int h = 0; h < 3; h++) {
        Il2CppClass* k = holders[h];
        if (!k) continue;
        void* it = nullptr; FieldInfo* f = nullptr;
        while ((f = api.class_get_fields(k, &it))) {
            const Il2CppType* t = api.field_get_type ? api.field_get_type(f) : nullptr;
            const char* tn = t && api.type_get_name ? api.type_get_name(t) : "";
            if (!tn || !strstr(tn, "List")) continue;
            if (!strcasestr(tn, "Player")) continue;
            Il2CppObject* v = nullptr;
            api.field_static_get_value(f, &v);
            if (!v) continue;
            qf_log(@"qf: список игроков найден: %s.%s : %s", api.class_get_name(k), api.field_get_name(f), tn);
            return v;
        }
    }
    return nullptr;
}

static int list_items(Il2CppObject* list, void*** out) {
    if (!list) return 0;
    Il2CppClass* lc = api.object_get_class(list);
    FieldInfo* fi = api.class_get_field_from_name(lc, "_items");
    FieldInfo* fs = api.class_get_field_from_name(lc, "_size");
    if (!fi || !fs) return 0;
    uint8_t* base = (uint8_t*)list;
    void* arr = *(void**)(base + api.field_get_offset(fi));
    int size = *(int*)(base + api.field_get_offset(fs));
    if (!arr || size <= 0) return 0;
    *out = (void**)((uint8_t*)arr + 0x20); // Il2CppArray: header 0x10 + bounds 8 + len 4/8 -> data 0x20
    int cap = *(int*)((uint8_t*)arr + 0x18);
    return size < cap ? size : cap;
}

// ---------- поиск "здоровья" и "команды" по нечёткому имени поля ----------
static int read_int_field(void* obj, const char* key) {
    Il2CppClass* k = api.object_get_class((Il2CppObject*)obj);
    void* it = nullptr; FieldInfo* f = nullptr;
    while ((f = api.class_get_fields(k, &it))) {
        const char* n = api.field_get_name(f);
        if (n && (strcasestr(n, key))) {
            return *(int*)((uint8_t*)obj + api.field_get_offset(f));
        }
    }
    return -1;
}

bool qf_game_bind() {
    g_cam = cam_main();
    g_trCls = qf_class("Transform");
    if (!g_cam || !g_trCls) { qf_log(@"qf: Camera.main / Transform не найдены"); return false; }
    g_list = find_player_list();
    g_playerCls = qf_class("PlayerController");
    g_bound = true;
    qf_log(@"qf: привязка ок (cam=%p list=%p player=%p)", g_cam, g_list, g_playerCls);
    return true;
}

int qf_esp_frame() {
    if (!g_bound) return 0;
    if (!g_list) g_list = find_player_list();
    g_boxCount = 0;
    void** items = nullptr;
    int n = list_items(g_list, &items);
    if (n <= 0) return 0;
    V3 my = cam_pos();
    CGSize scr = [UIScreen mainScreen].bounds.size;
    for (int i = 0; i < n && g_boxCount < 32; i++) {
        void* p = items[i];
        if (!p) continue;
        void* tr = obj_transform(p);
        if (!tr) continue;
        V3 w = tr_pos(tr);
        float dx = w.x - my.x, dy = w.y - my.y, dz = w.z - my.z;
        float dist = sqrtf(dx*dx + dy*dy + dz*dz);
        if (dist > 300.f) continue;
        V3 head = { w.x, w.y + 1.75f, w.z };
        V3 s  = cam_w2s(w);
        V3 sh = cam_w2s(head);
        if (s.z < 0.1f || sh.z < 0.1f) continue;
        float x = s.x, y = scr.height - s.y;
        float hy = scr.height - sh.y;
        float hgt = fabsf(y - hy);
        if (hgt < 4 || hgt > 900) continue;
        float wid = hgt * 0.55f;
        Box b;
        b.pos = w; b.dist = dist;
        b.rect = CGRectMake(x - wid/2, hy, wid, hgt);
        b.hp = (float)read_int_field(p, "health");
        b.team = read_int_field(p, "team");
        g_boxes[g_boxCount++] = b;
    }
    return g_boxCount;
}

const void* qf_boxes(int* count) { if (count) *count = g_boxCount; return g_boxes; }

static Qt look_rotation(V3 fwd) {
    float len = sqrtf(fwd.x*fwd.x + fwd.y*fwd.y + fwd.z*fwd.z);
    if (len < 1e-5f) return Qt{0,0,0,1};
    fwd.x /= len; fwd.y /= len; fwd.z /= len;
    // up = (0,1,0)
    V3 right = { fwd.z, 0, -fwd.x };
    float rl = sqrtf(right.x*right.x + right.z*right.z);
    if (rl > 1e-5f) { right.x /= rl; right.z /= rl; }
    V3 up = { right.y*fwd.z - right.z*fwd.y, right.z*fwd.x - right.x*fwd.z, right.x*fwd.y - right.y*fwd.x };
    // матрица -> кватернион
    float m00 = right.x, m01 = up.x, m02 = fwd.x;
    float m10 = right.y, m11 = up.y, m12 = fwd.y;
    float m20 = right.z, m21 = up.z, m22 = fwd.z;
    Qt q; float tr = m00 + m11 + m22;
    if (tr > 0) {
        float s = sqrtf(tr + 1.0f) * 2;
        q.w = 0.25f * s; q.x = (m21 - m12) / s; q.y = (m02 - m20) / s; q.z = (m10 - m01) / s;
    } else if (m00 > m11 && m00 > m22) {
        float s = sqrtf(1.0f + m00 - m11 - m22) * 2;
        q.w = (m21 - m12) / s; q.x = 0.25f * s; q.y = (m01 + m10) / s; q.z = (m02 + m20) / s;
    } else if (m11 > m22) {
        float s = sqrtf(1.0f + m11 - m00 - m22) * 2;
        q.w = (m02 - m20) / s; q.x = (m01 + m10) / s; q.y = 0.25f * s; q.z = (m12 + m21) / s;
    } else {
        float s = sqrtf(1.0f + m22 - m00 - m11) * 2;
        q.w = (m10 - m01) / s; q.x = (m02 + m20) / s; q.y = (m12 + m21) / s; q.z = 0.25f * s;
    }
    return q;
}

void qf_aim_tick() {
    if (!cfg.aim || g_boxCount <= 0) return;
    CGSize scr = [UIScreen mainScreen].bounds.size;
    float cx = scr.width/2, cy = scr.height/2;
    float best = 1e9f; int bi = -1;
    float fov = cfg.aimFov;
    for (int i = 0; i < g_boxCount; i++) {
        CGRect r = g_boxes[i].rect;
        float px = CGRectGetMidX(r), py = CGRectGetMinY(r) + r.size.height*0.25f;
        float d = hypotf(px - cx, py - cy);
        if (d > fov) continue;
        if (d < best) { best = d; bi = i; }
    }
    if (bi < 0) return;
    V3 my = cam_pos();
    V3 tgt = { g_boxes[bi].pos.x, g_boxes[bi].pos.y + 1.55f, g_boxes[bi].pos.z };
    V3 dir = { tgt.x - my.x, tgt.y - my.y, tgt.z - my.z };
    void* ctr = obj_transform(g_cam);
    if (!ctr) return;
    Qt want = look_rotation(dir);
    Qt cur = {0,0,0,1};
    void* mget = qf_method_ptr(api.class_get_method_from_name(g_trCls, "get_rotation", 0));
    if (mget) cur = ((Qt(*)(void*))mget)(ctr);
    float t = cfg.aimSmooth <= 0 ? 1.f : (1.f / cfg.aimSmooth);
    if (t > 1) t = 1;
    Qt out;
    out.x = cur.x + (want.x - cur.x) * t;
    out.y = cur.y + (want.y - cur.y) * t;
    out.z = cur.z + (want.z - cur.z) * t;
    out.w = cur.w + (want.w - cur.w) * t;
    float nl = sqrtf(out.x*out.x + out.y*out.y + out.z*out.z + out.w*out.w);
    if (nl > 1e-5f) { out.x/=nl; out.y/=nl; out.z/=nl; out.w/=nl; }
    tr_set_rot(ctr, out);
}

// ---------- хуки по ключевым словам: логируем, форсим только при включённом флаге ----------
static int  (*orig_pen)(void*, void*, void*) = nullptr;
static int hook_pen(void* a, void* b, void* c) {
    if (cfg.wallbang) return 1;   // "пробить можно" — если метод возвращает bool
    return orig_pen ? orig_pen(a, b, c) : 0;
}
static int pen_force(void* a, void* b, void* c) { (void)a; (void)b; (void)c; return 1; }

static void* (*orig_skin)(void*) = nullptr;
static void* hook_skin(void* self) {
    void* r = orig_skin ? orig_skin(self) : nullptr;
    if (cfg.skins && cfg.skinId > 0) qf_log(@"qf: skin hook self=%p (id=%d)", self, cfg.skinId);
    return r;
}

void qf_install_game_hooks() {
    auto all = qf_all_classes();
    int npen = 0, nskin = 0;
    for (auto k : all) {
        const char* cn = api.class_get_name(k);
        if (!cn) continue;
        bool interesting = strcasestr(cn, "Hit") || strcasestr(cn, "Bullet") || strcasestr(cn, "Weapon") || strcasestr(cn, "Skin") || strcasestr(cn, "Damage");
        if (!interesting) continue;
        void* it = nullptr; const MethodInfo* m = nullptr;
        while ((m = api.class_get_methods(k, &it))) {
            const char* mn = api.method_get_name(m);
            if (!mn) continue;
            void* p = qf_method_ptr(m);
            if (!p) continue;
            if (npen < 12 && (strcasestr(mn, "Penetrat") || strcasestr(mn, "CanHit") || strcasestr(mn, "ThroughtWall") || strcasestr(mn, "IgnoreWall"))) {
                if (api.method_get_param_count(m) == 3 && !orig_pen) {
                    orig_pen = (int(*)(void*,void*,void*))qf_hook(p, (void*)hook_pen);
                    if (!orig_pen) { qf_patch_branch(p, (void*)pen_force); orig_pen = nullptr; }
                    qf_log(@"qf: hook %s::%s (прострел)", cn, mn);
                    npen++;
                }
            }
            if (nskin < 12 && (strcasestr(mn, "GetSkin") || strcasestr(mn, "ResolveSkin")) && api.method_get_param_count(m) == 1) {
                if (!orig_skin) {
                    orig_skin = (void*(*)(void*))qf_hook(p, (void*)hook_skin);
                    qf_log(@"qf: hook %s::%s (скин)", cn, mn);
                    nskin++;
                }
            }
        }
    }
    qf_log(@"qf: хуки расставлены (прострел=%d, скин=%d)", npen, nskin);
}
