/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// SortedList.remove_all() against removing the entries one at a time from a Gee.ArrayList.

public class Item : Object {
    public int key;
    public int id;
    
    public static int live = 0;
    
    public Item(int key, int id) {
        this.key = key;
        this.id = id;
        live++;
    }
    
    ~Item() {
        live--;
    }
}

int next_id = 0;

Item new_item(int key) {
    return new Item(key, next_id++);
}

// Items with the same key compare equal
int64 compare_keys(void *a, void *b) {
    return (int64) ((Item *) a)->key - (int64) ((Item *) b)->key;
}

void check_same(SortedList<Item> list, Gee.ArrayList<Item> mirror, string what) {
    if (list.size != mirror.size)
        error("%s: size %d, expected %d", what, list.size, mirror.size);
    
    int position = 0;
    foreach (Item item in list) {
        if (item != mirror[position])
            error("%s: item %d is id %d, expected id %d", what, position, item.id, mirror[position].id);
        position++;
    }
}

// For each entry the first item that is the entry goes; an entry may repeat and may not be in the
// list; few entries (a scan for each) and many (one pass), a list with a Comparator and one without
void test_remove_all() {
    int before = Item.live;
    for (int variant = 0; variant < 2; variant++) {
        Rand rand = new Rand.with_seed(900 + variant);
        Comparator? cmp = null;
        if (variant == 1)
            cmp = compare_keys;
        SortedList<Item> list = new SortedList<Item>(cmp);
        Gee.ArrayList<Item> mirror = new Gee.ArrayList<Item>();
        for (int round = 0; round < 60; round++) {
            int added = rand.int_range(0, 300);
            for (int ctr = 0; ctr < added; ctr++) {
                Item item = new_item(rand.int_range(0, 50));
                list.add(item);
                mirror.add(item);
            }
            
            // the list is sorted when it has a Comparator: the mirror must be in the list's order
            if (variant == 1) {
                mirror.clear();
                foreach (Item item in list)
                    mirror.add(item);
            }
            
            int total;
            switch (round % 4) {
                case 0:
                    total = rand.int_range(0, 4);
                    break;
                case 1:
                    total = rand.int_range(14, 19);
                    break;
                default:
                    total = rand.int_range(0, mirror.size + 10);
                    break;
            }
            Gee.ArrayList<Item> entries = new Gee.ArrayList<Item>();
            for (int ctr = 0; ctr < total; ctr++) {
                if (mirror.size > 0 && rand.int_range(0, 10) > 0)
                    entries.add(mirror[rand.int_range(0, mirror.size)]);
                else
                    entries.add(new_item(rand.int_range(0, 50)));
            }
            
            bool expected = false;
            foreach (Item entry in entries) {
                if (mirror.remove(entry))
                    expected = true;
            }
            
            if (list.remove_all(entries) != expected)
                error("variant %d, round %d: remove_all said %s", variant, round, (!expected).to_string());
            check_same(list, mirror, "remove_all");
        }
        
        // all of it, then what is left of an empty list
        Gee.ArrayList<Item> everything = new Gee.ArrayList<Item>();
        foreach (Item item in list)
            everything.add(item);
        assert(list.remove_all(everything) == (everything.size > 0));
        assert(list.size == 0);
        assert(!list.remove_all(everything));
    }
    
    assert(Item.live == before);
}

// The items that are removed are released and the ones that stay are not
void test_reference_counts() {
    int before = Item.live;
    SortedList<Item> list = new SortedList<Item>();
    Gee.ArrayList<Item> entries = new Gee.ArrayList<Item>();
    for (int ctr = 0; ctr < 100; ctr++) {
        Item item = new_item(ctr);
        list.add(item);
        if (ctr % 2 == 0)
            entries.add(item);
    }
    assert(Item.live == before + 100);
    
    assert(list.remove_all(entries));
    assert(list.size == 50);
    // the entries still hold the removed items
    assert(Item.live == before + 100);
    
    entries.clear();
    assert(Item.live == before + 50);
    
    list.remove_all(new Gee.ArrayList<Item>());
    assert(Item.live == before + 50);
}

// SORTED_LIST_BENCH=1: libgee's remove_all against SortedList's, for many entries (73% of the list,
// scattered, in the list's order: what hiding the photos a filter does not let through asks) and for few
// (random places, where the choice of the one pass or the scans matters).
// SORTED_LIST_BENCH_SIZES="200000,1000000" chooses the sizes of the first table; libgee is not run
// above 300,000 items there, where it takes minutes.
void bench() {
    int[] sizes = { 100000, 200000, 300000, 1000000 };
    string? chosen = Environment.get_variable("SORTED_LIST_BENCH_SIZES");
    if (chosen != null) {
        sizes = {};
        foreach (string size in chosen.split(","))
            sizes += int.parse(size);
    }
    
    print("\n%10s %10s %12s %12s\n", "items", "removed", "libgee ms", "SortedList ms");
    foreach (int n in sizes) {
        Gee.ArrayList<Item> gee = new Gee.ArrayList<Item>();
        SortedList<Item> sorted = new SortedList<Item>();
        Gee.ArrayList<Item> doomed = new Gee.ArrayList<Item>();
        for (int ctr = 0; ctr < n; ctr++) {
            Item item = new Item(ctr, ctr);
            sorted.add(item);
            if (n <= 300000)
                gee.add(item);
            if (((uint64) ctr * 2654435761UL) % 100 >= 27)
                doomed.add(item);
        }
        
        string gee_ms = "-";
        if (n <= 300000) {
            int64 start = get_monotonic_time();
            gee.remove_all(doomed);
            gee_ms = "%.1f".printf((get_monotonic_time() - start) / 1000.0);
        }
        
        int64 start = get_monotonic_time();
        sorted.remove_all(doomed);
        double sorted_ms = (get_monotonic_time() - start) / 1000.0;
        assert(sorted.size == n - doomed.size);
        print("%10d %10d %12s %12.1f\n", n, doomed.size, gee_ms, sorted_ms);
    }
    
    print("\nfew entries, 1,000,000 items\n%10s %12s %12s\n", "removed", "libgee ms", "SortedList ms");
    foreach (int total in new int[] { 1, 4, 15, 16, 64, 256, 1024 }) {
        double[] ms = new double[2];
        for (int kind = 0; kind < 2; kind++) {
            Gee.ArrayList<Item> gee = new Gee.ArrayList<Item>();
            SortedList<Item> sorted = new SortedList<Item>();
            for (int ctr = 0; ctr < 1000000; ctr++) {
                Item item = new Item(ctr, ctr);
                gee.add(item);
                sorted.add(item);
            }
            Rand rand = new Rand.with_seed(total);
            Gee.ArrayList<Item> entries = new Gee.ArrayList<Item>();
            for (int ctr = 0; ctr < total; ctr++)
                entries.add(gee[rand.int_range(0, 1000000)]);
            
            int64 start = get_monotonic_time();
            if (kind == 0)
                gee.remove_all(entries);
            else
                sorted.remove_all(entries);
            ms[kind] = (get_monotonic_time() - start) / 1000.0;
        }
        print("%10d %12.2f %12.2f\n", total, ms[0], ms[1]);
    }
}

void main(string[] args) {
    Test.init(ref args);
    Test.add_func("/sorted-list/remove-all", test_remove_all);
    Test.add_func("/sorted-list/remove-all-reference-counts", test_reference_counts);
    if (Environment.get_variable("SORTED_LIST_BENCH") != null)
        Test.add_func("/sorted-list/remove-all-bench", bench);
    Test.run();
}
