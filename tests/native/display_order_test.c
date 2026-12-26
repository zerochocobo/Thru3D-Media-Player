/* native/mpv/display_order.h alone: random coding orders with a known display order.
 * Files, seeks and real encoders are covered by tools/Test-DisplayOrder.sh. */
#include "../../native/mpv/display_order.h"

#include <stdio.h>
#include <stdlib.h>

static int checks, failures;

static void check(int good, const char *what, long a, long b)
{
    checks++;
    if (!good && ++failures <= 20)
        printf("FAIL %s: %ld, %ld\n", what, a, b);
}

typedef struct Coded { int rank, poc, key; } Coded; // rank: the true place on screen

static Coded coded[4096];
static int total;

/* A pyramid of B pictures between two already coded ones. */
static void between(int first, int last, int base, int step, int origin)
{
    int middle = first + (last - first) / 2;
    if (last <= first) return;
    if (rand() % 3 == 0) { // flat: in display order
        for (int i = first; i < last; i++) coded[total++] = (Coded) { base + i, (i + origin) * step, 0 };
        return;
    }
    coded[total++] = (Coded) { base + middle, (middle + origin) * step, 0 };
    between(first, middle, base, step, origin);
    between(middle + 1, last, base, step, origin);
}

/* Closed groups restart the count; open ones carry it on, with pictures shown before their key. */
static void make(int groups, int max_b, int step, int open)
{
    int shown = 0, origin = 0;
    total = 0;
    for (int g = 0; g < groups; g++) {
        int length = 1 + rand() % 40, at = 1, leading = open && g ? rand() % (max_b + 1) : 0;
        if (!open || !g) origin = 0;
        coded[total++] = (Coded) { shown + leading, (leading + origin) * step, 1 };
        between(0, leading, shown, step, origin);
        at = leading + 1;
        while (at < length) {
            int run = max_b ? rand() % (max_b + 1) : 0;
            coded[total++] = (Coded) { shown + at + run, (at + run + origin) * step, 0 };
            between(at, at + run, shown, step, origin);
            at += run + 1;
        }
        shown += at;
        origin += at;
    }
}

static int true_depth(void)
{
    int depth = 0;
    for (int i = 0; i < total; i++) {
        int later = 0;
        for (int j = 0; j < i; j++) later += coded[j].rank > coded[i].rank;
        if (later > depth) depth = later;
    }
    return depth;
}

/* Runs the pictures from `start`; times are uneven on purpose. Returns how many were wrong. */
static int run(QuestOrder *o, int start, int exact, int *held)
{
    static int64_t pts[4096], dts[4096], time[4096];
    static int slot_of[QUEST_ORDER_HELD];
    const int settled = o->met;
    int out = start, wrong = 0, fed = 0, duration = 1000;
    for (int i = 0; i <= total; i++) time[i] = 5000 + i * (int64_t)duration + (exact == 2 ? i * i % 700 : 0);
    *held = 0;
    for (int i = start; i <= total; i++) {
        int64_t p, d;
        int slot;
        if (i < total) {
            slot = quest_order_push(o, time[i], duration, coded[i].poc, coded[i].key);
            check(slot >= 0, "a picture was refused", i, slot);
            slot_of[slot] = i;
            fed++;
        } else quest_order_finish(o);
        while ((slot = quest_order_pop(o, &p, &d)) >= 0) {
            check(slot_of[slot] == out, "packets changed places", slot_of[slot], out);
            pts[out] = p; dts[out] = d;
            out++;
        }
        if (o->count > *held) *held = o->count;
    }
    check(out == total, "pictures lost", out, total);
    // Decoding times step back only where deeper reordering is first met.
    int back = 0;
    for (int i = start; i < total; i++) {
        wrong += pts[i] != time[coded[i].rank];
        check(dts[i] <= pts[i], "dts after pts", dts[i], pts[i]);
        if (!o->met) check(pts[i] == time[i] && dts[i] == time[i], "times changed without a reason", i, dts[i] - time[i]);
        back += i > start && dts[i] < dts[i - 1];
        for (int j = start; j < i && j < start + 60; j++) check(pts[j] != pts[i], "two pictures at one time", j, i);
    }
    check(back <= QUEST_ORDER_DEPTH, "decoding times step back", back, start);
    if (o->met == settled) check(!back, "decoding times step back once settled", back, start);
    return wrong;
}

