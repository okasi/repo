// Types with a variable number of parameters (Swift 5.9: `struct S<each T>`).
// iOS 16's Swift runtime can neither read them in a type's name nor compare them.
// Here those parts of a name are worked out and replaced by a reference to a made-up
// type that stands for the result, so the runtime can carry on with the rest.
#import <Foundation/Foundation.h>
#include "scan.h"
#include <exception>
#include <dlfcn.h>
#include <mach/mach.h>
#include <mach-o/getsect.h>
#include <mach-o/dyld.h>
#include <os/log.h>
#include <functional>
#include <map>
#include <mutex>
#include <string>
#include <vector>

struct Response { const void *type; size_t state; };
struct Name { const char *p; size_t n; };
extern "C" {
const void *swift_getTypeByMangledNameInContextInMetadataState(size_t, const char *, size_t, const void *, const void *const *);
Response swift_getGenericMetadata(size_t, const void *const *, const void *);   // by way of `generic` below
Response swift_getOpaqueTypeMetadata(size_t, const void *const *, const void *, unsigned);
Response swift_getAssociatedTypeWitness(size_t, const void *, const void *, const void *, const void *);
const void *swift_conformsToProtocol(const void *, const void *);
char *ok_room(const char *near, size_t n);
void ok_hook(void *function, void *replacement, void **original);
extern const char ok_thunks[] __asm__("_ok_thunks");
__attribute__((visibility("hidden"))) const void *ok_thunk_types[4096];
}
#define LOG(...) os_log_error(OS_LOG_DEFAULT, "OKCompat: " __VA_ARGS__)

// The made-up types' accessors: each returns its entry of ok_thunk_types.
__asm__(".text\n.p2align 2\n_ok_thunk_common:\n adrp x17, _ok_thunks@PAGE\n add x17, x17, _ok_thunks@PAGEOFF\n sub x16, x16, x17\n"
        "adrp x17, _ok_thunk_types@PAGE\n add x17, x17, _ok_thunk_types@PAGEOFF\n ldr x1, [x17, x16]\n b _swift_checkMetadataState\n"
        ".p2align 3\n_ok_thunks:\n.rept 4096\n adr x16, .\n b _ok_thunk_common\n.endr\n");

template <class T> static const T *rel(const void *at) { int32_t r = *(const int32_t *)at; return r ? (const T *)((const char *)at + r) : nullptr; }
template <class T> static const T *relMaybe(const void *at, int32_t mask = 1) {   // low bit: by way of a pointer
    int32_t r = *(const int32_t *)at; if (!r) return nullptr; const char *p = (const char *)at + (r & ~mask); return r & 1 ? *(const T *const *)p : (const T *)p;
}

// How many words the method tables of a class take; -1 if there is something else too. See settle().
static int tables(const uint32_t *d, const uint32_t *at) {
    if ((*d & 31) != 16) return 0;
    if (*d & 0x200b0000) return -1;
    int n = 0; if (*d >> 31) n += 2 + 2 * at[1]; if (*d >> 30 & 1) n += 1 + 3 * at[n]; return n;
}

// What hide() has changed: a declaration's parameters as they were.
static std::map<const void *, std::vector<uint8_t>> &hiddenParams() { static auto *m = new std::map<const void *, std::vector<uint8_t>>; return *m; }   // on first use: that is before globals are set up
static std::mutex hiddenLock;

// A generic declaration's parameters.
struct Sig {
    const uint32_t *d; unsigned np = 0, nr = 0, nk = 0, packs = 0, shapes = 0; const uint8_t *params = nullptr; std::vector<uint8_t> was; const uint32_t *reqs = nullptr; std::vector<uint16_t> shape;
    bool ok = false, variadic = false; std::vector<unsigned> depth;   // depth: parameters up to and including each level
    explicit Sig(const void *desc) : d((const uint32_t *)desc) {
        while (d && !(*d & 0x80)) d = relMaybe<uint32_t>(d + 1);
        if (!d) return;
        unsigned k = *d & 31, at = k == 16 ? 52 : k == 17 || k == 18 ? 36 : k == 1 ? 12 : k == 2 || k == 4 ? 8 : 0; if (!at) return;
        const uint16_t *h = (const uint16_t *)((const char *)d + at); np = h[0]; nr = h[1]; nk = h[2]; params = (const uint8_t *)(h + 4);
        reqs = (const uint32_t *)(params + ((np + 3) & ~3)); ok = true;
        for (unsigned i = 0; i < np; i++) if ((params[i] & 63) == 1) variadic = true;
        if (variadic) { std::lock_guard<std::mutex> g(hiddenLock); auto w = hiddenParams().find(params); if (w != hiddenParams().end()) was = w->second; }
        if (variadic) { const uint16_t *at = (const uint16_t *)(reqs + 3 * nr + (h[3] ? 0 : tables(d, reqs + 3 * nr))); packs = at[0]; shapes = at[1]; shape.assign(at + 2, at + 2 + 4 * packs); }
        if (variadic && k == 4) hidden();
        if (const void *up = relMaybe<void>(d + 1)) depth = Sig(up).depth;
        if (depth.empty() || depth.back() != np) depth.push_back(np);
    }
    // The signature of `some View` ends with what is hidden (its type, and how that conforms), which nobody passes along.
    void hidden() {
        struct Tail { unsigned types, reqs, tables; }; static std::map<const void *, Tail> known; static std::mutex own; std::lock_guard<std::mutex> g(own);
        auto i = known.find(d);
        if (i == known.end()) {
            Tail t = { 0, 0, 0 }; int deepest = -1; unsigned total = *d >> 16; bool good = true;
            for (unsigned j = 0; j < nr; j++) {   // what a requirement is about ends with its parameter: x, q_, q0_, qd__, qd0__ or Qz, Qy_ and so on
                const char *n = rel<char>(reqs + 3 * j + 1); size_t len = 0; while (n[len]) len += n[len] > 0 && n[len] < 0x18 ? 5 : 1;
                int dep = 0; unsigned at = 0; const char *e = n + len - 1;
                if (*e == '_') {
                    auto number = [&]() { int v = -1, by = 1; for (e--; e > n && isdigit((uint8_t)*e); e--, by *= 10) v = MAX(v, 0) + by * (*e - '0'); return v + 1; };   // from its '_' back
                    at = number(); if (*e == '_') { dep = number() + 1; if (*e != 'd') good = false; } else at++;
                }
                bool table = !(reqs[3 * j] & 31) && reqs[3 * j] & 0x80;
                if (dep > deepest) { deepest = dep; t = { 0, 0, 0 }; }
                if (dep == deepest) { t.types = MAX(t.types, at + 1); t.reqs++; t.tables += table; } else if (t.reqs) good = false;   // these come last
            }
            if (!good || t.types + t.tables != total || t.types >= np) { os_log_error(OS_LOG_DEFAULT, "OKCompat: a variadic opaque type isn't understood"); t = { 0, 0, 0 }; }
            i = known.emplace(d, t).first;
        }
        const Tail &t = i->second; np -= t.types; nr -= t.reqs; nk -= t.types + t.tables;
        for (unsigned j = 0; j < packs; j++) if (shape[4 * j]) shape[4 * j + 1] -= t.types;
    }
    bool isPack(unsigned i) const { return (params[i] & 63) == 1; }
    bool key(unsigned i) const { return (was.empty() ? params[i] : was[i]) & 0x80 || isPack(i); }   // see hide()
    int flat(unsigned dep, unsigned i) const { if (dep >= depth.size()) return -1; unsigned r = (dep ? depth[dep - 1] : 0) + i; return r < depth[dep] ? (int)r : -1; }
    int slot(unsigned i) const { if (!key(i)) return -1; int s = shapes; while (i--) s += key(i); return s; }
    int length(unsigned slotOf) const { for (unsigned i = 0; i < packs; i++) if (shape[4 * i + 1] == slotOf) return shape[4 * i + 2]; return -1; }
};
static bool isVariadic(const void *desc) {
    uint32_t f = *(const uint32_t *)desc, k = f & 31; if (!(f & 0x80)) return false;
    const uint16_t *h = (const uint16_t *)((const char *)desc + (k == 16 ? 52 : k == 4 ? 8 : 36)); const uint8_t *p = (const uint8_t *)(h + 4);
    for (unsigned i = 0; i < h[0]; i++) if ((p[i] & 63) == 1) return true;
    return false;
}

