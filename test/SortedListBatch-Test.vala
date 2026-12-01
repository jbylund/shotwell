/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// SortedList.add_all() and add_list() against the result of sorting the list followed by the new
// items with a stable sort, which is what they did before there was a batch insert.

public class Item : Object {
    public int key;
    public int id;
    
    public Item(int key, int id) {
        this.key = key;
        this.id = id;
    }
}

// Items with the same key compare equal, so the order of equal items is what the tests look at
int64 compare_keys(void *a, void *b) {
    return (int64) ((Item *) a)->key - (int64) ((Item *) b)->key;
}

int next_id = 0;

Item[] make_items(Rand rand, int count, int key_min, int key_max) {
    Item[] items = new Item[count];
    for (int ctr = 0; ctr < count; ctr++)
        items[ctr] = new Item(rand.int_range(key_min, key_max + 1), next_id++);
    
    return items;
}

// the order a stable sort of (existing, then added) gives
int[] expected_ids(SortedList<Item> list, Item[] added) {
    Gee.ArrayList<Item> all = new Gee.ArrayList<Item>();
    for (int ctr = 0; ctr < list.size; ctr++)
        all.add(list.get_at(ctr));
    foreach (Item item in added)
        all.add(item);
    
    Item[] array = all.to_array();
    // insertion sort: stable, and simple enough to trust
    for (int ctr = 1; ctr < array.length; ctr++) {
        Item moving = array[ctr];
        int pos = ctr;
        while (pos > 0 && array[pos - 1].key > moving.key) {
            array[pos] = array[pos - 1];
            pos--;
        }
        array[pos] = moving;
    }
    
    int[] ids = new int[array.length];
    for (int ctr = 0; ctr < array.length; ctr++)
        ids[ctr] = array[ctr].id;
    
    return ids;
}

void check(SortedList<Item> list, int[] expected, string what) {
    if (list.size != expected.length)
        error("%s: size %d, expected %d", what, list.size, expected.length);
    
    for (int ctr = 0; ctr < expected.length; ctr++) {
        if (list.get_at(ctr).id != expected[ctr])
            error("%s: item %d has id %d, expected %d", what, ctr, list.get_at(ctr).id, expected[ctr]);
    }
}

enum Shape { TAIL, FRONT, SCATTERED, CLUSTERED, DUPLICATES, INSIDE_ONE_GAP }

// the keys of the existing items are even numbers in 0 .. 2 * existing_count, so a new odd key
// lands between two of them
void run_case(Rand rand, int existing_count, int add_count, Shape shape, bool as_collection) {
    SortedList<Item> list = new SortedList<Item>(compare_keys);
    
    Item[] existing = new Item[existing_count];
    for (int ctr = 0; ctr < existing_count; ctr++)
        existing[ctr] = new Item(ctr * 2, next_id++);
    // existing items go in as one batch too
    Gee.ArrayList<Item> existing_list = new Gee.ArrayList<Item>();
    foreach (Item item in existing)
        existing_list.add(item);
    list.add_all(existing_list);
    
    int max_key = existing_count * 2;
    Item[] added;
    switch (shape) {
        case Shape.TAIL:
            // equal to the last item or greater
            added = make_items(rand, add_count, max_key - 2 < 0 ? 0 : max_key - 2, max_key + 1000);
            break;
        
        case Shape.FRONT:
            added = make_items(rand, add_count, -1000, -1);
            break;
        
        case Shape.CLUSTERED: {
            int center = rand.int_range(0, max_key + 1);
            added = make_items(rand, add_count, center, center + 20);
            break;
        }
        
        case Shape.DUPLICATES:
            added = make_items(rand, add_count, 0, 3);
            break;
        
        case Shape.INSIDE_ONE_GAP: {
            int center = rand.int_range(0, max_key + 1) | 1;
            added = make_items(rand, add_count, center, center);
            break;
        }
        
        default:
            added = make_items(rand, add_count, -5, max_key + 5);
            break;
    }
    
    int[] expected = expected_ids(list, added);
    
    if (as_collection) {
        // not a Gee.List, so that add_all() takes its other route
        Gee.HashSet<Item> set = new Gee.HashSet<Item>();
        foreach (Item item in added)
            set.add(item);
        
        list.add_all(set);
        // a set has no order, so equal items are in no known order: only the keys can be checked
        for (int ctr = 1; ctr < list.size; ctr++) {
            if (list.get_at(ctr - 1).key > list.get_at(ctr).key)
                error("collection: out of order at %d", ctr);
        }
        if (list.size != expected.length)
            error("collection: size %d, expected %d", list.size, expected.length);
    } else {
        Gee.ArrayList<Item> added_list = new Gee.ArrayList<Item>();
        foreach (Item item in added)
            added_list.add(item);
        
        list.add_list(added_list);
        check(list, expected, "existing %d, added %d, shape %d".printf(existing_count, add_count, (int) shape));
    }
}

void test_shapes() {
    Rand rand = new Rand.with_seed(20261130);
    int[] existing_sizes = { 0, 1, 2, 3, 10, 100, 1000 };
    int[] add_sizes = { 2, 3, 10, 64, 65, 75, 200, 1500 };
    
    foreach (int existing_count in existing_sizes) {
        foreach (int add_count in add_sizes) {
            for (int shape = 0; shape <= Shape.INSIDE_ONE_GAP; shape++) {
                for (int repeat = 0; repeat < 3; repeat++)
                    run_case(rand, existing_count, add_count, (Shape) shape, false);
            }
        }
    }
}

