// Shader libraries built for a newer iOS. Metal turns down functions marked with a newer language
// version than its own even if they use nothing new, so mark them with the newest iOS 16 takes.
// Their code is LLVM bitcode, and iOS 16's LLVM also stops at a few newer things in it, so:
//   attributes it doesn't know  go (they only help optimising)
//   poison constants            become undefined ones
//   negate                      becomes -0.0 - x, which is what the shader compiler writes for iOS 16
//   freeze                      becomes a cast to the same type
//   flags on phi and select     go
//   constant samplers           are one word again, not two
//   LLVM's minimum and maximum  become Metal's
// Code with anything else unknown is left as it was, and Metal says no to it like before.
#import <Metal/Metal.h>
#include <CommonCrypto/CommonDigest.h>
#include <map>
#include <objc/message.h>
#include <objc/runtime.h>
#include <string>
#include <vector>

typedef std::vector<uint8_t> Bytes;
static const uint16_t kVersion[4] = { 2, 5, 3, 0 };   // AIR, then the Metal language

// ---- a stream of bits: blocks of records, which may use abbreviations
struct Op { uint8_t kind; uint64_t value; };   // 0 literal, 1 fixed, 2 vbr, 3 array, 4 char6, 5 blob
typedef std::vector<Op> Abbrev;
struct Item {
    enum { End, Block, Record } kind; uint32_t code; int width; size_t start, at, end;   // in bits; a block's contents from `at`
    std::vector<uint64_t> op; std::vector<size_t> where;   // `where`: each operand's place, and the end
    size_t blob = 0, blobSize = 0; bool plain;   // written without an abbreviation: all in groups of 6 bits
};
enum { BlockInfo = 0, Module = 8, AttributeGroups = 10, Constants = 11, Function = 12, Symbols = 14, Types = 17, Uses = 18, Strings = 23 };

struct Reader {
    uint8_t *b; size_t at, end; bool bad = false;
    uint64_t bits(size_t n) { uint64_t v = 0; if (n > 64 || at + n > end) { bad = true; return 0; } for (size_t i = 0; i < n; ) { size_t in = at & 7, k = MIN(8 - in, n - i); v |= (uint64_t)(b[at >> 3] >> in & ((1u << k) - 1)) << i; i += k; at += k; } return v; }
    uint64_t vbr(int n) { uint64_t v = 0; if (n < 2) { bad = true; return 0; } for (int s = 0; s < 64 && !bad; s += n - 1) { uint64_t c = bits(n); v |= (c & ((1ull << (n - 1)) - 1)) << s; if (!(c >> (n - 1))) break; } return v; }
    void align() { at = (at + 31) & ~(size_t)31; }
    // over a number that takes the same room, whatever its size
    void put(size_t from, size_t to, uint64_t v) { for (; from < to; from += 6, v >>= 5) set(from, 6, (v & 31) | (from + 6 < to ? 32 : 0)); }
    void set(size_t from, int n, uint64_t v) { for (int i = 0; i < n; i++) { uint8_t m = 1 << ((from + i) & 7), &p = b[(from + i) >> 3]; p = v >> i & 1 ? p | m : p & ~m; } }
};
typedef std::map<uint32_t, std::vector<Abbrev>> Shared;