// Also those with a parameter that needn't be copyable: iOS 16 stops at that requirement.
static bool isNewer(const void *desc) {
    uint32_t f = *(const uint32_t *)desc; if ((f & 31) < 16 || !(f & 0x80)) return false; if (isVariadic(desc)) return true;
    const uint16_t *h = (const uint16_t *)((const char *)desc + ((f & 31) == 16 ? 52 : 36)); const uint32_t *r = (const uint32_t *)((const char *)(h + 4) + ((h[0] + 3) & ~3));
    for (unsigned i = 0; i < h[1]; i++) if ((r[3 * i] & 31) == 5) return true;
    return false;
}

static std::mutex lock;
// Equal lists get the same address, which is how iOS 16 tells types apart. Swift marks a list that stays by the low bit.
static const void *keep(const void *const *e, size_t n) {
    static std::map<std::vector<const void *>, const void **> all;
    std::lock_guard<std::mutex> g(lock); auto &r = all[std::vector<const void *>(e, e + n)];
    if (!r) { r = (const void **)malloc(8 * (n + 1)); memcpy(r, e, 8 * n); r[n] = nullptr; }
    return (const char *)r + 1;
}
static const void *const *elements(const void *pack) { return (const void *const *)((uintptr_t)pack & ~1ull); }

extern "C" __attribute__((visibility("default"))) const void *swift_allocateMetadataPack(const void *const *p, size_t n) { return keep(elements(p), n); }
extern "C" __attribute__((visibility("default"))) const void *swift_allocateWitnessTablePack(const void *const *p, size_t n) { return keep(elements(p), n); }

struct Context { const void *desc; const void *const *args; };
// Names in here have whole pointers after a reference's control byte instead of 32-bit distances.
// open: mentions a parameter; many: one that is a list of `len` types, not yet taken apart.
struct Node { enum Kind { Type, Ident, Empty, First, Other, Opaque, Pack, Spread, Note, Conforms, How } k = Type; std::string t; bool open = false, many = false; long len = -1; std::vector<std::string> e; };
static std::string ref(char c, const void *p) { std::string s(1, c); s.append((const char *)&p, 8); return s; }
static const void *refOf(const std::string &s) { if (s.size() != 9 || (s[0] != 1 && s[0] != 2)) return nullptr; const void *p; memcpy(&p, s.data() + 1, 8); return s[0] == 2 ? *(const void *const *)p : p; }

struct Decoder {
    const char *near; Context c; Sig sig; bool own;   // own: the context's parameters are ours to look up, since it is variadic
    Decoder(const char *n, Context x) : near(n), c(x), sig(x.desc), own(x.desc && sig.variadic) {}