void test_collections() {
    Rand rand = new Rand.with_seed(7);
    foreach (int existing_count in new int[] { 0, 5, 300 }) {
        foreach (int add_count in new int[] { 2, 50, 300 }) {
            for (int shape = 0; shape <= Shape.INSIDE_ONE_GAP; shape++)
                run_case(rand, existing_count, add_count, (Shape) shape, true);
        }
    }
}

// repeated batches, as an import adds them
void test_many_batches() {
    Rand rand = new Rand.with_seed(99);
    SortedList<Item> list = new SortedList<Item>(compare_keys);
    Gee.ArrayList<Item> everything = new Gee.ArrayList<Item>();
    for (int batch = 0; batch < 200; batch++) {
        int count = rand.int_range(1, 120);
        Item[] added = make_items(rand, count, 0, 5000);
        Gee.ArrayList<Item> added_list = new Gee.ArrayList<Item>();
        foreach (Item item in added) {
            added_list.add(item);
            everything.add(item);
        }
        
        list.add_list(added_list);
    }
    
    // the stable order of everything, in the order it was added
    Item[] array = everything.to_array();
    for (int ctr = 1; ctr < array.length; ctr++) {
        Item moving = array[ctr];
        int pos = ctr;
        while (pos > 0 && array[pos - 1].key > moving.key) {
            array[pos] = array[pos - 1];
            pos--;
        }
        array[pos] = moving;
    }
    
    // a batch of one is inserted before equal items and a batch of more after them, so only the
    // keys are compared here
    if (list.size != array.length)
        error("many batches: size %d, expected %d", list.size, array.length);
    for (int ctr = 0; ctr < array.length; ctr++) {
        if (list.get_at(ctr).key != array[ctr].key)
            error("many batches: item %d has key %d, expected %d", ctr, list.get_at(ctr).key, array[ctr].key);
    }
}

// Adding items takes exactly one reference on each added item (the list's own) and leaves the references of the
// items that were in the list as they were; dropping the list gives them all back.
void test_reference_counts() {
    Rand rand = new Rand.with_seed(5);
    int[] existing_sizes = { 0, 1, 10, 100, 3000 };
    int[] add_sizes = { 2, 10, 75, 3000 };
    foreach (int existing_count in existing_sizes) {
        foreach (int add_count in add_sizes) {
            for (int shape = 0; shape <= Shape.INSIDE_ONE_GAP; shape++) {
                Item[] existing = new Item[existing_count];
                for (int ctr = 0; ctr < existing_count; ctr++)
                    existing[ctr] = new Item(ctr * 2, next_id++);
                int max_key = existing_count * 2;
                Item[] added;
                switch ((Shape) shape) {
                    case Shape.TAIL: added = make_items(rand, add_count, max_key, max_key + 1000); break;
                    case Shape.FRONT: added = make_items(rand, add_count, -1000, -1); break;
                    case Shape.DUPLICATES: added = make_items(rand, add_count, 0, 3); break;
                    default: added = make_items(rand, add_count, -5, max_key + 5); break;
                }
                
                uint[] before_existing = new uint[existing_count];
                uint[] before_added = new uint[add_count];
                SortedList<Item> list = new SortedList<Item>(compare_keys);
                Gee.ArrayList<Item> existing_list = new Gee.ArrayList<Item>();
                foreach (Item item in existing)
                    existing_list.add(item);
                list.add_all(existing_list);
                for (int ctr = 0; ctr < existing_count; ctr++)
                    before_existing[ctr] = existing[ctr].ref_count;
                
                Gee.ArrayList<Item> added_list = new Gee.ArrayList<Item>();
                foreach (Item item in added)
                    added_list.add(item);
                for (int ctr = 0; ctr < add_count; ctr++)
                    before_added[ctr] = added[ctr].ref_count;
                list.add_list(added_list);
                
                for (int ctr = 0; ctr < existing_count; ctr++) {
                    if (existing[ctr].ref_count != before_existing[ctr])
                        error("existing %d, added %d, shape %d: item %d had %u references, has %u", existing_count,
                            add_count, shape, ctr, before_existing[ctr], existing[ctr].ref_count);
                }
                for (int ctr = 0; ctr < add_count; ctr++) {
                    if (added[ctr].ref_count != before_added[ctr] + 1)
                        error("existing %d, added %d, shape %d: added item %d had %u references, has %u", existing_count,
                            add_count, shape, ctr, before_added[ctr], added[ctr].ref_count);
                }
                
                list = null;
                for (int ctr = 0; ctr < existing_count; ctr++) {
                    if (existing[ctr].ref_count != before_existing[ctr] - 1)
                        error("existing %d, added %d, shape %d: item %d keeps %u references after the list is gone",
                            existing_count, add_count, shape, ctr, existing[ctr].ref_count);
                }
            }
        }
    }
}

void main(string[] args) {
    Test.init(ref args);
    Test.add_func("/sorted-list/shapes", test_shapes);
    Test.add_func("/sorted-list/collections", test_collections);
    Test.add_func("/sorted-list/many-batches", test_many_batches);
    Test.add_func("/sorted-list/reference-counts", test_reference_counts);
    Test.run();
}