// The records and blocks directly in a block
struct Scope {
    Reader &r; int id, width; std::vector<Abbrev> own; Shared &shared; int64_t about = -1;
    Scope(Reader &r, int id, int width, Shared &shared) : r(r), id(id), width(width), own(shared[id]), shared(shared) {}
    uint64_t scalar(const Op &o) { return o.kind == 1 ? (o.value ? r.bits(o.value) : 0) : o.kind == 2 ? (o.value ? r.vbr((int)o.value) : 0) : o.kind == 4 ? (uint8_t)"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._"[r.bits(6)] : o.value; }
    bool next(Item &i) {
        for (;;) {
            if (r.bad || r.at + width > r.end) return false;
            i = Item(); i.start = r.at; uint64_t k = r.bits(width);
            if (k == 0) { r.align(); i.kind = Item::End; return true; }
            if (k == 1) {
                i.kind = Item::Block; i.code = (uint32_t)r.vbr(8); i.width = (int)r.vbr(4); r.align(); uint64_t words = r.bits(32); i.at = r.at; i.end = i.at + words * 32;
                if (r.bad || words > r.end / 32 || i.end > r.end || i.width < 2 || i.width > 32) { r.bad = true; return false; }
                r.at = i.end; return true;
            }
            if (k == 2) {
                Abbrev a; uint64_t n = r.vbr(5);
                for (uint64_t j = 0; j < n && !r.bad; j++) { Op o = { 0, 0 }; if (r.bits(1)) o.value = r.vbr(8); else { o.kind = r.bits(3); if (o.kind == 1 || o.kind == 2) o.value = r.vbr(5); } a.push_back(o); }
                if (id != BlockInfo) own.push_back(a); else if (about >= 0) shared[(uint32_t)about].push_back(a);
                continue;
            }
            i.kind = Item::Record; i.plain = k == 3; std::vector<uint64_t> v;
            if (i.plain) {
                i.at = r.at; i.code = (uint32_t)r.vbr(6); i.end = r.at; uint64_t n = r.vbr(6); if (n > r.end / 6) { r.bad = true; return false; }
                for (uint64_t j = 0; j < n && !r.bad; j++) { i.where.push_back(r.at); i.op.push_back(r.vbr(6)); }
            } else {
                if (k - 4 >= own.size()) { r.bad = true; return false; }
                const Abbrev &a = own[k - 4]; bool first = true;
                auto add = [&](size_t w, uint64_t x) { if (first) i.code = (uint32_t)x; else { i.where.push_back(w); i.op.push_back(x); } first = false; };
                for (size_t j = 0; j < a.size() && !r.bad; j++) {
                    if (a[j].kind == 3) { uint64_t n = r.vbr(6); if (j + 1 >= a.size() || n > r.end) { r.bad = true; break; } for (; n && !r.bad; n--) { size_t w = r.at; uint64_t x = scalar(a[j + 1]); add(w, x); } break; }
                    if (a[j].kind == 5) { uint64_t n = r.vbr(6); r.align(); if (n > r.end / 8) { r.bad = true; break; } i.blob = r.at / 8; i.blobSize = n; r.at += n * 8; r.align(); break; }
                    size_t w = r.at; uint64_t x = scalar(a[j]); add(w, x);
                }
            }
            i.where.push_back(r.at);
            if (id == BlockInfo && i.code == 1 && i.op.size()) { about = (int64_t)i.op[0]; continue; }
            return !r.bad;
        }
    }
};

struct Writer {
    std::vector<uint32_t> w; uint64_t cur = 0; int n = 0;
    void bits(uint64_t v, int c) { for (; c > 0; ) { int k = MIN(32 - n, c); cur |= (v & ((1ull << k) - 1)) << n; v >>= k; c -= k; if ((n += k) == 32) { w.push_back((uint32_t)cur); cur = 0; n = 0; } } }
    void vbr(uint64_t v, int c) { uint64_t top = 1ull << (c - 1); for (; v >= top; v >>= c - 1) bits((v & (top - 1)) | top, c); bits(v, c); }
    void align() { if (n) bits(0, 32 - n); }
    void record(int width, uint32_t code, const std::vector<uint64_t> &op) { bits(3, width); vbr(code, 6); vbr(op.size(), 6); for (uint64_t o : op) vbr(o, 6); }
    size_t enter(int width, int id, int inner) { bits(1, width); vbr(id, 8); vbr(inner, 4); align(); w.push_back(0); return w.size(); }
    void leave(size_t from, int width) { bits(0, width); align(); w[from - 1] = (uint32_t)(w.size() - from); }
    void copy(int width, const Item &i, const uint8_t *b) { size_t f = enter(width, i.code, i.width), c = (i.end - i.at) / 32; w.resize(f + c); memcpy(&w[f], b + i.at / 8, c * 4); w[f - 1] = (uint32_t)c; }
};

// ---- the code of one shader
struct Type { uint32_t code; std::vector<uint64_t> op; };
struct Code {
    Reader r; Shared shared; std::vector<Type> types; std::vector<int> values; std::vector<int> bodies; int version = 0, word = -1, pair = -1;   // values: each one's type, -1 when it doesn't matter; word, pair: the types of the two kinds of sampler