    // A reference to a made-up type standing for this one.
    std::string stand(const void *type) {
        static std::map<const void *, const void *> made; static unsigned count;
        std::lock_guard<std::mutex> g(lock); auto &m = made[type];
        if (!m) {
            int32_t *d = count < 4096 ? (int32_t *)ok_room(near, 32) : nullptr; if (!d) return "";
            const char *fn = ok_thunks + 8 * count; intptr_t to = fn - (const char *)(d + 3); if (to != (int32_t)to) return "";
            ok_thunk_types[count++] = type; memset(d, 0, 32); d[0] = 0x51; strcpy((char *)(d + 7), "OK"); d[2] = 20; d[3] = (int32_t)to; m = d;
        }
        return ref(1, m);
    }
    static const void *stoodFor(const std::string &t) {
        const char *d = (const char *)refOf(t); if (!d || *(const uint32_t *)d != 0x51) return nullptr;
        const char *fn = rel<char>(d + 12); return fn >= ok_thunks && fn < ok_thunks + 8 * 4096 ? ok_thunk_types[(fn - ok_thunks) / 8] : nullptr;
    }
    Name write(const std::string &t) {
        std::string o; std::vector<std::pair<size_t, const char *>> at;
        for (size_t i = 0; i < t.size();) { uint8_t b = t[i]; o += b; if (b && b < 0x18) { const char *p; memcpy(&p, &t[i + 1], 8); at.push_back({ o.size(), p }); o.append(4, 1); i += 9; } else i++; }
        char *q = ok_room(near, o.size() + 1); if (!q) return {};
        memcpy(q, o.c_str(), o.size() + 1);
        for (auto &a : at) { intptr_t r = a.second - (q + a.first); if (r != (int32_t)r) return {}; int32_t v = (int32_t)r; memcpy(q + a.first, &v, 4); }
        return { q, o.size() };
    }
    const void *type(const std::string &t, bool open) {
        if (const void *s = stoodFor(t)) return s;
        static std::map<std::string, const void *> known;
        if (!open) { std::lock_guard<std::mutex> g(lock); auto i = known.find(t); if (i != known.end()) return i->second; }
        if (open && own) return nullptr;
        Name n = write(t); if (!n.p) return nullptr;
        const void *r = swift_getTypeByMangledNameInContextInMetadataState(255, n.p, n.n, open ? c.desc : nullptr, open ? c.args : nullptr);
        if (r && !open) { std::lock_guard<std::mutex> g(lock); known[t] = r; }
        return r;
    }
    const void *type(const Node &n) { return n.k == Node::Type && !n.many ? type(n.t, n.open) : nullptr; }

    const void *protocol(const Node &p) {
        if (const void *d = refOf(p.t)) return d;
        const char *e = (const char *)type(p.t + "_p", false); if (!e || *(const uint32_t *)(e + 12) != 1) return nullptr;
        return (const void *)(*(const uintptr_t *)(e + 16) & ~3ull);
    }
    const void *associated(const void *t, const std::string &name, const void *proto) {
        const uint32_t *d = (const uint32_t *)proto; const char *names = rel<char>(d + 5); unsigned want = 0, seen = 0; if (!names) return nullptr;
        for (;; want++) { const char *e = strchrnul_(names); if (std::string(names, e) == name) break; if (!*e) return nullptr; names = e + 1; }
        const void *w = swift_conformsToProtocol(t, proto); if (!w) return nullptr;
        const uint32_t *r = d + 6 + 3 * d[3];
        for (unsigned i = 0; i < d[4]; i++) if ((r[2 * i] & 15) == 7 && seen++ == want) return swift_getAssociatedTypeWitness(255, w, t, r - 2, r + 2 * i).type;
        return nullptr;
    }
    static const char *strchrnul_(const char *s) { while (*s && *s != ' ') s++; return s; }

    // What a generic declaration is called with: list lengths, types, then conformances.
    bool arguments(const Sig &s, const std::vector<Node> &a, std::vector<const void *> &k) {
        if (a.size() != s.np) return false;
        k.assign(s.nk + 1, nullptr);
        for (unsigned i = 0; i < s.np; i++) {
            int at = s.slot(i); if (at < 0) continue; if (at >= (int)s.nk) return false;
            if (!s.isPack(i)) { if (!(k[at] = type(a[i]))) return false; continue; }
            if (a[i].k != Node::Pack) return false;
            std::vector<const void *> e; for (auto &x : a[i].e) { const void *m = type(x, a[i].open); if (!m) return false; e.push_back(m); }
            int len = s.length(at); if (len < 0) return false;
            k[len] = (const void *)e.size(); k[at] = keep(e.data(), e.size());
        }
        unsigned at = s.shapes; for (unsigned i = 0; i < s.np; i++) at += s.key(i);
        for (unsigned i = 0; i < s.nr; i++) {
            const uint32_t *r = s.reqs + 3 * i; if ((r[0] & 31) || !(r[0] & 0x80)) continue;
            if (at >= s.nk) return false;
            if (r[2] & 2) return false;   // an Objective-C protocol has no table
            const void *proto = relMaybe<void>(r + 2, 3); const char *n = rel<char>(r + 1); if (!proto || !n) return false;
            Decoder in(near, { s.d, k.data() }); if (!in.sig.variadic) in.own = true;
            size_t len = 0; while (n[len]) len += n[len] > 0 && n[len] < 0x18 ? 5 : 1;
            auto table = [&](int index) -> const void * { std::string t = in.decode(in.read({ n, len }), index); const void *m = t.empty() ? nullptr : in.type(t, false); return m ? swift_conformsToProtocol(m, proto) : nullptr; };
            if (r[0] & 0x20) {
                int ls = s.length(at); if (ls < 0) return false;
                std::vector<const void *> w; for (size_t j = 0; j < (size_t)k[ls]; j++) { const void *t = table((int)j); if (!t) return false; w.push_back(t); }
                k[at++] = keep(w.data(), w.size());
            } else if (!(k[at++] = table(-1))) return false;
        }
        return true;
    }

    static std::string read(Name n) {
        std::string t;
        for (size_t i = 0; i < n.n;) { uint8_t b = n.p[i]; t += b; if (b && b < 0x18) { if (i + 5 > n.n) return ""; int32_t r; memcpy(&r, n.p + i + 1, 4); const char *p = n.p + i + 1 + r; t.append((const char *)&p, 8); i += 5; } else i++; }
        return t;
    }

    // An Objective-C protocol's own name ends in "_p" and can be shortened by what it says earlier: "4Some" "AA" is Some.Some.
    // Within another name that would mean something else, so write it out in full.
    static std::string spelled(const char *name) {
        std::string t = name; if (t.size() > 2 && !t.compare(t.size() - 2, 2, "_p")) t.resize(t.size() - 2);
        t = Decoder(name, { nullptr, nullptr }).decode(t + "P", -1); if (!t.empty()) t.pop_back();
        return t;
    }

