#include "Gamepad/pad_hid.h"

#include <string.h>

/* HID 1.11, sections 6.2.2 and 8. Usage keys carry the page in bits 31:16.
 * No allocation, descriptor pointers or mutable globals survive enumeration. */
enum {
    AXIS = 64, HAT = 72, DIRECTION = 73, ARRAY = 77, IGNORE = 255,
    USAGES = 65, PUSH_DEPTH = 4, COLLECTION_DEPTH = 16
};

typedef struct {
    uint32_t page, size, count, id;
    int32_t minimum;
    uint32_t maximum;
} Globals;

typedef struct {
    uint32_t usages[USAGES], range_min;
    unsigned count;
    int pending;
} Locals;

static int32_t sign_extend(uint32_t value, unsigned bits) {
    uint32_t sign = UINT32_C(1) << (bits - 1);
    return (value & sign) ? -1 - (int32_t)((sign - 1) & ~value) : (int32_t)value;
}

static int64_t upper(int32_t minimum, uint32_t maximum) {
    if (minimum < 0) return sign_extend(maximum, 32);
    return maximum;
}

static int local_item(Locals *l, uint8_t tag, uint32_t key) {
    if (tag == 0x00) {
        if (l->pending) return -1;
        if (l->count < USAGES) l->usages[l->count++] = key;
    } else if (tag == 0x10) {
        if (l->pending) return -1;
        l->pending = 1;
        l->range_min = key;
    } else if (tag == 0x20) {
        if (!l->pending || l->range_min > key ||
            (l->range_min >> 16) != (key >> 16)) return -1;
        l->pending = 0;
        for (uint32_t i = 0; i <= key - l->range_min && l->count < USAGES; i++)
            l->usages[l->count++] = l->range_min + i;
    } else if (tag == 0xa0) {
        return -1; /* Alternative usage sets need an explicit policy. */
    }
    return 0;
}

static uint8_t target_for(uint32_t usage) {
    if (usage >= 0x90001 && usage <= 0x90040) return (uint8_t)(usage - 0x90001);
    if (usage >= 0x10030 && usage <= 0x10037) return (uint8_t)(AXIS + usage - 0x10030);
    if (usage == 0x10039) return HAT;
    if (usage >= 0x10090 && usage <= 0x10093) return (uint8_t)(DIRECTION + usage - 0x10090);
    return IGNORE;
}

/* A report with duplicated usages (including repeated data after the last
 * declared usage) must not overwrite the first matching physical control. */
static int reserve(PadHid *p, uint8_t target, uint8_t *directions) {
    if (target < AXIS) {
        uint64_t bit = UINT64_C(1) << target;
        if (p->button_mask & bit) return 0;
        p->button_mask |= bit;
    } else if (target < HAT) {
        uint8_t bit = (uint8_t)(1u << (target - AXIS));
        if (p->axis_mask & bit) return 0;
        p->axis_mask |= bit;
    } else if (target == HAT) {
        if (p->has_hat) return 0;
        p->has_hat = 1;
    } else {
        uint8_t bit = (uint8_t)(1u << (target - DIRECTION));
        if ((p->has_hat && !*directions) || (*directions & bit)) return 0;
        *directions |= bit;
        p->has_hat = 1;
    }
    return 1;
}

/* Array slots select from a shared, contiguous range of Button usages.
 * Usage zero is the unassigned slot. Other pages (e.g. keyboard) and
 * non-contiguous selector sets must not be mistaken for button bitmaps. */
static uint64_t array_mask(unsigned first, unsigned last) {
    return (UINT64_MAX >> (64 - last)) & (UINT64_MAX << (first ? first - 1 : 0));
}

static int add_array(PadHid *p, PadHidReport *r, unsigned start,
                     const Globals *g, const Locals *l) {
    if (!l->count || (l->usages[0] >> 16) != 9 || g->minimum < 0 ||
        g->maximum < (uint32_t)g->minimum ||
        g->maximum - (uint32_t)g->minimum != l->count - 1) return 0;
    unsigned first = l->usages[0] & 0xffff;
    unsigned last = first + l->count - 1;
    if (!last || last > 64) return 0;
    for (unsigned j = 1; j < l->count; ++j)
        if (l->usages[j] != l->usages[0] + j) return 0;
    uint64_t mask = array_mask(first, last);
    if (p->button_mask & mask) return 0;
    if (g->count > 64 || g->size > 32 || p->field_count >= PAD_HID_MAX_FIELDS) return -1;
    p->button_mask |= mask;
    r->used = 1;
    PadHidField *f = &p->fields[p->field_count++];
    f->target = ARRAY;
    f->bit = (uint16_t)start;
    f->width = (uint8_t)g->size;
    f->slots = (uint8_t)g->count;
    f->first_usage = (uint8_t)first;
    f->minimum = g->minimum;
    f->maximum = g->maximum;
    f->id = r->id;
    return 0;
}