    const Type *type(int64_t t, uint32_t code) { return t >= 0 && t < (int64_t)types.size() && types[t].code == code ? &types[t] : nullptr; }
    int elementOf(int t) { const Type *v = type(t, 12); return v && v->op.size() > 1 ? (int)v->op[1] : -1; }
    int vectorOf(uint64_t n, int e) { for (size_t i = 0; i < types.size(); i++) if (types[i].code == 12 && types[i].op.size() > 1 && types[i].op[0] == n && (int)types[i].op[1] == e) return (int)i; return -1; }

    void constants(const Item &b, std::vector<int> &to) {
        size_t back = r.at; r.at = b.at; Scope s(r, Constants, b.width, shared); Item i; int t = -1;
        while (s.next(i) && i.kind != Item::End) if (i.kind == Item::Record) { if (i.code == 1) t = i.op.size() ? (int)i.op[0] : -1; else { if (i.code == 26 && i.plain) r.put(i.at, i.end, 3); to.push_back(t); } }
        r.at = back;
    }
    void attributes(const Item &b) {
        size_t back = r.at; r.at = b.at; Scope s(r, AttributeGroups, b.width, shared); Item i;
        while (s.next(i) && i.kind != Item::End) if (i.kind == Item::Record && i.code == 3 && i.plain) for (size_t j = 2, n = i.op.size(); j < n; ) {
            uint64_t k = i.op[j++];
            if (k > 1) { for (int parts = k == 4 ? 2 : 1; parts; parts--) { while (j < n && i.op[j]) j++; j++; } continue; }   // a named one, maybe with a value
            if (j < n && i.op[j] > 59) { if (k == 0 && i.op[1] == 0xffffffff) r.put(i.where[j], i.where[j + 1], 18); else { r.put(i.at, i.end, 31); break; } }   // "nounwind" on a function; else drop the group
            j += 1 + k;
        }
        r.at = back;
    }
    void triple(const Item &i) {   // air64_v27-apple-ios18.2.0
        const std::vector<uint64_t> &v = i.op; auto digit = [&](size_t j, int d) { r.put(i.where[j], i.where[j + 1], '0' + d); };
        for (size_t j = 0; i.plain && j + 6 < v.size(); j++) {
            if (v[j] == '_' && v[j + 1] == 'v') { digit(j + 2, kVersion[0]); digit(j + 3, kVersion[1]); }
            if (v[j] == 'i' && v[j + 1] == 'o' && v[j + 2] == 's' && v[j + 5] == '.') { digit(j + 3, 1); digit(j + 4, 6); digit(j + 6, 0); }
        }
    }