    // The name with every variadic part and, in a variadic context, every parameter replaced; empty if something in it is unknown.
    std::string decode(const std::string &s, int index) {
        std::vector<Node> st, sub; std::vector<std::string> words; size_t i = 0;
        auto fail = [&]() { return std::string(); };
        auto pop = [&](Node &n) { if (st.empty()) return false; n = st.back(); st.pop_back(); return true; };
        auto popType = [&](Node &n) { return !st.empty() && st.back().k == Node::Type && pop(n); };
        auto top = [&](Node::Kind k) { return !st.empty() && st.back().k == k; };
        auto natural = [&]() { int n = -1; while (i < s.size() && isdigit((uint8_t)s[i])) n = MAX(n, 0) * 10 + s[i++] - '0'; return n; };
        auto number = [&]() { int n = natural(); if (i >= s.size() || s[i] != '_') return -1; i++; return n + 1; };
        auto put = [&](Node::Kind k, std::string t, bool open = false, bool many = false) { Node x; x.k = k; x.t = t; x.open = open; x.many = many; st.push_back(x); };
        auto parameter = [&](unsigned d, unsigned n, std::string t) {
            if (!own) { put(Node::Type, t, true); return c.desc != nullptr; }
            int f = sig.flat(d, n); if (f < 0) return false; int at = sig.slot(f); if (at < 0) return false;
            if (sig.isPack(f)) {
                if (index < 0) { put(Node::Type, t, true, true); st.back().len = (long)c.args[sig.length(at)]; return true; }
                put(Node::Type, stand(elements(c.args[at])[index]));
            } else put(Node::Type, stand(c.args[at]));
            return !st.back().t.empty();
        };
        auto param = [&](std::string &t, unsigned &d, unsigned &n) {   // after 'q'
            size_t from = i; d = 0; int a, b;
            if (i >= s.size()) return false;
            if (s[i] == 'd') { i++; a = number(); b = number(); if (a < 0 || b < 0) return false; d = a + 1; n = b; } else if (s[i] == 'z') { i++; n = 0; } else { if ((b = number()) < 0) return false; n = b + 1; }
            t = "q" + s.substr(from, i - from); return true;
        };
        // Type arguments back to the 'y'; several levels are simply one after another.
        auto args = [&](std::vector<Node> &a, std::string &t) {
            for (;;) {
                if (st.empty()) return false; Node n = st.back(); st.pop_back(); t = n.t + t;
                if (n.k == Node::Empty) return true;
                if (n.k == Node::First) continue;
                if (n.k != Node::Type && n.k != Node::Pack) return false;
                a.insert(a.begin(), n);
            }
        };
        while (i < s.size()) {
            uint8_t b = s[i++];
            if (b && b < 0x18) {
                std::string t = s.substr(i - 1, 9); i += 8;
                if (b == 12) {   // an Objective-C protocol
                    const char *d; memcpy(&d, &t[1], 8); std::string p = spelled(d + 4 + *(const int32_t *)(d + 4)); if (p.empty()) return fail();
                    put(Node::Type, p); sub.push_back(st.back()); continue;
                }
                if (b != 1 && b != 2) { put(Node::Other, t); continue; }
                const void *d = refOf(t); unsigned k = d ? *(const uint32_t *)d & 31 : 0;
                if (k == 4) { put(Node::Opaque, t); continue; }
                put(Node::Type, t); sub.push_back(st.back()); continue;
            }
            if (isdigit(b)) {
                i--; bool w = s[i] == '0'; if (w) i++; std::string id;
                if (i < s.size() && w && s[i] == '0') return fail();   // punycode
                bool more = w;
                do {
                    while (more && i < s.size() && isalpha((uint8_t)s[i])) { char ch = s[i++]; unsigned x; if (islower(ch)) x = ch - 'a'; else { x = ch - 'A'; more = false; } if (x >= words.size()) return fail(); id += words[x]; }
                    if (i < s.size() && s[i] == '0' && w) { i++; break; }
                    int n = natural(); if (n <= 0 || i + n > s.size()) return fail();
                    std::string part = s.substr(i, n); i += n; id += part;
                    int from = -1; for (int j = 0; j <= n; j++) {   // words, as the compiler splits them
                        auto starts = [&](int q) { return !(isdigit((uint8_t)part[q]) || part[q] == '_'); };
                        char ch = j < n ? part[j] : 0, pr = j ? part[j - 1] : 0;
                        if (from >= 0 && (ch == '_' || ch == 0 || (!isupper((uint8_t)pr) && isupper((uint8_t)ch)))) { if (j - from >= 2 && words.size() < 26) words.push_back(part.substr(from, j - from)); from = -1; }
                        if (from < 0 && j < n && starts(j)) from = j;
                    }
                } while (more);
                put(Node::Ident, std::to_string(id.size()) + id); sub.push_back(st.back()); continue;
            }
            Node n, m; std::string t;
            switch (b) {
            case 'y': put(Node::Empty, "y"); break;
            case '_': put(Node::First, "_"); break;
            case 's': put(Node::Other, "s"); break;
            case 'A': {
                int r = -1;
                for (;;) {
                    if (i >= s.size()) return fail(); char ch = s[i++]; bool last = isupper((uint8_t)ch);
                    if (isalpha((uint8_t)ch)) { unsigned x = tolower(ch) - 'a'; if (x >= sub.size()) return fail(); do st.push_back(sub[x]); while (--r > 0); r = -1; if (last) break; continue; }
                    if (ch == '_') { size_t x = r + 27; if (x >= sub.size()) return fail(); st.push_back(sub[x]); break; }
                    i--; if ((r = natural()) < 0) return fail();
                }
                break;
            }
            case 'B': { size_t f = i - 1; if (i >= s.size()) return fail(); char ch = s[i++]; if (ch == 'i' || ch == 'f') number(); else if (!strchr("bopwBDjct", ch)) return fail(); put(Node::Type, s.substr(f, i - f)); break; }
            case 'S': {
                if (i >= s.size()) return fail();
                if (s[i] == 'o' || s[i] == 'C') { put(Node::Other, s.substr(i - 1, 2)); i++; break; }
                if (s[i] == 'g') { i++; if (!popType(n)) return fail(); n.t += "Sg"; st.push_back(n); sub.push_back(n); break; }
                int r = natural(); std::string q = "S"; if (s[i] == 'c') { q += 'c'; i++; } if (i >= s.size()) return fail(); q += s[i++];
                do put(Node::Type, q); while (--r > 0);
                break;
            }
            case 'C': case 'V': case 'O': case 'P': case 'a':
                if (!pop(n) || n.k != Node::Ident || !pop(m) || (m.k != Node::Type && m.k != Node::Ident && m.k != Node::Other)) return fail();
                put(Node::Type, m.t + n.t + (char)b); sub.push_back(st.back()); break;
            case 'G': {
                std::vector<Node> a; if (!args(a, t) || !popType(n)) return fail();
                Node g = joined(a); bool pack = false; for (auto &x : a) pack |= x.k == Node::Pack;
                const void *d = refOf(n.t); if (d && isNewer(d)) pack = true;
                g.t = n.t + t + "G";
                if (pack && !g.many) {
                    std::vector<const void *> k; Sig q(d); if (!q.ok || !arguments(q, a, k)) return fail();
                    const void *r = swift_getGenericMetadata(255, k.data(), d).type; if (!r || (g.t = stand(r)).empty()) return fail();
                    g.open = false;
                }
                st.push_back(g); sub.push_back(g); break;
            }
            case 't': {
                std::vector<Node> a; std::vector<std::string> names; int found = 0;
                if (top(Node::Empty)) pop(n);
                else for (bool first = false; !first;) {
                    std::string label; if (top(Node::First)) { pop(m); first = true; }
                    if (top(Node::Ident)) { pop(m); label = m.t; }
                    if (st.empty() || (st.back().k != Node::Type && st.back().k != Node::Spread)) return fail();
                    pop(n); a.insert(a.begin(), n); names.insert(names.begin(), label);
                }
                Node g = joined(a); std::string only;
                for (size_t j = 0; j < a.size(); j++) {
                    std::vector<std::string> one = { a[j].t }; for (auto &x : a[j].k == Node::Spread ? a[j].e : one) { if (!found) only = x; g.t += x + names[j] + (found++ ? "" : "_"); }
                }
                g.t = !found ? "yt" : found == 1 && names[0].empty() ? only : g.t + "t"; st.push_back(g); break;
            }
            case 'x': if (!parameter(0, 0, "x")) return fail(); break;
            case 'q': { unsigned d, x; if (!param(t, d, x) || !parameter(d, x, t)) return fail(); break; }
            case 'm': case 'z': case 'n': case 'h':
                if (!popType(n)) return fail(); n.t += (char)b; st.push_back(n); break;
            case 'K': put(Node::Note, "K"); break;
            // How the parameters conform to what is asked of them, where that isn't obvious. Only a hint, so it is left out.
            case 'H': {
                auto protocol = [&]() { if (popType(m)) return true; return pop(m) && m.k == Node::Ident && pop(m); };
                if (i >= s.size()) return fail(); char ch = s[i++];
                if (ch == 'P' || ch == 'p') { if (!protocol()) return fail(); put(Node::How, ""); break; }
                if (ch != 'C' && ch != 'X') return fail();
                if (top(Node::Empty)) pop(m); else for (bool first = false; !first;) { if (top(Node::First)) { pop(m); first = true; } if (!top(Node::Conforms)) return fail(); pop(m); }
                if (ch == 'C') { if (top(Node::How)) pop(m); else if (!pop(m) || !protocol()) return fail(); if (!popType(m)) return fail(); }
                put(Node::Conforms, ""); break;
            }
            case 'g': if (number() < 0 || !top(Node::Conforms)) return fail(); pop(m); break;
            case 'Y': {
                if (i >= s.size()) return fail(); char ch = s[i++];
                if (ch == 'a' || ch == 'b' || ch == 'u' || ch == 'A' || ch == 'T') put(Node::Note, std::string("Y") + ch);
                else if (ch == 'c' || ch == 'K') { if (!popType(n)) return fail(); n.k = Node::Note; n.t += std::string("Y") + ch; st.push_back(n); }
                else return fail();
                break;
            }
            case 'c': case 'X': {
                std::string o(1, (char)b); if (b == 'X') { if (i >= s.size()) return fail(); o += s[i++]; }
                char ch = b == 'c' ? 'c' : o[1];
                if (strchr("wou", ch)) { if (!popType(n)) return fail(); n.t += o; st.push_back(n); break; }
                if (ch == 'M') { if (i >= s.size() || !popType(n)) return fail(); n.t += o + s[i++]; st.push_back(n); break; }
                if (ch == 'm' || ch == 'p') { if (ch == 'm') { if (i >= s.size()) return fail(); o += s[i++]; } if (!popType(n)) return fail(); n.t += o; st.push_back(n); break; }
                if (ch == 'j') {   // an existential with parameters: its shape, then their types
                    std::vector<Node> a; while (popType(n)) { a.insert(a.begin(), n); t = n.t + t; }
                    if (!pop(m) || m.k != Node::Other) return fail(); n = joined(a); n.t = m.t + t + o; st.push_back(n); break;
                }
                if (ch == 'l') { if (!protocols(st, n)) return fail(); n.t += o; st.push_back(n); break; }
                if (!strchr("cEBKCfA", ch)) return fail();
                std::string notes; Node g; while (top(Node::Note)) { pop(n); notes = n.t + notes; g.open |= n.open; g.many |= n.many; g.len = MAX(g.len, n.len); }
                for (int j = 0; j < 2; j++) { if (!top(Node::Empty) && !top(Node::Type) && !top(Node::Spread)) return fail(); pop(n);
                    if (n.k == Node::Spread) { n.t = n.e.empty() ? "y" : n.e[0]; for (size_t q = 1; q < n.e.size(); q++) n.t += (q == 1 ? "_" : "") + n.e[q]; if (n.e.size() > 1) n.t += "t"; }
                    g.t = n.t + g.t; g.open |= n.open; g.many |= n.many; g.len = MAX(g.len, n.len); }
                g.t += notes + o; st.push_back(g); break;
            }
            case 'p': if (!protocols(st, n)) return fail(); n.t += "p"; st.push_back(n); break;
            case 'Q': {
                if (i >= s.size()) return fail(); char ch = s[i++];
                if (ch == 'p') {   // a type for each element of a list
                    Node count; if (!popType(count) || !popType(n)) return fail();
                    if (!count.many || count.len < 0) return fail();
                    Node g; g.k = Node::Spread; for (long j = 0; j < count.len; j++) { std::string e = decode(n.t, (int)j); if (e.empty()) return fail(); g.e.push_back(e); }
                    st.push_back(g); break;
                }
                if (ch == 'P') {
                    Node g; g.k = Node::Pack; if (top(Node::Empty)) { pop(n); st.push_back(g); break; }
                    std::vector<Node> a; for (bool first = false; !first;) { if (top(Node::First)) { pop(m); first = true; } if (st.empty() || (st.back().k != Node::Type && st.back().k != Node::Spread)) return fail(); pop(n); a.insert(a.begin(), n); }
                    Node j = joined(a); g.open = j.open; g.many = j.many; g.len = j.len; g.t = t; if (g.many) return fail();
                    for (auto &x : a) if (x.k == Node::Spread) g.e.insert(g.e.end(), x.e.begin(), x.e.end()); else g.e.push_back(x.t);
                    st.push_back(g); break;
                }
                if (strchr("xyzXYZ", ch)) {   // a type a parameter's conformance names
                    std::string after(1, ch); Node base; bool given = false;
                    if (tolower(ch) == 'y') { unsigned d, x; std::string q; if (!param(q, d, x) || !parameter(d, x, q)) return fail(); after += q.substr(1); pop(base); given = true; }
                    else if (tolower(ch) == 'z') { if (!parameter(0, 0, "x")) return fail(); pop(base); given = true; }
                    std::vector<std::pair<Node, Node>> path;   // name, protocol
                    for (bool first = false; !first;) {
                        if (islower(ch)) first = true; else if (top(Node::First)) { pop(m); t = "_" + t; first = true; }
                        if (!pop(n)) return fail(); Node p; if (n.k != Node::Ident) { p = n; if (!pop(n) || n.k != Node::Ident) return fail(); }
                        path.insert(path.begin(), { n, p }); t = n.t + p.t + t;
                    }
                    if (!given && !popType(base)) return fail();
                    Node g = base; g.t = given ? t + "Q" + after : base.t + t + "Q" + after;
                    if (!base.many && !base.open) {
                        const void *r = type(base); for (auto &x : path) { if (!r || x.second.t.empty()) return fail(); const void *pr = protocol(x.second); r = pr ? associated(r, x.first.t.substr(x.first.t.find_first_not_of("0123456789")), pr) : nullptr; }
                        if (!r || (g.t = stand(r)).empty()) return fail();
                    }
                    st.push_back(g); sub.push_back(g); break;
                }
                if (ch == 'o') {
                    size_t f = i; int x = number(); if (x < 0) return fail(); std::string num = s.substr(f, i - f);
                    std::vector<Node> a; if (!args(a, t) || !pop(n) || n.k != Node::Opaque) return fail();
                    Node g = joined(a); bool pack = false; for (auto &y : a) pack |= y.k == Node::Pack; const void *d = refOf(n.t); if (!d) return fail(); Sig q(d); pack |= q.variadic;
                    g.t = n.t + t + "Qo" + num;
                    if (pack && !g.many) {
                        std::vector<const void *> k; if (!q.ok || !arguments(q, a, k)) return fail();
                        const void *r = swift_getOpaqueTypeMetadata(255, k.data(), d, x).type; if (!r || (g.t = stand(r)).empty()) return fail();
                        g.open = false;
                    }
                    st.push_back(g); sub.push_back(g); break;
                }
                return fail();
            }
            default: return fail();
            }
        }
        return st.size() == 1 && st[0].k == Node::Type && (index < 0 || !st[0].many) ? st[0].t : "";
    }
    static Node joined(const std::vector<Node> &a) { Node g; for (auto &x : a) { g.open |= x.open; g.many |= x.many; g.len = MAX(g.len, x.len); } return g; }
    static bool protocols(std::vector<Node> &st, Node &r) {
        r = Node(); for (;;) { if (st.empty()) return false; Node n = st.back(); st.pop_back(); r.t = n.t + r.t; if (n.k == Node::Empty) return true; if (n.k == Node::First) { if (st.empty()) return false; r.t = st.back().t + r.t; st.pop_back(); return true; } if (n.k != Node::Type) return false; }
    }
};