static int add_input(PadHid *p, const Globals *g, const Locals *l,
                     uint32_t flags, int game, uint8_t *directions) {
    unsigned index = 0;
    while (index < p->report_count && p->reports[index].id != g->id) index++;
    if (index == PAD_HID_MAX_REPORTS) return -1;
    PadHidReport *r = &p->reports[index];
    if (index == p->report_count) {
        r->id = (uint8_t)g->id;
        r->bits = g->id ? 8 : 0;
        p->report_count++;
    }
    /* Prevent wrap before multiplying any untrusted descriptor values. */
    if (!g->size || !g->count || g->size > (UINT16_MAX - (unsigned)r->bits) / g->count)
        return -1;
    unsigned start = r->bits;
    r->bits = (uint16_t)(start + g->size * g->count);
    /* Skip padding, buffered bytes and relative movement. The report cursor
     * must still advance, including when this item is a vendor extension. */
    if (!game || (flags & 0x105)) return 0;
    if (!(flags & 2)) return add_array(p, r, start, g, l);
    for (unsigned i = 0; i < g->count && i < l->count; i++) {
        uint8_t target = target_for(l->usages[i]);
        if (target == IGNORE || !reserve(p, target, directions)) continue;
        if (g->size > 32 || p->field_count >= PAD_HID_MAX_FIELDS) return -1;
        int64_t hi = upper(g->minimum, g->maximum);
        if (target >= AXIS && target <= HAT && hi <= g->minimum) return -1;
        if (target == HAT && hi - g->minimum < 3) return -1;
        r->used = 1;
        PadHidField *f = &p->fields[p->field_count++];
        f->minimum = g->minimum;
        f->maximum = g->maximum;
        f->bit = (uint16_t)(start + i * g->size);
        f->width = (uint8_t)g->size;
        f->target = target;
        f->id = r->id;
        f->nullable = (flags & 0x40) != 0;
    }
    return 0;
}

static int compile(PadHid *p, const uint8_t *d, size_t n) {
    Globals g = {0}, stack[PUSH_DEPTH];
    Locals l = {0};
    unsigned pushed = 0, depth = 0;
    uint32_t game = 0;
    uint8_t directions = 0;
    int selected = 0;
    while (n) {
        uint8_t item = *d++, tag = item & 0xf0;
        unsigned bytes = item & 3;
        if (bytes == 3) bytes = 4;
        n--;
        if (item == 0xfe || bytes > n) return -1;
        uint32_t value = 0;
        for (unsigned i = 0; i < bytes; ++i) value |= (uint32_t)d[i] << (8 * i);
        d += bytes;
        n -= bytes;
        switch (item & 12) {
        case 4: /* global */
            if (!bytes && tag != 0xa0 && tag != 0xb0) return -1;
            switch (tag) {
            case 0x00:
                if (value > 0xffff) return -1;
                g.page = value;
                break;
            case 0x10: g.minimum = sign_extend(value, bytes * 8); break;
            case 0x20:
                g.maximum = g.minimum < 0 ? (uint32_t)sign_extend(value, bytes * 8) : value;
                break;
            case 0x70: g.size = value; break;
            case 0x80:
                if (bytes != 1 || !value || (!p->numbered && p->report_count)) return -1;
                g.id = value;
                p->numbered = 1;
                break;
            case 0x90: g.count = value; break;
            case 0xa0:
                if (bytes || pushed == PUSH_DEPTH) return -1;
                stack[pushed++] = g;
                break;
            case 0xb0:
                if (bytes || !pushed) return -1;
                g = stack[--pushed];
                break;
            default: break; /* Physical ranges and units do not affect offsets. */
            }
            break;
        case 8: /* local */
            if (bytes < 4) value |= g.page << 16;
            if (local_item(&l, tag, value)) return -1;
            break;
        case 0: /* main */
            if (l.pending) return -1;
            switch (tag) {
            case 0xa0: { /* A single logical pad owns this interface. */
                if (bytes != 1 || depth == COLLECTION_DEPTH) return -1;
                uint32_t usage = l.count ? l.usages[0] : 0;
                unsigned active = game & 1;
                if (value == 1) {
                    active = !selected && (usage == 0x10004 || usage == 0x10005);
                    if (active) selected = 1;
                }
                game = (game << 1) | active;
                depth++;
                break;
            }
            case 0xc0:
                if (bytes || !depth) return -1;
                game >>= 1;
                depth--;
                break;
            case 0x80:
                if (!bytes || !depth || (p->numbered && !g.id)) return -1;
                if (add_input(p, &g, &l, value, game & 1, &directions)) return -1;
                break;
            case 0x90: case 0xb0: break; /* Output and Feature use separate bit streams. */
            default: return -1;
            }
            l.count = 0;
            break;
        default: return -1;
        }
    }
    if (depth || pushed || l.pending || l.count) return -1;
    for (unsigned i = 0; i < p->report_count; ++i) {
        const PadHidReport *r = &p->reports[i];
        if (!r->used) continue;
        if (r->bits > PAD_HID_MAX_BYTES * 8) return -1;
        unsigned bytes = (r->bits + 7u) / 8u;
        if (bytes > p->max_bytes) p->max_bytes = (uint16_t)bytes;
    }
    return p->field_count != 0;
}