    // One function, written again. Its new constants go last among its constants, so whatever refers
    // from an instruction to something before the instructions is that much further away.
    bool function(const Item &b, int kind, Writer &out, int width, size_t &place) {
        size_t back = r.at; std::vector<int> negated; bool ok = true;
        for (int pass = 0; pass < 2 && ok; pass++) {
            std::vector<int> v = values; const Type *f = type(kind, 21); if (!f || f->op.size() < 2) return false;
            for (size_t j = 2; j < f->op.size(); j++) v.push_back((int)f->op[j]);
            r.at = b.at; Scope s(r, Function, b.width, shared); Item i; size_t base = 0, added = negated.size(), from = pass ? out.enter(width, Function, b.width) : 0; bool wrote = !added; if (pass) place = from;
            auto extra = [&] { for (int t : negated) {
                out.record(4, 1, { (uint64_t)t });
                const Type *a = type(t, 12); int e = a ? (int)a->op[1] : t; uint64_t zero = type(e, 10) ? 0x8000 : 0x80000000;
                if (a) out.record(4, 22, std::vector<uint64_t>(a->op[0], zero)); else out.record(4, 6, { zero }); } wrote = true; };
            bool done = false;
            while (ok && s.next(i)) {
                if (i.kind == Item::End) { done = true; break; }
                if (i.kind == Item::Block) {
                    if (i.code == Constants) {
                        if (base) return false;
                        constants(i, v); if (r.bad) return false;
                        if (pass && !wrote) {   // its records as they are, then the new ones
                            size_t c = out.enter(b.width, Constants, 4), keep = r.at; r.at = i.at; Scope k(r, Constants, i.width, shared); Item q;
                            while (k.next(q) && q.kind == Item::Record) out.record(4, q.code, q.op);
                            r.at = keep; extra(); out.leave(c, 4);
                        } else if (pass) out.copy(b.width, i, r.b);
                    } else if (pass && i.code != Symbols && i.code != Uses) out.copy(b.width, i, r.b);
                    continue;
                }
                if (i.code == 1) { if (pass) out.record(b.width, 1, i.op); continue; }   // the number of blocks
                if (!base) { if (pass && !wrote) { size_t c = out.enter(b.width, Constants, 4); extra(); out.leave(c, 4); } base = v.size(); }
                size_t now = v.size(), p = 0, n = i.op.size(); std::vector<uint64_t> o = i.op; uint32_t code = i.code; int result = -2;   // -2: no value
                auto far = [&](uint64_t rel) -> uint64_t { uint32_t id = (uint32_t)(now - rel); return id < base ? rel + added : rel; };
                auto typed = [&]() -> int {   // an operand; one from further on comes with its type
                    if (p >= n) { ok = false; return -1; }
                    uint32_t id = (uint32_t)(now - o[p]); o[p] = far(o[p]); p++;
                    if (id < now) return v[id];
                    if (p >= n) { ok = false; return -1; }
                    return (int)o[p++]; };
                auto plain = [&] { if (p >= n) ok = false; else { o[p] = far(o[p]); p++; } };
                switch (code) {
                    case 2: result = typed(); plain(); break;                                   // arithmetic
                    case 3: typed(); if (p < n) result = (int)o[p]; else ok = false; break;      // cast
                    case 6: result = elementOf(typed()); typed(); break;                         // take an element
                    case 7: result = typed(); plain(); typed(); break;                           // set an element
                    case 8: { int a = typed(); plain(); const Type *m = type(typed(), 12); result = m && m->op.size() ? vectorOf(m->op[0], elementOf(a)) : -1; break; }   // shuffle
                    case 9: case 28: typed(); plain(); result = -1; break;                       // compare
                    case 10: if (n) typed(); break;                                              // return
                    case 11: if (n == 3) { p = 2; plain(); } break;                              // branch
                    case 12: p = 1; plain(); break;                                              // switch; its cases aren't relative
                    case 15: case 33: case 35: break;                                            // unreachable, debug places
                    case 16: {                                                                   // phi
                        if (n < 1) { ok = false; break; } result = (int)o[0]; if (!(n & 1)) o.pop_back();
                        for (size_t j = 1; j + 1 < o.size(); j += 2) { int64_t d = o[j] & 1 ? -(int64_t)(o[j] >> 1) : (int64_t)(o[j] >> 1); if (d > 0 && (size_t)d <= now && now - d < base) o[j] = (uint64_t)(d + added) << 1; }
                        break; }
                    case 19: result = -1; break;                                                 // alloca; its size isn't relative
                    case 20: typed(); if (p < n) result = (int)o[p]; else ok = false; break;     // load
                    case 26: { int a = typed(); for (; p < n && a >= 0; p++) { const Type *t = &types[a]; a = t->code == 11 || t->code == 12 ? (int)t->op[1] : (t->code == 18 || t->code == 20) && o[p] + 1 < t->op.size() ? (int)t->op[o[p] + 1] : -1; } result = a; break; }   // take a field
                    case 27: result = typed(); typed(); break;                                   // set a field
                    case 29: result = typed(); plain(); typed(); o.resize(p); break;             // select
                    case 34: {                                                                   // call
                        if (n < 4) { ok = false; break; } p = o[1] >> 17 & 1 ? 3 : 2; if (!(o[1] >> 15 & 1) || p >= n) { ok = false; break; }
                        const Type *g = type((int64_t)o[p++], 21); if (!g || g->op.size() < 2 || g->op[0]) { ok = false; break; }
                        typed(); for (size_t j = 2; j < g->op.size(); j++) plain();
                        result = type(g->op[1], 2) ? -2 : (int)g->op[1]; break; }
                    case 43: p = 2; while (p < n && ok) typed(); result = -1; break;             // address of a field
                    case 44: typed(); typed(); break;                                            // store
                    case 36: break;                                                              // fence
                    case 41: typed(); if (p < n) result = (int)o[p]; else ok = false; break;     // atomic load
                    case 45: typed(); typed(); break;                                            // atomic store
                    case 58: result = typed(); if (result < 0) { ok = false; break; } o.resize(p); o.push_back(result); o.push_back(11); code = 3; break;   // freeze
                    case 56: {                                                                   // negate
                        result = typed(); int e = elementOf(result); if (e < 0) e = result; if (p >= n || o[p] != 0 || !(type(e, 3) || type(e, 10))) { ok = false; break; }
                        size_t k = 0; while (k < negated.size() && negated[k] != result) k++;
                        if (k == negated.size()) { if (pass) { ok = false; break; } negated.push_back(result); }
                        std::vector<uint64_t> m = { now - base + negated.size() - k, o[0], 1 }; m.insert(m.end(), o.begin() + p + 1, o.end()); o = m; code = 2; break; }
                    default: ok = false;
                }
                if (pass && ok) out.record(b.width, code, o);
                if (result != -2) v.push_back(result);
            }
            ok = ok && done && !r.bad; if (pass) out.leave(from, b.width);
        }
        r.at = back; return ok;
    }