// Which declaration a lookup's parameters belong to. The runtime hands over a function that finds them;
// it holds on to an object with the declaration and the same arguments.
static bool contextOf(const void *const *args, const void *const *fn, Context &c) {
    static std::map<const void *, bool> seen; c = { nullptr, nullptr };
    if (!args || !fn) return false;
    struct { uint32_t kind, pad; const void *desc; const void *const *args; } o; vm_size_t n = 0;
    { std::lock_guard<std::mutex> g(lock); auto i = seen.find(fn[0]); if (i != seen.end()) { if (!i->second) return false; memcpy(&o, fn[1], sizeof o); n = sizeof o; } }
    if (!n) {
        bool good = !vm_read_overwrite(mach_task_self(), (vm_address_t)fn[1], sizeof o, (vm_address_t)&o, &n) && n == sizeof o && o.kind <= 2 && o.args == args;
        std::lock_guard<std::mutex> g(lock); seen[fn[0]] = good; if (!good) return false;
    }
    if (o.kind || !o.desc) return false;
    c = { o.desc, args }; return true;
}

extern "C" char *ok_protocol(const char *name) { std::string t = Decoder::spelled(name); return t.empty() ? nullptr : strdup(t.c_str()); }

extern "C" Name ok_packs(const char *p, size_t n, const void *const *args, const void *const *fn) {
    bool pack = false, objc = false;
    for (size_t i = OKNextMark(p, 0, n); i + 1 < n; i = OKNextMark(p, i + 1, n)) {
        uint8_t b = p[i];
        if (b == 12) { pack = objc = true; break; }
        if (b && b < 0x18) { if ((b == 1 || b == 2) && i + 5 < n && p[i + 5] == 'y') { int32_t r; memcpy(&r, p + i + 1, 4); const char *d = p + i + 1 + r; if (b == 2) d = *(const char *const *)d; if (d && isNewer(d)) { pack = true; break; } } i += 4; }
        else if (b == 'Q' && (p[i + 1] == 'P' || p[i + 1] == 'p')) { pack = true; break; }
    }
    Context c; contextOf(args, fn, c); bool own = c.desc && Sig(c.desc).variadic;
    if (!pack && !own) return { p, n };
    static std::map<std::string, Name> done; std::string key((const char *)&p, 8); bool failed = false;
    if (c.desc) { Sig s(c.desc); for (unsigned i = 0; i < s.nk; i++) { const void *a = args[i]; if (i >= s.shapes && s.length(i) >= 0) a = keep(elements(a), (size_t)args[s.length(i)]); key.append((const char *)&a, 8); } }
    { std::lock_guard<std::mutex> g(lock); auto i = done.find(key); if (i != done.end()) return i->second; }
    Decoder d(p, c); std::string t = d.decode(Decoder::read({ p, n }), -1); Name r = { p, n };
    if (t.empty() || !(r = d.write(t)).p) { r = { p, n }; failed = true; }
    if (failed && !objc) {   // names.m has a simpler way for those
        std::string w; for (size_t i = 0; i < n; i++) { uint8_t b = p[i]; Dl_info in;
            if (b && b < 0x18 && i + 5 <= n) { int32_t r; memcpy(&r, p + i + 1, 4); const char *to = p + i + 1 + r; char x[40]; snprintf(x, 40, "{%d:+%lx}", b, dladdr(to, &in) ? (long)(to - (const char *)in.dli_fbase) : 0L); w += x; i += 4; } else w += b; }
        LOG("can't read the type name %{public}s", w.c_str());
    }
    std::lock_guard<std::mutex> g(lock); done[key] = r; return r;
}