int PadHid_Compile(PadHid *plan, const uint8_t *descriptor, size_t length) {
    if (!plan) return -1;
    memset(plan, 0, sizeof(*plan));
    if (!descriptor || !length || length > UINT16_MAX) return -1;
    int ok = compile(plan, descriptor, length);
    if (ok != 1) memset(plan, 0, sizeof(*plan));
    return ok;
}

static uint32_t extract(const uint8_t *p, unsigned bit, unsigned width) {
    uint32_t result = 0;
    unsigned shift = 0;
    while (width) {
        unsigned take = 8u - (bit & 7);
        if (take > width) take = width;
        uint32_t part = (p[bit / 8] >> (bit & 7)) & ((1u << take) - 1u);
        result |= part << shift;
        shift += take;
        bit += take;
        width -= take;
    }
    return result;
}

static int16_t normalize(int64_t value, int64_t low, int64_t high, int nullable) {
    if (value < low) return nullable ? 0 : INT16_MIN;
    if (value > high) return nullable ? 0 : INT16_MAX;
    int64_t span = high - low;
    return (int16_t)(((value - low) * 65535 + span / 2) / span - 32768);
}

int PadHid_Decode(const PadHid *plan, const uint8_t *packet, size_t length, PadRaw *raw) {
    static const uint8_t hat[] = {1, 9, 8, 10, 2, 6, 4, 5};
    static const uint8_t direction[] = {1, 2, 8, 4};
    if (!plan || !plan->max_bytes || !packet || !raw || !length || length > PAD_HID_MAX_BYTES)
        return -1;
    unsigned id = plan->numbered ? packet[0] : 0;
    unsigned index = 0;
    while (index < plan->report_count && plan->reports[index].id != id) index++;
    if (index == plan->report_count || !plan->reports[index].used) return 0;
    if (length * 8 < plan->reports[index].bits) return -1;
    for (unsigned i = 0; i < plan->field_count; ++i) {
        const PadHidField *f = &plan->fields[i];
        if (f->id != id) continue;
        if (f->target == ARRAY) {
            uint32_t base = (uint32_t)f->minimum;
            unsigned last = f->first_usage + (f->maximum - base);
            raw->buttons &= ~array_mask(f->first_usage, last);
            for (unsigned j = 0; j < f->slots; ++j) {
                uint32_t v = extract(packet, f->bit + j * f->width, f->width);
                if (v < base || v > f->maximum) continue;
                unsigned usage = f->first_usage + (v - base);
                if (usage) raw->buttons |= UINT64_C(1) << (usage - 1);
            }
            continue;
        }
        uint32_t bits = extract(packet, f->bit, f->width);
        if (f->target < AXIS) {
            uint64_t mask = UINT64_C(1) << f->target;
            if (bits) raw->buttons |= mask;
            else raw->buttons &= ~mask;
        } else if (f->target >= DIRECTION) {
            uint8_t mask = direction[f->target - DIRECTION];
            if (bits) raw->hat |= mask;
            else raw->hat &= (uint8_t)~mask;
        } else {
            int64_t value = bits;
            if (f->minimum < 0) value = sign_extend(bits, f->width);
            int64_t hi = upper(f->minimum, f->maximum);
            if (f->target == HAT) {
                int64_t pos = value - f->minimum;
                if (hi - f->minimum == 3) pos *= 2;
                raw->hat = (value <= hi && pos >= 0 && pos < 8) ? hat[pos] : 0;
            } else {
                raw->axis[f->target - AXIS] = normalize(value, f->minimum, hi, f->nullable);
            }
        }
    }
    return 1;
}