    // 64-bit words, and pairs of them behind pointers to constants, as samplers are. Makes those
    // pointers point to a word.
    bool samplers(const Item &b) {
        size_t back = r.at; r.at = b.at; Scope s(r, Types, b.width, shared); Item i; int t = 0, w = -1, p = -1;
        while (s.next(i) && i.kind != Item::End) if (i.kind == Item::Record && i.code != 1 && i.code != 19) {
            if (i.code == 7 && i.op[0] == 64) w = t;
            if (i.code == 11 && i.op.size() > 1 && i.op[0] == 2 && (int)i.op[1] == w && w >= 0) p = t;
            if (i.code == 8 && i.op.size() > 1 && p >= 0 && (int)i.op[0] == p && i.op[1] == 2) { if (!i.plain) { r.at = back; return false; } r.put(i.where[0], i.where[1], w); }
            t++; }
        r.at = back; word = w; pair = p; return w >= 0 && p >= 0;
    }

    // LLVM's own smaller and larger of two whole numbers give nonsense on the iPhone 8's GPU, as a
    // count of loops for one. Metal's functions for it take the same and have names as long.
    static void minmax(char *names, size_t n) {
        static const char *const same[][2] = { { "llvm.umin.", "air.min.u." }, { "llvm.umax.", "air.max.u." }, { "llvm.smin.", "air.min.s." }, { "llvm.smax.", "air.max.s." } };
        for (auto &k : same) if (!memmem(names, n, k[1], 10)) for (char *at = names, *end = names + n; (at = (char *)memmem(at, end - at, k[0], 10)); at += 10) memcpy(at, k[1], 10);
    }