// Where the pages with code in them end.
static uintptr_t codeEnd(const void *image) {
    uintptr_t end = 0; for (const char *name : { "__text", "__stubs", "__objc_stubs", "__auth_stubs", "__stub_helper" }) { unsigned long n = 0; uint8_t *p = getsectiondata((const struct mach_header_64 *)image, "__TEXT", name, &n); if (p) end = MAX(end, (uintptr_t)p + n); }
    return (end + vm_page_size - 1) & ~(vm_page_size - 1);
}
static thread_local bool loading;   // none of the image's code runs yet

// Changes part of an app's read-only declarations.
static bool change(const void *at, size_t n, void (^write)(void)) {
    uintptr_t a = (uintptr_t)at & ~(vm_page_size - 1), e = ((uintptr_t)at + n + vm_page_size - 1) & ~(vm_page_size - 1); Dl_info i;
    if (!dladdr(at, &i)) return false;
    if (!loading && a < codeEnd(i.dli_fbase)) { LOG("a variadic type shares a page with code"); return false; }
    static std::mutex one; std::lock_guard<std::mutex> g(one);
    if (vm_protect(mach_task_self(), a, e - a, 0, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY)) { LOG("can't change a variadic type"); return false; }
    write();
    if (vm_protect(mach_task_self(), a, e - a, 0, VM_PROT_READ | VM_PROT_EXECUTE)) vm_protect(mach_task_self(), a, e - a, 0, VM_PROT_READ);
    return true;
}