int main(void)
{
    int most_held = 0, held, wrong;
    QuestOrder o;

    srand(20261226);
    for (int round = 0; round < 3000; round++) {
        int open = round & 1, step = 1 + (round >> 1 & 1), max_b = round % 9;
        int depth, seek = 0;
        make(1 + rand() % 8, max_b, step, open);
        depth = true_depth();
        check(depth <= QUEST_ORDER_DEPTH, "generator depth", depth, max_b);

        // The depth is stated, as in the reported file.
        quest_order_init(&o, depth);
        wrong = run(&o, 0, 1 + (round >> 2 & 1), &held);
        check(!wrong, "stated depth, wrong times", wrong, round);
        if (held > most_held) most_held = held;

        // More than the stream uses only waits longer.
        quest_order_init(&o, depth < 14 ? depth + 2 : depth);
        check(!run(&o, 0, 1, &held), "generous depth", round, 0);
        check(o.met == depth, "reordering met", o.met, depth);

        // Not stated: wrong only around the first reordered run, never two at one time.
        quest_order_init(&o, -1);
        wrong = run(&o, 0, 1, &held);
        check(wrong <= 4 * (depth + 1) + max_b, "learned depth, wrong times", wrong, depth);
        if (!depth) check(!wrong && held <= 1, "nothing to reorder", wrong, held);
        // The next pass knows the depth, unless the last pass ended before meeting it.
        check(o.depth == depth, "learned depth", o.depth, depth);
        quest_order_reset(&o);
        check(!run(&o, 0, 1, &held), "after learning", round, 0);

        // From a later key picture. An open one shows pictures ahead of itself: still exact.
        for (int i = 1; i < total; i++) if (coded[i].key && rand() % 2) { seek = i; break; }
        if (seek) {
            quest_order_init(&o, depth);
            run(&o, 0, 1, &held);
            quest_order_reset(&o);
            check(!run(&o, seek, 1, &held), "after a seek", seek, round);
        }
    }

    // A picture that cannot be read keeps its own place and the rest stays in order.
    make(6, 3, 1, 0);
    quest_order_init(&o, true_depth());
    {
        int64_t p, d, shown[4096];
        int n = 0;
        for (int i = 0; i <= total; i++) {
            if (i < total) quest_order_push(&o, i * 10, 10, i % 17 == 9 ? QUEST_ORDER_NO_POC : coded[i].poc, coded[i].key);
            else quest_order_finish(&o);
            while (quest_order_pop(&o, &p, &d) >= 0) shown[n++] = p;
        }
        check(n == total, "unreadable pictures lost", n, total);
        for (int t = 0; t < total; t++) {
            int found = 0;
            for (int i = 0; i < n; i++) found += shown[i] == t * 10;
            check(found == 1, "a time given twice or never", t, found);
        }
    }
    // Broken headers are refused, not read past.
    {
        uint8_t junk[64];
        for (int i = 0; i < 200000; i++) {
            int size = rand() % 64;
            for (int j = 0; j < size; j++) junk[j] = rand() % 4 ? rand() : 0;
            junk[0] = 1;
            if (size > 22 && i % 2) { junk[22] = 1 + rand() % 3; if (size > 24) junk[23] = 33, junk[24] = 0; }
            int depth = quest_order_declared_depth(i % 2, junk, size);
            check(depth >= -1 && depth <= QUEST_ORDER_DEPTH, "depth out of range", depth, size);
        }
    }
    printf("display_order: %d checks, %d failures; at most %d pictures held\n", checks, failures, most_held);
    return failures != 0;
}