    // The whole thing: { 'BC' 0xC0DE, blocks }. False when there's something in it we don't know.
    bool rewrite(Bytes &in, Bytes &result) {
        if (in.size() < 8 || memcmp(in.data(), "BC\xc0\xde", 4)) return false;
        r = { in.data(), 32, in.size() * 8 }; Item m; std::string names;
        { Scope top(r, -1, 2, shared); while (r.at + 64 <= r.end && top.next(m)) if (m.kind == Item::Block && m.code == Strings) {
            size_t next = r.at; r.at = m.at; Scope s(r, Strings, m.width, shared); Item i; while (s.next(i) && i.kind != Item::End) if (i.blobSize) { minmax((char *)in.data() + i.blob, i.blobSize); names.assign((char *)in.data() + i.blob, i.blobSize); } r.at = next; } }
        const char *sampler = "__air_sampler_state"; bool any = names.find(sampler) != std::string::npos;
        r = { in.data(), 32, in.size() * 8 }; Writer out; out.w.push_back(*(uint32_t *)in.data()); Scope top(r, -1, 2, shared);
        while (r.at + 64 <= r.end && top.next(m)) {
            if (m.kind != Item::Block) return false;
            if (m.code != Module) { out.copy(2, m, r.b); continue; }
            size_t from = out.enter(2, Module, m.width), next = r.at; r.at = m.at; Scope s(r, Module, m.width, shared); Item i; size_t body = 0; bool done = false;
            size_t offsetAt = 0; std::vector<std::pair<size_t, size_t>> moved; std::vector<uint64_t> states;   // old and new places of functions, in words; the values of samplers
            while (s.next(i)) {
                if (i.kind == Item::End) { done = true; break; }
                if (i.kind == Item::Record) {
                    size_t t = version >= 2 ? 2 : 0;
                    if (i.code == 1 && i.op.size()) version = (int)i.op[0];
                    if (i.code == 2) { triple(i); size_t keep = r.at; for (size_t j = 0; i.plain && j < i.op.size(); j++) { r.at = i.where[j]; i.op[j] = r.vbr(6); } r.at = keep; }
                    if (i.code == 7) {
                        if (i.op.size() < t + 3) return false; values.push_back(-1);
                        if (any && t && pair >= 0 && (int)i.op[2] == pair && i.op[3] >> 2 == 2) { if (i.op[0] >= names.size() || names.compare(i.op[0], strlen(sampler), sampler) || !i.op[4]) return false; i.op[2] = word; states.push_back(i.op[4] - 1); }
                    }
                    if (i.code == 14 || i.code == 9) values.push_back(-1);
                    if (i.code == 8) { if (i.op.size() < t + 3) return false; values.push_back(-1); if (!i.op[t + 2]) bodies.push_back((int)i.op[t]); }
                    if (i.code == 13) {   // where the symbols are, known later: { 13, 32 bits }
                        if (offsetAt) return false;
                        out.bits(2, m.width); out.vbr(2, 5); out.bits(1, 1); out.vbr(13, 8); out.bits(0, 1); out.bits(1, 3); out.vbr(32, 5); out.bits(4, m.width); offsetAt = out.w.size() * 32 + out.n; out.bits(0, 32);
                    } else out.record(m.width, i.code, i.op);
                    continue;
                }
                size_t keep = r.at;
                if (i.code == BlockInfo) { r.at = i.at; Scope q(r, BlockInfo, i.width, shared); Item x; while (q.next(x) && x.kind != Item::End); r.at = keep; }
                else if (i.code == Types) {
                    if (any && !samplers(i)) any = false;   // the kind iOS 16 knows
                    r.at = i.at; Scope q(r, Types, i.width, shared); Item x; while (q.next(x) && x.kind != Item::End) if (x.kind == Item::Record && x.code != 1 && x.code != 19) types.push_back({ x.code, x.op }); r.at = keep;
                } else if (i.code == AttributeGroups) attributes(i);
                else if (i.code == Constants) {
                    size_t first = values.size(); constants(i, values);
                    if (states.size()) {
                        size_t f = out.enter(m.width, Constants, 4), id = first; r.at = i.at; Scope q(r, Constants, i.width, shared); Item x; int now = -1, wrote = -1;
                        while (q.next(x) && x.kind == Item::Record) {
                            if (x.code == 1) { now = x.op.size() ? (int)x.op[0] : -1; continue; }
                            bool state = false; for (uint64_t v : states) state |= v == id; int as = state ? word : now;
                            if (as != wrote) out.record(4, 1, { (uint64_t)as }); wrote = as;
                            if (state) { if (x.code != 22 || x.op.size() != 2) return false; int64_t v = (int64_t)(x.op[0] | 1ull << 63); uint64_t up = -(uint64_t)v; if (up >> 63) return false; out.record(4, 4, { up << 1 | 1 }); }   // signed: the sign is the lowest bit
                            else out.record(4, x.code, x.op);
                            id++; }
                        out.leave(f, 4); r.at = keep; if (r.bad) return false; continue; }
                } else if (i.code == Function) {
                    if (body >= bodies.size()) return false;
                    size_t place = 0; int kind = bodies[body++];
                    if (!function(i, kind, out, m.width, place)) return false;
                    moved.push_back({ i.at / 32 - 2, place - 2 }); continue;   // counted from the block's own first word
                } else if (i.code == Symbols) {   // tells where the functions are
                    out.align(); size_t f = out.enter(m.width, Symbols, 4); r.at = i.at; Scope x(r, Symbols, i.width, shared); Item e;
                    while (x.next(e) && e.kind == Item::Record) { if (e.code == 3 && e.op.size() > 1) for (auto &g : moved) if (e.op[1] == g.first) { e.op[1] = g.second; break; } out.record(4, e.code, e.op); }
                    out.leave(f, 4); r.at = keep;
                    if (offsetAt) { uint32_t place = (uint32_t)f - 2; size_t w = offsetAt / 32; int n = offsetAt % 32; uint64_t both = out.w[w] | (uint64_t)out.w[w + 1] << 32; both = (both & ~(0xffffffffull << n)) | (uint64_t)place << n; out.w[w] = (uint32_t)both; out.w[w + 1] = both >> 32; }
                    continue;
                }
                if (r.bad) return false;
                out.copy(m.width, i, r.b);
            }
            if (!done) return false;
            out.leave(from, m.width); r.at = next;
        }
        if (r.bad || out.n) return false;
        result.assign((uint8_t *)out.w.data(), (uint8_t *)(out.w.data() + out.w.size())); return true;
    }
};