// iOS 16 takes the first arguments for one type per parameter, while here they are a length and a list.
// It leaves them alone once the declaration says that its parameters have no argument.
static void hide(const Sig &s) {
    bool todo = false; for (unsigned i = 0; i < s.np; i++) todo |= s.params[i] >> 7; if (!todo) return;
    { std::lock_guard<std::mutex> g(hiddenLock); hiddenParams().emplace(s.params, std::vector<uint8_t>(s.params, s.params + s.np)); }
    const Sig *q = &s; change(s.params, s.np, ^{ for (unsigned j = 0; j < q->np; j++) ((uint8_t *)q->params)[j] &= 0x7f; });
}

// The description of the lists sits between a class's parameters and its method tables, and iOS 16 would read it as
// the tables. So the tables go first. No count of extra arguments (h[3]) then says that this has been done.
static void settle(const Sig &s) {
    if ((*s.d & 31) != 16) return;
    uint16_t *h = (uint16_t *)((char *)s.d + 52); if (!h[3]) return;
    uint32_t *at = (uint32_t *)s.reqs + 3 * s.nr; int by = 1 + 2 * s.packs, n = tables(s.d, at + by), first = *s.d >> 31 ? 2 + 2 * at[by + 1] : 0;
    if (n < 0) { LOG("a variadic class has parts that aren't handled"); return; }
    std::vector<uint32_t> list(at, at + by), rest(at + by, at + by + n);
    for (int i = 0; i < n; i++) if (rest[i] && (i < first ? i > 2 && i % 2 : i > first)) rest[i] += 4 * by;   // distances
    const uint32_t *l = list.data(), *r = rest.data();
    change(h, (char *)(at + by + n) - (char *)h, ^{ if (!h[3]) return; memcpy(at, r, 4 * n); memcpy(at + n, l, 4 * by); h[3] = 0; });
}