// ---- the library around it; nil when there's nothing to change
template <class T> static T get(const uint8_t *b) { T v; memcpy(&v, b, sizeof v); return v; }
static dispatch_data_t relabel(NSData *in) {
    const uint8_t *b = (const uint8_t *)in.bytes; size_t n = in.length;
    if (n < 88 || memcmp(b, "MTLB", 4)) return nil;
    uint64_t list = get<uint64_t>(b + 24), code = get<uint64_t>(b + 72); size_t codeSize = get<uint64_t>(b + 80); if (code > n || codeSize > n - code || code < 4 || list > code - 4) return nil;
    bool newer = false;   // most need nothing, and rebuilding a large one takes a quarter of a second
    for (size_t q = list; q + 14 <= code && !newer; q++)
        if (b[q] == 'V' && !memcmp(b + q, "VERS\x08\0", 6)) { uint16_t v[2] = { get<uint16_t>(b + q + 10), get<uint16_t>(b + q + 12) }; newer = v[0] > kVersion[2] || (v[0] == kVersion[2] && v[1] > kVersion[3]); }
    if (!newer) return nil;
    Bytes head(b, b + code), body; std::map<uint64_t, std::pair<uint64_t, uint64_t>> done; bool changed = false;   // done: old place, new place and length
    size_t o = list + 4;
    for (uint32_t i = 0, count = get<uint32_t>(b + list); i < count; i++) {   // each function: its size, then tags with a name and a length
        if (o + 4 > code) return nil; uint32_t size = get<uint32_t>(b + o); if (size < 4 || size > code - o) return nil;
        size_t version = 0, place = 0, length = 0, hash = 0;
        for (size_t q = o + 4, end = o + size; q + 6 <= end && memcmp(b + q, "ENDT", 4); ) {
            uint16_t len = get<uint16_t>(b + q + 4); if (q + 6 + len > end) return nil;
            if (!memcmp(b + q, "VERS", 4) && len == 8) version = q + 6;
            if (!memcmp(b + q, "OFFT", 4) && len == 24) place = q + 22;
            if (!memcmp(b + q, "MDSZ", 4) && len == 8) length = q + 6;
            if (!memcmp(b + q, "HASH", 4) && len == CC_SHA256_DIGEST_LENGTH) hash = q + 6;
            q += 6 + len;
        }
        o += size; if (!version || !place || !length) return nil;
        uint64_t at = get<uint64_t>(b + place), l = get<uint64_t>(b + length); if (at > codeSize || l > codeSize - at) return nil;
        const uint8_t *f = b + code + at; Bytes now(f, f + l); uint16_t v[2] = { get<uint16_t>(b + version + 4), get<uint16_t>(b + version + 6) };
        if (v[0] > kVersion[2] || (v[0] == kVersion[2] && v[1] > kVersion[3])) {
            size_t start = 0, len = l; if (l >= 20 && get<uint32_t>(f) == 0x0b17c0de) { start = get<uint32_t>(f + 8); len = get<uint32_t>(f + 12); }
            Bytes from, to; if (start <= l && len <= l - start) from.assign(f + start, f + start + len);
            Code c; if (c.rewrite(from, to)) {
                now.assign(f, f + start); now.insert(now.end(), to.begin(), to.end()); if (start) { uint32_t s = (uint32_t)to.size(); memcpy(&now[12], &s, 4); }
                memcpy(&head[version], kVersion, 8); changed = true;
            }
        }
        if (!done.count(at)) { done[at] = { body.size(), now.size() }; body.insert(body.end(), now.begin(), now.end()); }
        memcpy(&head[place], &done[at].first, 8); memcpy(&head[length], &done[at].second, 8);
        if (hash) CC_SHA256(now.data(), (CC_LONG)now.size(), &head[hash]);   // checked before it's compiled
    }
    if (!changed) return nil;
    uint64_t size = body.size(), rest = code + codeSize, all = n - codeSize + size;
    for (size_t q = o; q + 6 <= code && memcmp(b + q, "ENDT", 4); ) {   // where the sections after the code are
        uint16_t len = get<uint16_t>(b + q + 4); if (q + 6 + len > code) break;
        if (len == 16 && get<uint64_t>(b + q + 6) >= rest && get<uint64_t>(b + q + 6) <= n) { uint64_t at = get<uint64_t>(b + q + 6) - codeSize + size; memcpy(&head[q + 6], &at, 8); }
        q += 6 + len;
    }
    memcpy(&head[80], &size, 8); memcpy(&head[16], &all, 8); head.insert(head.end(), body.begin(), body.end()); head.insert(head.end(), b + rest, b + n);
    return dispatch_data_create(head.data(), head.size(), NULL, DISPATCH_DATA_DESTRUCTOR_DEFAULT);
}

typedef void *(*Load)(id, SEL, id, NSError **);
static void hook(Class c, SEL s, NSData *(^read)(id)) {
    unsigned n = 0; Method *l = class_copyMethodList(c, &n), m = NULL;
    for (unsigned i = 0; i < n; i++) if (method_getName(l[i]) == s) m = l[i];
    free(l); if (!m || method_getNumberOfArguments(m) != 4) return;
    Load o = (Load)method_getImplementation(m); SEL data = @selector(newLibraryWithData:error:);
    method_setImplementation(m, imp_implementationWithBlock(^void *(id me, id from, NSError **e) {
        NSData *d = from ? read(from) : nil; dispatch_data_t r = d ? relabel(d) : nil;
        if (!r) return o(me, s, from, e);
        return s == data ? o(me, s, (id)r, e) : ((Load)objc_msgSend)(me, data, (id)r, e);
    }));
}
static NSData *fromFile(NSString *p) { return p ? [NSData dataWithContentsOfFile:p options:NSDataReadingMappedIfSafe error:nil] : nil; }
static NSData *fromBundle(NSBundle *b) { return fromFile([b pathForResource:@"default" ofType:@"metallib"]); }

static void hookDevice(Class c) {   // the GPU's class, from its driver, down to _MTLDevice
    for (; c && c != NSObject.class; c = class_getSuperclass(c)) {
        hook(c, @selector(newLibraryWithData:error:), ^(id d) { return (NSData *)d; });
        hook(c, @selector(newLibraryWithURL:error:), ^(id u) { return fromFile([(NSURL *)u path]); });
        hook(c, NSSelectorFromString(@"newLibraryWithFile:error:"), ^(id p) { return fromFile(p); });
        hook(c, @selector(newDefaultLibraryWithBundle:error:), ^(id b) { return fromBundle(b); });
        SEL s = @selector(newDefaultLibrary); unsigned n = 0; Method *l = class_copyMethodList(c, &n);
        for (unsigned i = 0; i < n; i++) if (method_getName(l[i]) == s) {
            void *(*o)(id, SEL) = (void *(*)(id, SEL))method_getImplementation(l[i]);
            method_setImplementation(l[i], imp_implementationWithBlock(^void *(id me) {
                NSData *d = fromBundle(NSBundle.mainBundle); dispatch_data_t r = d ? relabel(d) : nil;
                return r ? ((Load)objc_msgSend)(me, @selector(newLibraryWithData:error:), (id)r, NULL) : o(me, s); }));
        }
        free(l);
    }
}

__attribute__((constructor)) static void init(void) {
    Class c = NSClassFromString(@"_MTLDevice"); if (!c) return;
    // the driver is loaded when the app first asks for the GPU
    SEL s = @selector(allocWithZone:); Class meta = object_getClass(c); void *(*o)(Class, SEL, void *) = (void *(*)(Class, SEL, void *))method_getImplementation(class_getInstanceMethod(meta, s));
    class_replaceMethod(meta, s, imp_implementationWithBlock(^void *(Class me, void *z) {
        static dispatch_once_t once; dispatch_once(&once, ^{ hookDevice(me); }); return o(me, s, z); }), "@@:^v");
}