// While other threads run an image's code its pages can't be changed. So the types on those are seen to as it loads.
static void loaded(const struct mach_header *h, intptr_t) {
    Dl_info in; if (!dladdr(h, &in) || !strstr(in.dli_fname, "/Bundle/Application/")) return;
    unsigned long n = 0; const int32_t *t = (const int32_t *)getsectiondata((const struct mach_header_64 *)h, "__TEXT", "__swift5_types", &n); if (!t) return;
    uintptr_t end = codeEnd(h); loading = true;
    for (size_t i = 0; i < n / 4; i++) { const char *d = (const char *)(t + i) + (t[i] & ~3); if ((t[i] & 3) || (uintptr_t)d >= end || (*(const uint32_t *)d & 31) < 16 || !isVariadic(d)) continue; Sig s(d); settle(s); hide(s); }
    loading = false;
}

// Lists on the caller's stack become lasting ones, and the type's own cache compares every argument by address.
static Response (*orig_generic)(size_t, const void *const *, const void *);
static void *(*cacheOf)(const void *);
static Response generic(size_t request, const void *const *args, const void *desc) {
    if (!isVariadic(desc)) return orig_generic(request, args, desc);
    Sig s(desc); std::vector<const void *> k(args, args + s.nk); k.push_back(nullptr);
    for (unsigned i = 0; i < s.packs; i++) { const uint16_t *h = s.shape.data() + 4 * i; k[h[1]] = keep(elements(k[h[1]]), (size_t)k[h[2]]); }
    settle(s); hide(s);
    if (cacheOf) { uint32_t *layout = (uint32_t *)((char *)cacheOf(desc) + 0x38); if (*layout != s.nk) *layout = s.nk; }
    return orig_generic(request, k.data(), desc);
}

// A name for a variadic type: its declaration's, without the parameters. Classes are registered by name, so theirs has a number too.
static void *(*orig_demangling)(const void *, void *);
static void *demangling(const uintptr_t *type, void *dem) {
    bool isClass = type && type[0] > 0x7ff && (type[4] & 3); const void *desc = !type ? nullptr : isClass ? (const void *)type[8] : type[0] == 0x200 || type[0] == 0x201 ? (const void *)type[1] : nullptr;
    if (desc && isVariadic(desc)) {
        static std::map<const void *, uintptr_t *> made; uintptr_t *m;
        { std::lock_guard<std::mutex> g(lock); auto &r = made[isClass ? (const void *)type : desc];
          if (!r) {
            const char *d = (const char *)desc; const void *up = relMaybe<void>(d + 4); const char *name = rel<char>(d + 8);
            std::string full = isClass ? std::string(name) + "_" + std::to_string(made.size()) : "";
            int32_t *c = (int32_t *)ok_room(d, 64 + full.size()); if (!c) return orig_demangling(type, dem);
            memset(c, 0, 64); if (isClass) name = strcpy((char *)c + 60, full.c_str());
            c[0] = *(const int32_t *)d & 0x5f; c[1] = up ? (int32_t)((const char *)up - (const char *)(c + 1)) : 0; c[2] = (int32_t)(name - (const char *)(c + 2));
            r = (uintptr_t *)calloc(16, 8); r[0] = type[0]; if (isClass) { r[1] = type[1]; r[4] = type[4]; r[8] = (uintptr_t)c; } else r[1] = (uintptr_t)c;
          } m = r; }
        return orig_demangling(m, dem);
    }
    return orig_demangling(type, dem);
}

__attribute__((constructor(102))) static void init(void) {
    _dyld_register_func_for_add_image(loaded);

    const uint32_t *f = (const uint32_t *)dlsym(RTLD_DEFAULT, "swift_getGenericMetadata"); if (!f) return;
    auto branch = [](const uint32_t *p) { return p + ((int32_t)(*p << 6) >> 6); };
    if (*f >> 26 == 5) f = branch(f);
    for (int i = 0; i < 24; i++) if (f[i] >> 26 == 0x25) { *(const void **)&cacheOf = branch(f + i); break; }
    ok_hook((void *)f, (void *)generic, (void **)&orig_generic);
    if (void *g = dlsym(RTLD_DEFAULT, "_swift_buildDemanglingForMetadata")) ok_hook(g, (void *)demangling, (void **)&orig_demangling);
}

#pragma mark - C++ exceptions made without throwing

// __cxa_exception is the 128 bytes before the object.
extern "C" void __cxa_increment_exception_refcount(void *) noexcept; extern "C" void __cxa_decrement_exception_refcount(void *) noexcept;
extern "C" __attribute__((visibility("default"))) void *ok_init_exception(void *o, void *type, void (*dtor)(void *)) __asm__("___cxa_init_primary_exception");
extern "C" void *ok_init_exception(void *o, void *type, void (*dtor)(void *)) {
    char *h = (char *)o - 128; *(size_t *)(h + 8) = 0; *(void **)(h + 16) = type; *(void **)(h + 24) = (void *)dtor; *(void **)(h + 40) = (void *)std::get_terminate();
    *(uint64_t *)(h + 96) = 0x434C4E47432B2B00;   // "CLNGC++"
    *(void **)(h + 104) = (void *)+[](int why, void *u) { __cxa_decrement_exception_refcount((char *)u + 32); };
    return h;
}
struct OKException { void *p; ~OKException() {} };   // returned the way exception_ptr is
__attribute__((visibility("default"))) OKException ok_from_native(void *o) __asm__("__ZNSt13exception_ptr31__from_native_exception_pointerEPv");
OKException ok_from_native(void *o) { __cxa_increment_exception_refcount(o); return OKException{o}; }
